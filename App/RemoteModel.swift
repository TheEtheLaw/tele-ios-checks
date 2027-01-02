import SwiftUI

/// The remote for one TV: connected while the app is on screen, trying again by itself when it can't be, and the iPhone as
/// the TV's keyboard. All through the TV's own remote service (`AtvSession`), which is what Google's TV app uses too.
@MainActor
final class RemoteModel: ObservableObject {
    enum State: Equatable {
        case connecting
        case on, asleep
        /// It can't connect, and why; it tries again by itself.
        case trouble(String)
        /// The TV's remote doesn't know this iPhone (yet).
        case needsPairing
        /// Another remote answers at the TV's address than the one that was paired (it may have been reset).
        case changed
        /// This TV takes what's sent to it, but has no remote service (a Samsung TV).
        case sendOnly
    }

    /// How loud the TV is, in its own steps. `max` 0: it doesn't say.
    struct Volume: Equatable {
        var level = 0, max = 0
        var muted = false

        func percent(_ steps: Int) -> Int { max > 0 ? Int((100 * Double(steps) / Double(max)).rounded()) : 0 }
    }

    /// The typing box: what the TV calls it.
    struct Typing: Equatable {
        var label: String
    }

    @Published private(set) var tv: Tv?
    @Published private(set) var state = State.connecting
    @Published private(set) var volume = Volume()
    /// The volume's bar was dragged to here (steps); nil: nowhere.
    @Published private(set) var wanted: Int?
    /// The app that's up on the TV (its package).
    @Published private(set) var front = ""
    @Published var typing: Typing?
    @Published var typed = "" { didSet { if typing != nil, !quiet, typed != oldValue { changed() } } }
    /// The demo TV, when that's the TV.
    @Published private(set) var demo: DemoTv?

    weak var home: HomeModel?
    private var awake = false, connecting = false, quiet = false
    private var session: AtvSession?
    /// Goes up with every new try or TV, so that news from an old one is left alone.
    private var turn = 0
    private var retry: Task<Void, Never>?, saying: Task<Void, Never>?, typingSoon: Task<Void, Never>?, stillTyping: Task<Void, Never>?
    private var sent = 0
    private var lastNote = ""

    // MARK: - Which TV

    func show(_ t: Tv?, connect: Bool = true) {
        if let t, t.id == tv?.id {
            update(t)
            if connect { self.connect() }
            return
        }
        if t == nil, tv == nil { return }
        closeTyping()
        drop()
        tv = t
        volume = Volume()
        wanted = nil
        front = ""
        startingSince = nil
        state = t?.sendOnly == true ? .sendOnly : .connecting
        demo = t?.isDemo == true ? DemoTv(self) : nil
        if connect { self.connect() }
    }

    /// The same TV, changed (its name or address, or that it has no remote).
    private func update(_ t: Tv) {
        if t != tv { tv = t }
        if t.sendOnly, session == nil, state == .connecting, !t.hasRemote { state = .sendOnly }
        if !t.sendOnly, state == .sendOnly { state = .connecting }
    }

    /// The app came on screen.
    func wake() {
        awake = true
        startingSince = nil
        demo?.look()
        connect()
    }

    /// The app went off screen: the session ends, and the TV gets its own keyboard back.
    func sleep() {
        closeTyping()
        awake = false
        drop()
        if state == .on || state == .asleep { state = .connecting } // it says so again when it's back
    }

    private func drop() {
        turn += 1
        tvField = nil
        retry?.cancel()
        saying?.cancel()
        stepping?.cancel()
        wanted = nil
        connecting = false
        if let tv, session != nil {
            tellHome(tv) { try await TvLink.call.remote($0, as: $1, false) }
            if sent > 0 { note("remote: \(sent) key\(sent == 1 ? "" : "s") sent") }
        }
        sent = 0
        session?.close()
        session = nil
    }

    // MARK: - Connecting

    func connect() {
        guard awake, !connecting, session == nil, let t = tv, home?.pairing == nil else { return }
        retry?.cancel()
        if t.isDemo { return demoChanged() }
        turn += 1
        let mine = turn
        connecting = true
        switch state {
        case .trouble, .sendOnly: break // it stays said until this try says otherwise
        default: state = .connecting
        }
        Task {
            do {
                let me = try await Task.detached(priority: .userInitiated) { try Me.of(t) }.value
                var at = t.address
                var line: SecureLine
                do {
                    line = try await me.line(at.host, port: Atv.remotePort)
                } catch let e as LinkError where e == .unreachable || e == .timedOut || e == .nobodyHome {
                    // Tele answers there, and its own remote doesn't: it's the TV all right.
                    if e == .nobodyHome, (try? await TvLink.call.hello(at, seconds: 3))?.id == t.id { throw e }
                    // Its address may have changed: wherever it is on the Wi-Fi now.
                    guard let f = await Finder.find(t.id, seconds: 4), f.address != at else { throw e == .nobodyHome ? LinkError.unreachable : e }
                    at = f.address
                    Store.shared.change { $0.change(t.id) { $0.address = at } }
                    line = try await me.line(at.host, port: Atv.remotePort)
                } catch LinkError.tls {
                    throw AtvError.needsPairing // the TV turned this iPhone's certificate away
                }
                let (news, say) = AsyncStream.makeStream(of: AtvSession.News.self)
                let s = try await AtvSession.start(line, pin: t.pin) { say.yield($0) }
                guard mine == turn, awake else {
                    s.close()
                    return
                }
                connected(s, t, at)
                listen(news, mine)
            } catch {
                guard mine == turn else { return }
                failed(error, t)
            }
        }
    }

    /// What the TV says, until another connection takes this one's place.
    private func listen(_ news: AsyncStream<AtvSession.News>, _ mine: Int) {
        Task { [weak self] in
            for await n in news {
                guard let self, mine == self.turn else { break }
                self.heard(n)
            }
        }
    }

    private func connected(_ s: AtvSession, _ t: Tv, _ at: Address) {
        connecting = false
        startingSince = nil
        session = s
        lastNote = ""
        if t.pin == nil || t.address != at || t.sendOnly {
            Store.shared.change {
                $0.change(t.id) {
                    $0.pin = s.pin
                    $0.address = at
                    $0.sendOnly = false
                }
            }
            home?.reload()
        }
        if typing != nil, goes == .other { // typed while it wasn't there
            s.typing(from: gone)
            sendTyped()
        }
        note("remote: connected to \([s.maker, s.model].filter { !$0.isEmpty }.joined(separator: " ")), its remote \(s.version)")
        // While the remote is open, the TV hears it every 20 s: the iPhone is the TV's keyboard in every app.
        saying = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let t = self.tv else { return }
                self.tellHome(t) { try await TvLink.call.remote($0, as: $1, true) }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    /// Since when Tele on the TV answers but its own remote doesn't yet: the TV is starting (nil: it isn't). That long it's "Connecting", then it's said.
    private var startingSince: Date?
    private static let starts: TimeInterval = 60

    private func starting() {
        if startingSince == nil { note("remote: nothing there yet, though Tele is up: the TV is starting") }
        let since = startingSince ?? Date(), late = Date().timeIntervalSince(since) >= Self.starts
        startingSince = since
        state = late ? .trouble("Tele is up on it, but the TV’s own remote isn’t. Turn the TV off and on again.") : .connecting
        again(after: late ? 4 : 1.5)
    }

    private func failed(_ e: Error, _ t: Tv) {
        connecting = false
        if t.hasRemote, case LinkError.nobodyHome = e { return starting() }
        startingSince = nil
        if t.sendOnly, case LinkError.nobodyHome = e {} else if t.sendOnly, e is LinkError { // a Samsung TV that's off, say
            state = .sendOnly
            again(after: 10)
            return
        }
        switch e {
        case AtvError.needsPairing:
            state = .needsPairing
        case AtvError.notSameTv:
            note("remote: another TV's remote, or it was reset")
            state = .changed
        case LinkError.nobodyHome:
            state = .sendOnly
            if !t.sendOnly {
                Store.shared.change { $0.change(t.id) { $0.sendOnly = true } }
                home?.reload()
            }
            again(after: 10) // (asked now and then all the same)
        default:
            note("remote: \(e)")
            state = .trouble(Words.remote(e, t.name))
            again(after: 4)
        }
    }

    private func again(after seconds: Double) {
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { self?.connect() }
        }
    }

    // MARK: - What the TV says

    private func heard(_ n: AtvSession.News) {
        switch n {
        case .ready(let on):
            state = on ? .on : .asleep
            home?.soon()
        case .volume(let level, let max, let muted):
            loud(Volume(level: level, max: Swift.max(0, max), muted: muted))
        case .typing(let value, let label):
            if Date().timeIntervalSince(typingClosed) > 0.7 { openTyping(value, label) } // (not by what was typed as it closed)
        case .field(let value, let label, let fresh):
            fieldSaid(value, label, fresh)
        case .front(let app):
            if app != front {
                front = app
                home?.soon()
            }
        case .ended:
            session = nil
            saying?.cancel()
            state = .connecting
            again(after: 0.6)
        }
    }

    // MARK: - Keys

    /// Whether a key reaches the TV right now.
    var live: Bool { state == .on || state == .asleep }

    func press(_ key: Int, _ how: Atv.Press = .short) {
        if how != .end, key == Key.playPause { home?.turned() }
        defer { if key != Key.volumeUp, key != Key.volumeDown, key != Key.mute { home?.soon() } }
        if let demo {
            demo.press(key, how)
            return
        }
        guard let session else {
            if state != .needsPairing, state != .changed { connect() }
            return
        }
        session.key(key, how)
        if how != .start { sent += 1 }
    }

    // MARK: - The volume

    private var stepping: Task<Void, Never>?
    /// The way it goes to where the bar was dragged, how many more keys that takes at most, and whether the finger's still on.
    private var way = 0, left = 0, dragging = false

    /// The TV said how loud it is.
    private func loud(_ v: Volume) {
        if v != volume { volume = v }
        if wanted != nil { step(after: 0) }
    }

    /// The bar was dragged to here (steps). `over`: and let go.
    func drag(to steps: Int, over: Bool) {
        let to = min(volume.max, max(0, steps))
        dragging = !over
        if to != wanted {
            if wanted != nil, (to - volume.level).signum() != way { way = 0 }
            wanted = to
            left = abs(to - volume.level) + 2
        }
        step(after: 0)
    }

    /// A key toward where it was dragged, each after the TV said what the last one did; it stops there, or once past it.
    private func step(after ms: UInt64) {
        stepping?.cancel()
        stepping = Task { [weak self] in
            if ms > 0 { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
            guard let self, !Task.isCancelled, let want = self.wanted else { return }
            let to = (want - self.volume.level).signum()
            if to == 0 || self.way != 0 && to != self.way || self.left <= 0 {
                if !self.dragging { self.wanted = nil }
                self.way = 0
                return
            }
            self.way = to
            self.left -= 1
            self.step(after: 260) // if the TV doesn't say anything first
            self.press(to > 0 ? Key.volumeUp : Key.volumeDown)
        }
    }

    // MARK: - Typing

    /// Where what's typed goes: Tele's own text box on the TV, over the phone link (`TypeLink`: what's in it shows here at once, and the two stay the
    /// same), or another app's, through the TV's remote service. Asked as the box opens, and held for that moment.
    private enum Where { case asking, tele, other }

    private var goes = Where.other
    private var tele: TypeLink?
    /// Goes up with every typing box opened or closed here, so that news for an old one is left alone.
    private var box = 0
    /// What the TV's remote service says its text field holds (nil: nothing said, or none has the focus), its name, and whether that was said of
    /// another field than before, not as a change told back.
    private var tvField: (value: String, label: String, fresh: Bool)?
    /// What's typed has gone to the TV's remote service as far as this.
    private var gone = ""
    private var typedAt = Date.distantPast, typingClosed = Date.distantPast
    private var asking: Task<Void, Never>?, adopting: Task<Void, Never>?

    /// Opens the typing box: by the TV (its text field wants typing, `value` is what's in it), or by the button (nil: what the TV said last).
    func openTyping(_ value: String? = nil, _ label: String = "") {
        guard let t = tv, !t.sendOnly, typing == nil else { return } // (open: it's kept the same by itself)
        let v = value ?? tvField?.value ?? "", l = value == nil ? tvField?.label ?? "" : label
        gone = v
        typedAt = .distantPast
        session?.typing(from: v)
        typing = Typing(label: "")
        write(v, l)
        demo?.type(v)
        stillTyping?.cancel()
        stillTyping = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let t = self.tv else { return }
                self.tellHome(t) { try await TvLink.call.typing($0, as: $1, true) }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
        askBox(t, v)
    }

    func closeTyping() {
        guard typing != nil else { return }
        if goes == .asking { goes = .other }
        sendTyped()
        tele?.close()
        tele = nil
        box += 1
        asking?.cancel()
        adopting?.cancel()
        typing = nil
        typingClosed = Date()
        stillTyping?.cancel()
        if let tv { tellHome(tv) { try await TvLink.call.typing($0, as: $1, false) } }
    }

    /// The keyboard's own Go key: the box's own Search on the TV, or Enter in another app.
    func enterTyped() {
        if tele?.go() != true {
            if goes == .asking { otherWay() }
            sendTyped()
            press(Key.enter)
        }
        closeTyping()
    }

    /// Whether the text box with the focus on the TV is Tele's own, and what's in it.
    private func askBox(_ t: Tv, _ shown: String) {
        asking?.cancel()
        guard !t.isDemo else {
            goes = .other
            return
        }
        goes = .asking
        box += 1
        let mine = box
        let who = TvLink.signer(t), at = t.address, call = TvLink.call
        let link = TypeLink(.init(look: { try await call.field(at, as: who, after: $0, wait: $1) }, put: { try await call.type(at, as: who, box: $0, $1, $2, $3, go: $4) }),
                            shown: shown) { [weak self] text, hint in
            guard let self, self.box == mine else { return }
            self.gone = text
            self.write(text, hint)
        } own: { [weak self] yes in
            guard let self, self.box == mine else { return }
            if yes {
                self.goes = .tele
                self.asking?.cancel()
                self.typingSoon?.cancel()
            } else {
                if self.goes == .tele { self.gone = Straight.text(self.typed) } // (all of it went to Tele's box)
                self.otherWay()
            }
        }
        tele = link
        link.start()
        asking = Task { [weak self] in // the TV doesn't say in time whether it's Tele's: what he typed goes the other way
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if !Task.isCancelled, let self, self.goes == .asking { self.otherWay() }
        }
    }

    private func otherWay() {
        goes = .other
        asking?.cancel()
        if typing != nil, Straight.text(typed) != gone { soon() } // typed while the TV was asked
    }

    /// Words in the typing box that he didn't type here.
    private func write(_ text: String, _ label: String) {
        quiet = true
        if typed != text { typed = text }
        quiet = false
        let l = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !l.isEmpty { typing?.label = l }
    }

    /// He typed here.
    private func changed() {
        typedAt = Date()
        tele?.typed(Straight.text(typed))
        if goes == .other { soon() }
    }

    /// What the TV's remote service says of its text field. Typed on the TV meanwhile, in an app, or the focus went on to its next field (a
    /// password after a name): the box here shows that once he isn't typing. What the TV says back of his own letters changes nothing.
    private func fieldSaid(_ value: String?, _ label: String, _ fresh: Bool) {
        tvField = value.map { (value: $0, label: label, fresh: fresh) }
        guard typing != nil, goes == .other else { return }
        adopting?.cancel()
        adopting = Task { [weak self] in
            try? await Task.sleep(nanoseconds: fresh ? 30_000_000 : 120_000_000)
            while !Task.isCancelled {
                guard let self, self.typing != nil, self.goes == .other, let f = self.tvField, !f.value.isEmpty || f.fresh else { return }
                let wait = (f.fresh ? 0.4 : 1.2) - Date().timeIntervalSince(self.typedAt)
                if wait <= 0 {
                    if f.value != Straight.text(self.typed) {
                        self.gone = f.value
                        self.session?.typing(from: f.value)
                        self.write(f.value, f.label)
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: UInt64((wait + 0.05) * 1_000_000_000))
            }
        }
    }

    /// What's typed goes a moment after the last letter, so a word typed fast goes in a few pieces, not one per letter.
    private func soon() {
        typingSoon?.cancel()
        typingSoon = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            if !Task.isCancelled { self?.sendTyped() }
        }
    }

    private func sendTyped() {
        typingSoon?.cancel()
        guard goes == .other else { return }
        let now = Straight.text(typed)
        guard now != gone else { return }
        tele?.wentElsewhere()
        if let demo {
            demo.type(now)
        } else if let session {
            session.type(now)
            sent += 1
        } else {
            return connect() // (it goes once the TV's there)
        }
        gone = now
    }

    // MARK: - Telling the TV

    /// Quietly nothing when it's out of reach, or a TV app from before this.
    private func tellHome(_ t: Tv, _ what: @escaping @Sendable (Address, TvCall.Signer) async throws -> Void) {
        guard !t.isDemo else { return }
        let who = TvLink.signer(t)
        Task.detached { try? await what(t.address, who) }
    }

    /// A line for the TV's log (its remote can't say why it turned this iPhone away; this way the TV's log has it). The same
    /// line only once in a row.
    private func note(_ line: String) {
        guard let tv, line != lastNote else { return }
        lastNote = line
        tellHome(tv) { try await TvLink.call.note($0, as: $1, line) }
    }

    // MARK: - From the demo TV

    func demoChanged() {
        guard let demo else { return }
        let s = demo.on ? State.on : .asleep
        if s != state { state = s }
        loud(Volume(level: demo.volume, max: 100, muted: demo.muted))
        home?.demoNow()
    }
}
