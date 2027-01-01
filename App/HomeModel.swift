import Combine
import SwiftUI
import UIKit

/// The app's TVs: which are paired, whether each answers and what's on it, which one the remote is for, what it has to watch,
/// and pairing another.
@MainActor
final class HomeModel: ObservableObject {
    enum Page: Int, CaseIterable {
        case remote, browse, tvs

        var name: String {
            switch self {
            case .remote: return "Remote"
            case .browse: return "Browse"
            case .tvs: return "TVs"
            }
        }

        var icon: String {
            switch self {
            case .remote: return Glyph.remote
            case .browse: return Glyph.grid
            case .tvs: return Glyph.tv
            }
        }
    }

    /// A question at the foot of the page.
    enum Ask: Equatable {
        case address
        case forget(Tv)
        /// Another place on the street for a TV; the one it has.
        case look(Tv, Int)
        /// Which TV to play on.
        case playOn
    }

    /// What the TV said to something sent to it.
    struct Answer: Equatable {
        let name, said: String
        var bad = false
        /// The link, when the TV can't get it by itself and this iPhone can show it there by its own screen.
        var show: URL?
    }

    /// The page that's up.
    @Published private(set) var page = Page.remote
    /// The TVs this iPhone is paired with, the one used last first.
    @Published private(set) var tvs = [Tv]()
    /// Whether each TV answered when last asked (none: asking), and what each says is on it.
    @Published private(set) var answers = [String: Bool]()
    @Published private(set) var nows = [String: Now]()
    /// What the remote's TV has to pick from (nil: asked for), and whether it could be reached for it.
    @Published private(set) var shelf: Shelf?
    @Published private(set) var shelfAway = false
    /// What the TV said to what was sent from Browse, and whether something's on its way.
    @Published var answer: Answer?
    @Published private(set) var sending = false
    /// "Add a TV" is up (with no TV yet, it always is).
    @Published private(set) var adding = false
    /// A pairing on screen.
    @Published private(set) var pairing: Pairing?
    @Published var asks: Ask?
    /// Something said once, at the foot of the page.
    @Published private(set) var said: String?
    /// The TVs on this Wi-Fi that he has seen on the TVs' page: the remote's page doesn't offer them.
    @Published private(set) var seen = Set(Store.shared.read().seen ?? [])

    /// This iPhone's screen on a TV ("Show my screen"): which one, and whether it's there yet.
    @Published private(set) var show = ShowState()
    /// The TVs whose Tele is too old to take it (by id).
    private var tooOld = Set<String>()
    private var ear: ShowState.Ear?
    /// A link to open on this iPhone once the TV shows its screen, and till when that still makes sense.
    private var toOpen: (link: URL, till: Date)?
    private var opens = false

    /// The edges the iPhone keeps for itself (the clock, the bar at the foot).
    @Published var edges = UIEdgeInsets.zero
    /// The picture on top of the remote's page is dark; and so the clock over it is light.
    @Published var darkTop = false
    @Published var lightClock = false

    let remote = RemoteModel()
    let finder = Finder()
    /// Search on this iPhone, and the titles' pages opened from it.
    let finding = Finding()
    private var active = false
    private var follow: Task<Void, Never>?, polling: Task<Void, Never>?, soonAsk: Task<Void, Never>?, quiet: Task<Void, Never>?
    private var asking = Set<String>()
    private var shelfOf = "", shelfAt = 0.0, asksShelf = false
    private var moment = UIBackgroundTaskIdentifier.invalid

    /// The TVs to pick from are up.
    var picking: Bool { tvs.isEmpty || adding }
    /// From the foot of the screen to the tabs' top.
    var foot: CGFloat { max(edges.bottom + 8, 18) + 60 }

    /// Seconds, for how long ago something was said.
    nonisolated static var clock: Double { Date().timeIntervalSinceReferenceDate }

    init() {
        remote.home = self
        finding.home = self
        tvs = Store.shared.read().inOrder
        remote.show(tvs.first)
        ear = ShowState.Ear(stop: false) { [weak self] in
            MainActor.assumeIsolated { self?.showing() }
        }
        showing()
    }

    func phase(_ p: ScenePhase) {
        switch p {
        case .active:
            finder.inFront = true
            if toOpen != nil, show.tv.isEmpty { toOpen?.till = Date().addingTimeInterval(20) } // Apple's sheet is gone: started, or never mind
            openIt()
            guard !active else { return }
            active = true
            reload() // the Share sheet may have changed something
            showing()
            finding.fresh()
            finder.start()
            remote.wake()
            check()
            if page == .browse { fetchShelf() }
            follow = Task { [weak self] in
                guard let found = self?.finder.$found.values else { return }
                for await f in found { self?.moved(f) }
            }
            poll()
        case .background:
            active = false
            follow?.cancel()
            polling?.cancel()
            soonAsk?.cancel()
            finder.stop()
            aMoment { remote.sleep() }
        default:
            finder.inFront = false // the Control Center, or iOS asking something: the remote stays
        }
    }

    /// iOS stops the app soon after it leaves the screen; this asks for the moment it takes to tell the TV.
    private func aMoment(_ work: () -> Void) {
        momentOver()
        moment = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.momentOver() }
        }
        let mine = moment
        work()
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if moment == mine { momentOver() }
        }
    }

    private func momentOver() {
        if moment != .invalid { UIApplication.shared.endBackgroundTask(moment) }
        moment = .invalid
    }

    // MARK: - The pages

    func go(to p: Page) {
        let moved = p != page
        if !moved, p == .browse { finding.closeAll() } // Browse pressed again: back to it
        page = p
        if moved { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        if p == .browse { fetchShelf() }
        if p == .tvs {
            if moved { check() }
            see()
        }
    }

    /// Says something once.
    func say(_ s: String) {
        said = s
        UIAccessibility.post(notification: .announcement, argument: s)
        quiet?.cancel()
        quiet = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(2.6, Double(s.count) * 0.055) * 1_000_000_000))
            if !Task.isCancelled { self?.said = nil }
        }
    }

    private func hush() {
        quiet?.cancel()
        said = nil
    }

    // MARK: - Whether they're there

    func reload() {
        tvs = Store.shared.read().inOrder
        let using = tvs.first { $0.id == remote.tv?.id } ?? tvs.first
        remote.show(using)
    }

    /// A TV found at another address than it was: kept, for the remote and what's sent.
    private func moved(_ found: [Found]) {
        var changed = false
        for f in found {
            guard let t = tvs.first(where: { $0.id == f.id }), t.address != f.address || t.name != f.name else { continue }
            Store.shared.change {
                $0.change(f.id) {
                    $0.address = f.address
                    $0.name = f.name
                }
            }
            changed = true
        }
        if changed { reload() }
        if page == .tvs { see() }
    }

    /// Asks each TV whether it's there and still knows this iPhone.
    func check() {
        for t in tvs {
            if t.isDemo {
                answers[t.id] = true
                ask(t)
                continue
            }
            Task {
                do {
                    let h = try await TvLink.call.hello(t.address, as: TvLink.signer(t), seconds: 4)
                    guard h.id == t.id else {
                        answers[t.id] = false
                        return
                    }
                    if h.paired == false {
                        forgetHere(t)
                        say("\(t.name) doesn’t know this iPhone anymore. Pair it again.")
                    } else {
                        answers[t.id] = true
                        if h.screen { tooOld.remove(t.id) } else { tooOld.insert(t.id) }
                        if h.name != t.name || h.kind != nil && h.kind != t.kind {
                            Store.shared.change {
                                $0.change(t.id) {
                                    $0.name = h.name
                                    if let k = h.kind { $0.kind = k }
                                }
                            }
                            reload()
                        }
                        ask(t)
                        if let l = h.later { offer(t, l) }
                    }
                } catch { answers[t.id] = false }
            }
        }
    }

    /// The remote for this TV from now on.
    func use(_ t: Tv) {
        Store.shared.change { $0.change(t.id) { $0.used = Date() } }
        tvs = Store.shared.read().inOrder
        let other = shelfOf != t.id
        if other { answer = nil }
        remote.show(tvs.first { $0.id == t.id })
        ask(t)
        if page == .browse { fetchShelf() }
        if other { finding.again() }
    }

    // MARK: - What's on

    func now(_ t: Tv?) -> Now { t.flatMap { nows[$0.id] } ?? Now() }

    /// Asks what's on every few seconds: the remote's TV on its page, all of them on theirs. On Browse, the shelf stays current.
    private func poll() {
        polling?.cancel()
        polling = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                guard let self else { return }
                self.showing()
                if self.page == .remote, let t = self.remote.tv { self.ask(t) }
                if self.page == .tvs, round % 2 == 0 { for t in self.tvs { self.ask(t) } }
                if self.page == .browse { self.fetchShelf(still: true) }
                round += 1
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    /// Something was pressed: what's on may have changed in a moment.
    func soon() {
        guard let t = remote.tv, !t.isDemo else { return demoNow() }
        soonAsk?.cancel()
        soonAsk = Task { [weak self] in
            for wait in [500_000_000, 1_200_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: wait)
                if Task.isCancelled { return }
                self?.ask(t)
            }
        }
    }

    private func ask(_ t: Tv) {
        if t.isDemo {
            remote.demo?.look() // something may have been shared to it just now
            return demoNow()
        }
        guard asking.insert(t.id).inserted else { return }
        Task {
            var got: Now?, there = true
            do {
                got = try await TvLink.call.whatsOn(t.address, as: TvLink.signer(t)) { HomeModel.clock }
            } catch LinkError.refused {
                got = Now() // from before 4.66: it doesn't say
            } catch { there = false }
            asking.remove(t.id)
            guard tvs.contains(where: { $0.id == t.id }) else { return }
            if nows[t.id] != got { nows[t.id] = got }
            if answers[t.id] != there { answers[t.id] = there }
        }
    }

    /// What's on the demo TV.
    func demoNow() {
        guard let d = remote.demo else { return }
        nows[Tv.demoId] = d.now
        answers[Tv.demoId] = true
    }

    /// Play or pause was pressed: said here at once; the TV says so itself in a moment.
    func turned() {
        guard let t = remote.tv, !t.isDemo, var n = nows[t.id], n.on, remote.state == .on else { return }
        n.at = n.at(Self.clock)
        n.heard = Self.clock
        n.paused.toggle()
        nows[t.id] = n
    }

    /// What's on, moved to a place in it (ms).
    func seek(_ ms: Int64) {
        guard let t = remote.tv else { return }
        if t.isDemo {
            remote.demo?.seek(ms)
            return demoNow()
        }
        if var n = nows[t.id] {
            n.at = ms
            n.heard = Self.clock
            nows[t.id] = n
        }
        Task {
            do { _ = try await TvLink.call.seek(t.address, as: TvLink.signer(t), ms) } catch { say("Couldn’t move it on \(t.name).") }
        }
        soon()
    }

    // MARK: - This iPhone's screen

    /// Whether this iPhone's screen is on that TV, or on its way to it. (`showing` clears `show` once it's over; how old `show` itself is says nothing.)
    func shows(on t: Tv?) -> Bool { !show.tv.isEmpty && show.tv == t?.id }

    /// How it is now, as the piece that sends the screen says.
    private func showing() {
        var now = ShowState.read()
        #if DEBUG // the screen tests can't start Apple's broadcast: as far as the app knows, it's on
        if Self.madeUp, let t = remote.tv, !t.isDemo { now = ShowState(tv: t.id, name: t.name, seen: true, at: Date()) }
        #endif
        let new = now.on ? now : ShowState()
        if new.tv != show.tv || new.seen != show.seen { show = new }
        openIt()
    }

    /// A link the TV can't get by itself (only for people signed in, say): open here, in its own app, once the TV shows this iPhone's screen.
    func openHere(_ link: URL) {
        toOpen = (link, Date().addingTimeInterval(180))
        openIt()
    }

    private func openIt() {
        guard let o = toOpen, !opens, show.seen, UIApplication.shared.applicationState != .background else { return }
        guard Date() < o.till else { return toOpen = nil }
        opens = true
        Task {
            try? await Task.sleep(nanoseconds: 900_000_000) // the TV shows this iPhone first
            let did = await UIApplication.shared.open(o.link)
            opens = false
            // (Not while Apple's sheet is still up, maybe: then once it's gone.)
            guard did || UIApplication.shared.applicationState == .active else { return }
            toOpen = nil
            if !did { say("Nothing on this iPhone opens that link.") }
        }
    }

    /// A link that the Share sheet couldn't get onto a TV: here with what this iPhone can do for it.
    private func offer(_ t: Tv, _ d: TvCall.Did) {
        guard let link = URL(string: d.show), !picking, pairing == nil else { return }
        if remote.tv?.id != t.id { use(t) }
        finding.typed = ""
        finding.closeAll()
        go(to: .browse)
        let a = Words.answer(d, t.name)
        answer = Answer(name: a.title, said: a.line, bad: true, show: link)
    }

    #if DEBUG
    private static var madeUp = CommandLine.arguments.contains("-showing")
    #endif

    func stopShowing() {
        #if DEBUG
        Self.madeUp = false
        #endif
        ShowState.askToStop()
        show = ShowState()
    }

    /// Why a TV can't take this iPhone's screen, and what to do instead (nil: it can).
    func whyNot(show t: Tv) -> String? {
        if t.isDemo { return "The demo TV can’t show it. A TV with Tele does." }
        if t.sendOnly { return "Open the Control Center, tap Screen Mirroring and pick \(t.name)." }
        return tooOld.contains(t.id) ? "Tele on \(t.name) is too old for this. It updates by itself within a day." : nil
    }

    // MARK: - What to watch

    /// The TV's shelf, when it's another TV's or half a minute old. `still`: he's looking at it already; if not, a TV that didn't answer
    /// the last time is asked again at once.
    func fetchShelf(still: Bool = false) {
        guard let t = remote.tv else { return }
        let clock = Self.clock
        if t.id == shelfOf, asksShelf || clock - shelfAt < 30 && (still || !shelfAway) { return }
        if t.id != shelfOf {
            shelf = nil // the last ones stay while the same TV is asked again
            answer = nil
        }
        shelfOf = t.id
        shelfAt = clock
        if t.isDemo {
            if shelf != DemoTv.shelf { shelf = DemoTv.shelf }
            shelfAway = false
            return
        }
        asksShelf = true
        Task {
            var got = Shelf(), away = false
            do {
                got = try await TvLink.call.shelf(t.address, as: TvLink.signer(t))
            } catch LinkError.refused {
                // from before 4.66, or a Samsung TV: it has none
            } catch { away = true }
            guard shelfOf == t.id else { return }
            asksShelf = false
            if !away || shelf == nil, shelf != got { shelf = got }
            if shelfAway != away { shelfAway = away }
        }
    }

    /// Something from the shelf, opened on the TV; the remote comes up with it.
    func open(_ i: Shelf.Item) { open(i.id, i.title) }

    /// Plays a title, an episode, a video or a channel on the TV in use, now. A TV that only takes links gets its link, and opens it.
    func play(_ id: String, _ title: String) {
        guard let t = remote.tv else { return }
        guard t.sendOnly else { return open(id, title, play: true) }
        guard let link = TitleInfo.link(id) else { return say("\(t.name) can’t open that from here.") }
        say("Opening \(title) on \(t.name)…")
        Task {
            do {
                let d = try await TvLink.send(t, text: link, subject: title)
                say(d.said.isEmpty ? "Sent to \(t.name)." : d.said)
            } catch { say(Words.why(error, t.name)) }
        }
    }

    func open(_ id: String, _ title: String, play: Bool = false) {
        guard let t = remote.tv, !sending else { return }
        if t.isDemo {
            remote.demo?.go(id)
            demoNow()
            return go(to: .remote)
        }
        sending = true
        say("\(play ? "Playing" : "Opening") \(title) on \(t.name)…")
        Task {
            defer { sending = false }
            do {
                let d = try await TvLink.call.go(t.address, as: TvLink.signer(t), id)
                guard d.ok else { return say(d.said.isEmpty ? "\(t.name) couldn’t \(play ? "play" : "open") it." : d.said) }
                hush()
                go(to: .remote)
                soon()
            } catch { say(Words.why(error, t.name)) }
        }
    }

    /// Words or a link, to the TV. Whether it took them.
    func send(_ text: String) async -> Bool {
        guard let t = remote.tv, !sending else { return false }
        sending = true
        answer = Answer(name: "", said: "Sending to \(t.name)…")
        defer { sending = false }
        do {
            let d = try await TvLink.send(t, text: text)
            let a = Words.answer(d, t.name)
            answer = Answer(name: a.title, said: a.line, bad: !a.ok, show: URL(string: d.show))
            UINotificationFeedbackGenerator().notificationOccurred(d.ok ? .success : .warning)
            if t.isDemo { remote.demo?.look() }
            soon()
            return d.ok
        } catch {
            answer = Answer(name: "Not sent", said: Words.why(error, t.name), bad: true)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            reload() // a TV that no longer knows this iPhone is forgotten here too
            return false
        }
    }

    // MARK: - Pairing and forgetting

    /// TVs found on this Wi-Fi that aren't paired.
    var others: [Found] { finder.found.filter { f in !tvs.contains { $0.id == f.id } } }

    func add(_ on: Bool) {
        adding = on
        if on { finder.lookAgain() } else { see() }
    }

    /// The TVs on this Wi-Fi are on a page of their own now, so they aren't new.
    private func see() {
        let all = seen.union(finder.found.map(\.id))
        guard all != seen else { return }
        seen = all
        Store.shared.change { $0.seen = all.sorted() }
    }

    func pair(_ f: Found) { pairing = Pairing(found: f, home: self) }

    func pair(at a: Address) { pair(Found(id: "", name: "your TV", address: a)) }

    /// Only the TV's own remote, for a TV that's paired already. `again`: another remote answered there, and he says it's all right.
    func pairRemote(_ t: Tv, again: Bool = false) {
        if again { Store.shared.change { $0.change(t.id) { $0.pin = nil } } }
        pairing = Pairing(remoteOf: t, home: self)
    }

    func tryDemo() { pair(Found(id: Tv.demoId, name: "Demo TV", address: Tv.demo().address)) }

    /// A TV just paired: kept, and the remote's from now on.
    func paired(_ t: Tv) {
        Store.shared.change { $0.put(t) }
        answers[t.id] = true
        adding = false
        page = .remote
        tvs = Store.shared.read().inOrder
        remote.show(t, connect: false) // the remote's own pairing comes next
        ask(t)
    }

    /// Pairing is over, one way or the other.
    func pairingDone() {
        pairing = nil
        reload()
        remote.wake()
        if let t = remote.tv { ask(t) }
    }

    /// His pick for a TV's place on the street.
    func move(_ t: Tv, to place: Int) {
        Store.shared.change { $0.change(t.id) { $0.place = place } }
        reload()
    }

    func forget(_ t: Tv) {
        if !t.isDemo {
            let who = TvLink.signer(t)
            Task { try? await TvLink.call.forget(t.address, as: who) } // out of reach: the TV keeps it until it's forgotten there
        }
        forgetHere(t)
    }

    private func forgetHere(_ t: Tv) {
        Store.shared.change { $0.forget(t.id) }
        answers[t.id] = nil
        nows[t.id] = nil
        if shelfOf == t.id { shelfOf = "" }
        reload()
        if tvs.isEmpty {
            page = .remote
            finder.lookAgain()
        }
    }
}
