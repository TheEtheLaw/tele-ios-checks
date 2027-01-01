import Foundation

/// Android TV's own remote (the "Android TV Remote Service" every Android TV has, the one Google's TV app uses), as Home
/// Assistant's androidtvremote2 (Apache 2.0) describes it: TLS with this iPhone's certificate; pairing on port 6467 (the
/// TV shows a 6-character code, both sides prove they have it), then on 6466 a session that takes key presses, held keys and
/// typing, and says whether the TV is on and how loud it is. The same as the Android remote's AtvLink.
/// (1.2, seen on the Shield) The TV says what its text field holds as its keyboard becomes the phone's, and after every change; and it takes
/// text sooner than keys, so letters sent right after Deletes went in first and were the ones deleted: now they wait for those.
enum Atv {
    static let pairPort = 6467, remotePort = 6466

    /// What this remote does; the TV keeps only what it does too.
    static let ping = 1, key = 2, typing = 4, power = 32, volume = 64, appLink = 512
    static let wants = ping | key | typing | power | volume | appLink

    /// How a key is pressed: a short press, or the start and the end of a held one.
    enum Press: Int, Sendable {
        case start = 1, end = 2, short = 3
    }

    // MARK: - The messages

    /// Pairing's outer message: version 2, status OK, and this step's part.
    private static func outer(_ field: Int, _ part: Proto.Out) -> Proto.Out { Proto.Out().num(1, 2).num(2, 200).msg(field, part) }

    static func pairingRequest(_ name: String) -> Proto.Out { outer(10, Proto.Out().str(1, "atvremote").str(2, name)) }

    /// Hexadecimal, 6 characters: the code Android TV shows.
    private static let hex6 = Proto.Out().num(1, 3).num(2, 6)

    static let options = outer(20, Proto.Out().msg(1, hex6).num(3, 1))
    static let configuration = outer(30, Proto.Out().msg(1, hex6).num(2, 1))

    static func secret(_ s: [UInt8]) -> Proto.Out { outer(40, Proto.Out().data(1, s)) }

    static func configureReply(_ features: Int) -> Proto.Out {
        Proto.Out().msg(1, Proto.Out().num(1, features).msg(2, Proto.Out().num(3, 1).str(4, "1").str(5, "atvremote").str(6, "1.0.0")))
    }

    static func setActiveReply(_ features: Int) -> Proto.Out { Proto.Out().msg(2, Proto.Out().num(1, features)) }

    static func pingReply(_ v: Int) -> Proto.Out { Proto.Out().msg(9, Proto.Out().num(1, v)) }

    static func keyMessage(_ code: Int, _ press: Press) -> Proto.Out { Proto.Out().msg(10, Proto.Out().num(1, code).num(2, press.rawValue)) }

    /// Letters the TV adds at its text field's cursor, the cursor left after them.
    static func textMessage(app: Int, field: Int, _ text: String) -> Proto.Out {
        let n = text.utf16.count
        return Proto.Out().msg(21, Proto.Out().num(1, app).num(2, field)
            .msg(3, Proto.Out().num(1, 1).msg(2, Proto.Out().num(1, n).num(2, n).str(3, text))))
    }

    // MARK: - Pairing's sum

    /// The secret both sides work out: SHA-256 of this iPhone's RSA numbers, the TV's, then the code's last four digits. The
    /// code's first two are the secret's first byte, so a typo shows here (nil).
    static func secret(mine: Der.RsaKey, theirs: Der.RsaKey, code: String) -> [UInt8]? {
        guard let c = Bits.unhex(code), c.count == 3 else { return nil }
        let s = Bits.sha256(mine.modulus + mine.exponent + theirs.modulus + theirs.exponent + c[1...])
        return s[0] == c[0] ? s : nil
    }
}

/// What can go wrong with a TV's own remote.
enum AtvError: Error, Equatable {
    /// The TV doesn't know this iPhone yet: pair first.
    case needsPairing
    /// Another TV answered at this TV's address, or its remote was reset: pair again.
    case notSameTv
    /// It connected, but never got ready for keys.
    case notReady
    /// It said nothing for too long.
    case quiet
    /// The TV answered pairing with this status.
    case said(Int)
    case odd(String)
}

/// One pairing with a TV's remote. Once it's made, the TV shows its code; `finish` with what was typed.
final class AtvPairing: @unchecked Sendable {
    private let line: SecureLine
    private let mine, theirs: Der.RsaKey
    private var reader = Proto.Reader()

    /// `mine`: this iPhone's certificate's key. `line`: open to the TV's pairing port.
    init(_ line: SecureLine, mine: Der.RsaKey, name: String) async throws {
        self.line = line
        self.mine = mine
        guard let t = Der.rsaKey(certificate: line.theirs) else {
            line.close()
            throw AtvError.odd("the TV's certificate")
        }
        theirs = t.key
        do {
            try await step(Atv.pairingRequest(name), answer: 11)
            try await step(Atv.options, answer: 20)
            try await step(Atv.configuration, answer: 31) // the TV shows its code now
        } catch {
            line.close()
            throw error
        }
    }

    /// True once paired; false if that isn't the code on the TV (it can be typed again).
    func finish(_ code: String) async throws -> Bool {
        guard let s = Atv.secret(mine: mine, theirs: theirs, code: code) else { return false }
        try await step(Atv.secret(s), answer: 41)
        return true
    }

    func close() { line.close() }

    /// Sends one step and waits for the TV's answer: it must be OK and carry `answer`.
    private func step(_ m: Proto.Out, answer: Int) async throws {
        let line = line
        line.send(m.framed)
        let r = try await within(10, stop: { line.close() }) { [self] in
            while true {
                if let r = try reader.next() { return r }
                guard let b = try await line.receive() else { throw LinkError.odd("the TV closed the line") }
                reader.add(b)
            }
        }
        guard r.num(2) == 200 else { throw AtvError.said(r.num(2)) }
        guard r.has(answer) else { throw AtvError.odd("another answer") }
    }
}

/// A session with a TV's remote, from when it takes keys until either side ends it.
final class AtvSession: @unchecked Sendable {
    /// What the TV says.
    enum News: Equatable, Sendable {
        /// Ready for keys, and whether the TV's screen is on (said again when that changes).
        case ready(on: Bool)
        case volume(level: Int, max: Int, muted: Bool)
        /// A text field on the TV wants typing: what's in it now, and its name.
        case typing(value: String, label: String)
        /// What the TV's text field holds (nil: none has the focus), and its name. `fresh`: another field, or the same one begun anew, not a
        /// change told back.
        case field(value: String?, label: String, fresh: Bool)
        /// The app that's up on the TV (its package).
        case front(String)
        /// The TV ended it, or it broke (not said when this side closed it).
        case ended
    }

    private let line: SecureLine
    private let news: @Sendable (News) -> Void
    private let lock = NSLock()
    // Under the lock:
    private var features = Atv.wants, app = 0, field = 0, haveApp = false, haveField = false
    private var messages = 0, ready = false, over = false, closedHere = false, heard = Date()
    private var waiting: CheckedContinuation<Void, Error>?
    /// Keys and typing go out one after the other, off the main thread: letters may have to wait for the Deletes before them.
    private let out = DispatchQueue(label: "tv-keys", qos: .userInteractive)
    /// The TV's text field, all under this: what it holds as the TV last said (nil: it hasn't, or there's none) and its cursor; what it should
    /// hold after all that was sent (nil: not known); how many changes were sent, how many the TV has told back (one word for each letter or
    /// Delete), the last Delete's place among them; when the last change and the last Delete went.
    private let fieldLock = NSCondition()
    private var has: String?, hasAt = 0, should: String?
    private var went = 0, back = 0, cut = 0
    private var sentAt = Date.distantPast, cutAt = Date.distantPast

    /// The TV's remote's fingerprint, to know it's the same TV next time.
    let pin: String
    private(set) var model = "", maker = "", version = ""

    private init(_ line: SecureLine, pin: String, news: @escaping @Sendable (News) -> Void) {
        self.line = line
        self.pin = pin
        self.news = news
    }

    /// The fingerprint of a TV's certificate.
    static func pin(_ certificate: [UInt8]) -> String? { Der.rsaKey(certificate: certificate).map { Bits.hex(Bits.sha256($0.info)) } }

    /// Starts a session over a line that's open to the TV's remote port. `pin`: its fingerprint from before (nil the first
    /// time). Waits until the TV takes keys. `quiet`: how long the TV may say nothing (it pings every few seconds).
    static func start(_ line: SecureLine, pin: String?, wait: Double = 8, quiet: Double = 16, news: @escaping @Sendable (News) -> Void) async throws -> AtvSession {
        guard let p = self.pin(line.theirs) else {
            line.close()
            throw AtvError.odd("the TV's certificate")
        }
        if let pin, pin != p {
            line.close()
            throw AtvError.notSameTv
        }
        let s = AtvSession(line, pin: p, news: news)
        Task.detached { await s.read() }
        Task.detached { await s.watch(quiet) }
        do {
            try await within(wait, stop: { s.finish(AtvError.notReady) }) { try await s.untilReady() }
        } catch LinkError.timedOut {
            throw AtvError.notReady
        }
        return s
    }

    private func untilReady() async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            lock.lock()
            if ready {
                lock.unlock()
                c.resume()
            } else if over {
                let e = messages == 0 ? AtvError.needsPairing : AtvError.notReady
                lock.unlock()
                c.resume(throwing: e)
            } else {
                waiting = c
                lock.unlock()
            }
        }
    }

    private func read() async {
        var reader = Proto.Reader()
        do {
            while let b = try await line.receive() {
                reader.add(b)
                lock.withLock { heard = Date() }
                while let m = try reader.next() { try handle(m) }
            }
            finish(nil)
        } catch {
            finish(error)
        }
    }

    /// Ends the session once the TV has said nothing for `quiet` seconds.
    private func watch(_ quiet: Double) async {
        while !lock.withLock({ over }) {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if lock.withLock({ !over && Date().timeIntervalSince(heard) > quiet }) { finish(AtvError.quiet) }
        }
    }

    /// The session's over, whoever ended it. A TV that doesn't know this iPhone's certificate ends it before it says a word.
    private func finish(_ why: Error?) {
        lock.lock()
        if over {
            lock.unlock()
            return
        }
        over = true
        let c = waiting, wasReady = ready, ours = closedHere, silent = messages == 0
        waiting = nil
        lock.unlock()
        line.close()
        fieldLock.withLock { fieldLock.broadcast() } // nothing more will be told
        if let c {
            c.resume(throwing: why as? AtvError == .notReady ? AtvError.notReady : silent ? AtvError.needsPairing : AtvError.notReady)
        } else if wasReady && !ours {
            news(.ended)
        }
    }

    private func handle(_ m: Proto.In) throws {
        lock.withLock { messages += 1 }
        if m.has(1) { // the TV's features and what it is
            let c = try m.msg(1), d = try c.msg(2)
            let f = Atv.wants & c.num(1)
            lock.withLock {
                features = f
                model = d.str(1)
                maker = d.str(2)
                version = d.str(6)
            }
            line.send(Atv.configureReply(f).framed)
        } else if m.has(2) { // active
            line.send(Atv.setActiveReply(lock.withLock { features }).framed)
        } else if m.has(40) { // started: ready for keys
            let on = try m.msg(40).bool(1)
            lock.lock()
            ready = true
            let c = waiting
            waiting = nil
            lock.unlock()
            news(.ready(on: on))
            c?.resume()
        } else if m.has(8) { // a ping
            line.send(Atv.pingReply(try m.msg(8).num(1)).framed)
        } else if m.has(50) { // the volume
            let v = try m.msg(50)
            news(.volume(level: v.num(7), max: v.num(6), muted: v.bool(8)))
        } else if m.has(20) { // the app that's up, and its text field
            let k = try m.msg(20), a = try k.msg(1).num(1), f = try k.msg(2).num(1), name = try k.msg(1).str(12)
            lock.withLock {
                app = a
                field = f
                haveApp = a != 0
                haveField = f != 0
            }
            if !name.isEmpty { news(.front(name)) }
            heard(f != 0 ? try k.msg(2) : nil, fresh: true)
        } else if m.has(22) { // a text field wants typing, or the TV tells back what was just typed here
            let f = try m.msg(22).msg(2)
            lock.withLock {
                field = f.num(1)
                haveField = true
            }
            let mine = fieldLock.withLock { back < went && Date().timeIntervalSince(sentAt) < 1.5 }
            heard(f, fresh: false)
            if !mine { news(.typing(value: f.str(2), label: f.str(6))) }
        } else if m.has(23) { // where its cursor is
            let at = try m.msg(23).num(3)
            fieldLock.withLock {
                hasAt = at
                fieldLock.broadcast()
            }
        } else if m.has(21) { // the TV's own typing
            let b = try m.msg(21)
            lock.withLock {
                if !haveApp { app = b.num(1) }
                if !haveField { field = b.num(2) }
            }
        }
    }

    private func heard(_ f: Proto.In?, fresh: Bool) {
        let value = f?.str(2)
        fieldLock.withLock {
            has = value
            hasAt = f?.num(4) ?? 0
            if fresh { // its keyboard became the phone's, or another field: from the start
                back = went
                should = value
            } else if back < went { // (never ahead of what was sent: the TV's own changes are told the same way)
                back += 1
            }
            fieldLock.broadcast()
        }
        if fresh, let value { typing(from: value) }
        news(.field(value: value, label: f?.str(6) ?? "", fresh: fresh))
    }

    /// What the TV's text field holds now: the TV's own word for it, but while a change is on its way (a second at most), and where it says
    /// there's nothing though there should be (a password's field, maybe): then `assumed`, what it should, after all that was sent.
    private func holds(_ assumed: String) -> String {
        fieldLock.withLock {
            guard let has, has != assumed, !has.isEmpty, Date().timeIntervalSince(sentAt) >= 1 else { return assumed }
            return has
        }
    }

    var isOpen: Bool { lock.withLock { !over && !closedHere } }

    /// A key: a short press, or `start` then `end` for a held one.
    func key(_ code: Int, _ press: Atv.Press = .short) { out.async { [self] in send(code, press) } }

    private func send(_ code: Int, _ press: Atv.Press = .short) { line.send(Atv.keyMessage(code, press).framed) }

    /// What the field holds as far as this iPhone knows (on `out` alone).
    private var mine = ""

    /// The typing box opened here, with this in it.
    func typing(from value: String) { out.async { [self] in mine = value } }

    /// The TV's text field to hold this: only what's different goes (Deletes, then letters), after the keys before it.
    func type(_ want: String) {
        out.async { [self] in
            let d = TypeDiff(from: holds(mine), to: want)
            if !d.isNothing { change(d) }
            mine = want
        }
    }

    /// Waits for the TV to say so; `seconds` at most. Called under `fieldLock`.
    private func await(_ seconds: Double, _ there: () -> Bool) {
        let till = Date().addingTimeInterval(seconds)
        while !there(), !lock.withLock({ over }) { if !fieldLock.wait(until: till) { return } }
    }

    /// Delete this many times, then add these letters. A cursor left in the middle goes to the end first, and the letters wait for the Deletes:
    /// the TV takes text sooner than keys.
    private func change(_ d: TypeDiff) {
        fieldLock.lock()
        defer { fieldLock.unlock() }
        if let has, should == nil || Date().timeIntervalSince(sentAt) >= 1 {
            should = has
            back = went
        }
        let base = should
        if let now = has, back >= went, hasAt < now.utf16.count {
            send(Key.end)
            self.await(0.4) { has == nil || hasAt >= (has ?? "").utf16.count }
        }
        for _ in 0..<d.deletes { send(Key.delete) }
        // What it says can't be right (a password's field, say): then a moment for the Deletes is all there is.
        let left = base.flatMap { TypeDiff.without($0, d.deletes) }
        should = left
        if d.deletes > 0 {
            sentAt = Date()
            cutAt = sentAt
            went += d.deletes
            cut = went
        }
        guard !d.insert.isEmpty else { return }
        if left != nil {
            self.await(0.8) { has == nil || back >= cut }
        } else {
            let since = Date().timeIntervalSince(cutAt)
            if since < 0.25 { self.await(0.25 - since) { false } }
        }
        if left != nil, let has, back < cut { // it didn't tell them all back: what it says now is what's there
            should = has + d.insert
            back = went
        } else {
            should = left.map { $0 + d.insert }
        }
        went += 1
        sentAt = Date()
        let (a, f) = lock.withLock { (app, field) }
        line.send(Atv.textMessage(app: a, field: f, d.insert).framed)
    }

    /// After the keys and letters before it.
    func close() {
        lock.withLock { closedHere = true }
        out.async { [self] in finish(nil) }
    }
}

/// Android's key codes, the ones a remote has.
enum Key {
    static let up = 19, down = 20, left = 21, right = 22, ok = 23
    static let back = 4, home = 3, settings = 176
    static let playPause = 85, rewind = 89, forward = 90
    static let volumeUp = 24, volumeDown = 25, mute = 164
    static let power = 26, enter = 66, delete = 67, end = 123
}
