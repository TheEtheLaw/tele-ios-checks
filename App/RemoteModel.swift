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
    @Published var typed = "" { didSet { if typing != nil, !quiet { soon() } } }
    /// The demo TV, when that's the TV.
    @Published private(set) var demo: DemoTv?

    weak var home: HomeModel?
    private var awake = false, connecting = false, quiet = false
    private var session: AtvSession?
    /// Goes up with every new try or TV, so that news from an old one is left alone.
    private var turn = 0
    private var retry: Task<Void, Never>?, saying: Task<Void, Never>?, typingSoon: Task<Void, Never>?, stillTyping: Task<Void, Never>?
    /// What the TV's text field holds, as far as this iPhone knows.
    private var fieldHas = ""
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
        state = t?.sendOnly == true ? .sendOnly : .connecting
        demo = t?.isDemo == true ? DemoTv(self) : nil
        if connect { self.connect() }
    }

    /// The same TV, changed (its name or address, or that it has no remote).
    private func update(_ t: Tv) {
        if t != tv { tv = t }
        if t.sendOnly, session == nil, state == .connecting { state = .sendOnly }
    }

    /// The app came on screen.
    func wake() {
        awake = true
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
                let me = try await Task.detached(priority: .userInitiated) { try Me.kept() }.value
                var at = t.address
                var line: SecureLine
                do {
                    line = try await me.line(at.host, port: Atv.remotePort)
                } catch let e as LinkError where e == .unreachable || e == .timedOut {
                    // Its address may have changed: wherever it is on the Wi-Fi now.
                    guard let f = await Finder.find(t.id, seconds: 4), f.address != at else { throw e }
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

    private func failed(_ e: Error, _ t: Tv) {
        connecting = false
        if t.sendOnly, case LinkError.nobodyHome = e {} else if t.sendOnly, e is LinkError { // a Samsung TV that's off, say
            state = .sendOnly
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
            openTyping(value, label)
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

    /// Opens the typing box: by the TV (its text field wants typing, `value` is what's in it), or by the button.
    func openTyping(_ value: String = "", _ label: String = "") {
        guard let t = tv, !t.sendOnly else { return }
        if typing == nil || value != fieldHas { // the same field again, with what it's known to hold: what's typed here stays
            fieldHas = value
            quiet = true
            typed = value
            quiet = false
        }
        typing = Typing(label: label.trimmingCharacters(in: .whitespacesAndNewlines))
        demo?.type(value)
        stillTyping?.cancel()
        stillTyping = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let t = self.tv else { return }
                self.tellHome(t) { try await TvLink.call.typing($0, as: $1, true) }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    func closeTyping() {
        guard typing != nil else { return }
        sendTyped()
        typing = nil
        stillTyping?.cancel()
        if let tv { tellHome(tv) { try await TvLink.call.typing($0, as: $1, false) } }
    }

    /// The keyboard's own Go key: Enter on the TV.
    func enterTyped() {
        sendTyped()
        press(Key.enter)
        closeTyping()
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
        let typed = Straight.text(self.typed)
        let d = TypeDiff(from: fieldHas, to: typed)
        guard !d.isNothing else { return }
        if let demo {
            demo.type(typed)
        } else if let session {
            session.edit(d)
            sent += d.deletes + (d.insert.isEmpty ? 0 : 1)
        } else {
            return connect()
        }
        fieldHas = typed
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
