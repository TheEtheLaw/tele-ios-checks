import Foundation

/// This iPhone's side of the phone link: asking a TV who it is, pairing with the code it shows, and sending it things,
/// each request after pairing signed with the pair's key (`Wire`), and encrypted both ways to a TV whose app takes that (from 4.82 on). The
/// TV's side is its app's PhoneServer.
struct TvCall: Sendable {
    let dialer: Dialer
    /// The clock (the tests move it).
    var now: @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    /// Told once of a pair's key whose TV takes encrypted requests, to keep it with the TV (`Tv.sealed`).
    var keep: (@Sendable ([UInt8]) -> Void)?

    /// Who signs: this iPhone's id and the pair's key.
    struct Signer: Sendable {
        let phone: String
        let key: [UInt8]
        /// Its TV has taken encrypted requests before: nothing goes to it in any other way again.
        var sealed = false
    }

    /// What a TV says about itself.
    struct Hello: Equatable, Sendable {
        let id, name: String
        /// Whether it still knows this iPhone; nil if it wasn't asked.
        let paired: Bool?
        /// What it says it is ("box", "projector"), once it knows this iPhone.
        var kind: String?
        /// It can show this iPhone's screen (its app from 4.72 on).
        var screen = false
        /// A link shared to it that it couldn't get by itself: it says so once, for the app to offer this iPhone's screen (from 4.77 on).
        var later: Did?
    }

    /// Where this iPhone's screen goes, and the most the TV takes of it.
    struct Screen: Equatable, Sendable {
        let port: Int
        let nonce: String
        let w, h, fps: Int
        let hevc: Bool
    }

    /// What the TV did with something sent to it.
    struct Did: Equatable, Sendable {
        let ok: Bool
        /// What it's about ("Dune: Part Two"), and what the TV did (or why it didn't), in words.
        let name, said: String
        /// The link, when the TV can't get it by itself and this iPhone can show it there by its own screen ("": not so; its app from 4.74 on).
        var show = ""
        /// That link waits on the TV for this iPhone's app (`Hello.later`).
        var kept = false
    }

    func hello(_ at: Address, as who: Signer? = nil, seconds: Double = 5) async throws -> Hello {
        let r: [String: Any]
        do {
            r = try await call(at, "GET", "/hello", nil, who, seconds)
        } catch LinkError.refused(_, "unpaired") where who != nil { // (an encrypted one gets no further than that)
            let h = try await hello(at, seconds: seconds)
            return Hello(id: h.id, name: h.name, paired: false)
        }
        guard let id = r["tv"] as? String, Wire.isId(id) else { throw LinkError.odd("not a TV") }
        var h = Hello(id: id, name: Self.name(r), paired: r["paired"] as? Bool, kind: r["kind"] as? String, screen: (r["screen"] as? Int ?? 0) > 0)
        if let l = r["later"] as? [String: Any], let link = Self.link(l["link"]) { h.later = Did(ok: false, name: "", said: l["why"] as? String ?? "", show: link) }
        return h
    }

    /// Asks the TV to show a pairing code for this iPhone; the TV, and how many digits its code has. Anyone on the Wi-Fi can read the name here.
    func startPairing(_ at: Address, phone: String, phoneName: String) async throws -> (tv: Hello, digits: Int) {
        let r = try await call(at, "POST", "/pair/start", ["phone": phone, "name": phoneName], nil, 15)
        guard let id = r["tv"] as? String, Wire.isId(id) else { throw LinkError.odd("not a TV") }
        return (Hello(id: id, name: Self.name(r), paired: nil), r["digits"] as? Int ?? Wire.codeDigits)
    }

    /// Pairs with the code the TV shows: the pair's key. A wrong code is `refused` with "code" (the TV takes three tries
    /// per code), too many is "tries" (a new code is needed).
    func pair(_ at: Address, phone: String, tv: String, code: String) async throws -> [UInt8] {
        let p = Wire.Pake(phone: true, code: code)
        let r = try await call(at, "POST", "/pair/finish", ["phone": phone, "share": p.share], nil, 20)
        guard let k = p.finish(theirs: r["share"] as? String ?? "", phoneId: phone, tvId: tv) else { throw LinkError.refused(status: 502, why: "share") }
        guard Bits.same(k.theirs, r["confirm"] as? String ?? "") else { throw LinkError.refused(status: 403, why: "code") }
        _ = try await call(at, "POST", "/pair/done", ["phone": phone, "confirm": k.mine], nil, 20)
        return k.key
    }

    /// Sends the TV a link or words to open. Can take a while: the TV reads the link. `share`: from the Share sheet, which can't start this
    /// iPhone's screen: a link that needs it waits on the TV for the app.
    func send(_ at: Address, as who: Signer, text: String, subject: String?, share: Bool = false) async throws -> Did {
        var b: [String: Any] = ["text": text]
        if let subject, !subject.isEmpty { b["subject"] = subject }
        if share { b["share"] = true }
        let r = try await call(at, "POST", "/open", b, who, 45), ok = r["ok"] as? Bool ?? true
        return Did(ok: ok, name: r["name"] as? String ?? "", said: r["said"] as? String ?? "", show: ok ? "" : Self.link(r["show"]) ?? "", kept: r["kept"] as? Bool ?? false)
    }

    /// A web address, and nothing else.
    private static func link(_ s: Any?) -> String? {
        guard let s = s as? String, s.range(of: "^https?://[^\\s]+$", options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return s
    }

    /// Tells the TV that this iPhone is typing into the TV (said again every 20 s), or done: the app there then gives the TV its own
    /// keyboard back.
    func typing(_ at: Address, as who: Signer, _ on: Bool) async throws {
        _ = try await call(at, "POST", "/typing", ["on": on], who, 8)
    }

    /// Tells the TV that the remote is open on this iPhone (said again every 20 s), or closed: while it's open, the iPhone is
    /// the TV's keyboard in every app.
    func remote(_ at: Address, as who: Signer, _ on: Bool) async throws {
        _ = try await call(at, "POST", "/remote", ["on": on], who, 8)
    }

    /// What's on the TV (its app from 4.66 on; an older one refuses). `clock`: this iPhone's, in seconds.
    func whatsOn(_ at: Address, as who: Signer, clock: @Sendable () -> Double) async throws -> Now {
        let r = try await call(at, "GET", "/now", nil, who, 5)
        return Now(r, clock: clock())
    }

    /// What the TV has to pick from. The first time, the TV takes a moment to gather it.
    func shelf(_ at: Address, as who: Signer) async throws -> Shelf { Shelf(try await call(at, "GET", "/shelf", nil, who, 40)) }

    /// Tele's own text box with the focus (a TV's app from 4.73 on; `refused` with 404 before it): now, or once something changed in it since
    /// `after`, `wait` seconds at most.
    func field(_ at: Address, as who: Signer, after: Int, wait: Int) async throws -> TvField {
        TvField(try await call(at, "GET", "/field?after=\(after)&wait=\(wait)", nil, who, Double(wait) + 8))
    }

    /// The whole text for that box, its cursor in UTF-16 letters (`go`: then its keyboard's Search key): the box after it.
    func type(_ at: Address, as who: Signer, box: Int, _ text: String, _ from: Int, _ to: Int, go: Bool) async throws -> TvField {
        TvField(try await call(at, "POST", "/field", ["id": box, "text": text, "at": from, "to": to, "go": go], who, 8))
    }

    /// What the TV's own search finds in one part of it ("titles", "tube", "live"; `only`: that part is all that's searched, so more of
    /// it; `from`: what comes after those many, for a row that said there's more). Nothing of it shows on the TV; an older one refuses.
    func find(_ at: Address, as who: Signer, _ words: String, in part: String, only: Bool, from: Int = 0) async throws -> Finds {
        let q = words.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return Finds(try await call(at, "GET", "/find?in=\(part)\(only ? "&only=1" : "")\(from > 0 ? "&from=\(from)" : "")&q=\(q)", nil, who, 25))
    }

    /// A title's page by its id; `season`: a show's episodes of it (0: where he's up to).
    func title(_ at: Address, as who: Signer, _ id: String, season: Int) async throws -> TitleInfo {
        guard let t = TitleInfo(try await call(at, "GET", "/title?id=\(id)\(season > 0 ? "&season=\(season)" : "")", nil, who, 30)) else { throw LinkError.odd("not a title") }
        return t
    }

    /// A picture the TV named by its number, as a JPEG of this size (40 to 1400 a side).
    func art(_ at: Address, as who: Signer, _ number: String, _ w: Int, _ h: Int) async throws -> [UInt8] {
        try await answer(at, "GET", "/art?id=\(number)&w=\(w)&h=\(h)", nil, who, 20)
    }

    /// Something from the shelf, opened on the TV.
    func go(_ at: Address, as who: Signer, _ id: String) async throws -> Did {
        let r = try await call(at, "POST", "/go", ["id": id], who, 20)
        return Did(ok: r["ok"] as? Bool ?? false, name: r["name"] as? String ?? "", said: r["said"] as? String ?? "")
    }

    /// What's on, moved to a place in it (ms): whether the TV did.
    func seek(_ at: Address, as who: Signer, _ ms: Int64) async throws -> Bool {
        try await call(at, "POST", "/seek", ["at": ms], who, 6)["ok"] as? Bool ?? false
    }

    /// Asks the TV to show this iPhone's screen (`ScreenWire`); `nonce`: a number for this once (`Wire.nonce`). The TV wakes up and its page
    /// opens; it waits 15 s for the screen.
    func screen(_ at: Address, as who: Signer, nonce: String) async throws -> Screen {
        let r = try await call(at, "POST", "/screen", ["nonce": nonce, "v": ScreenWire.version, "kind": "iphone"], who, 8)
        guard let port = r["port"] as? Int, (1...65535).contains(port), let theirs = r["nonce"] as? String else { throw LinkError.odd("no line for the screen") }
        return Screen(port: port, nonce: theirs, w: max(640, r["w"] as? Int ?? 1920), h: max(360, r["h"] as? Int ?? 1080), fps: r["fps"] as? Int ?? 60, hevc: r["hevc"] as? Bool ?? false)
    }

    func forget(_ at: Address, as who: Signer) async throws {
        _ = try await call(at, "POST", "/forget", [:], who, 10)
    }

    /// A line for the TV's own log: what went wrong with its remote on this iPhone, or that it worked.
    func note(_ at: Address, as who: Signer, _ text: String) async throws {
        _ = try await call(at, "POST", "/note", ["text": text], who, 8)
    }

    private static func name(_ r: [String: Any]) -> String {
        let n = (r["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "TV" : n
    }

    // MARK: - One request

    /// One request, signed if there's a signer. If the TV's clock is off from this iPhone's by more than it allows, it says
    /// its time, and the request goes once more on the TV's clock.
    private func call(_ at: Address, _ method: String, _ path: String, _ body: [String: Any]?, _ who: Signer?, _ seconds: Double) async throws -> [String: Any] {
        Self.json(try await answer(at, method, path, body, who, seconds))
    }

    private static func json(_ b: [UInt8]) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(b)) as? [String: Any]) ?? [:] }

    /// The same, the answer as it came. Encrypted if there's a signer, unless the TV's app is too old for that: then signed, as before, but never
    /// to a TV that has taken an encrypted one.
    private func answer(_ at: Address, _ method: String, _ path: String, _ body: [String: Any]?, _ who: Signer?, _ seconds: Double) async throws -> [UInt8] {
        let b = body.map { (try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys])).map(Array.init) ?? [] } ?? []
        if let who {
            let said = Self.takes[who.key], must = who.sealed || said == 0
            if must || said == nil || now() - (said ?? 0) > 10 * 60_000 {
                let r = try await once(at, "POST", "/sealed", Array("\(method) \(path)\n".utf8) + b, who, seal: true, seconds)
                if r.inside {
                    if said != 0 { Self.takes[who.key] = 0 }
                    if !who.sealed, said != 0 { keep?(who.key) }
                }
                if r.inside || r.status != 404 { return try Self.fine(r.status, r.reply) }
                if must { throw LinkError.refused(status: 426, why: "old") }
                Self.takes[who.key] = now() // an app from before 4.82: asked again after a while
            }
        }
        let r = try await once(at, method, path, b, who, seal: false, seconds)
        return try Self.fine(r.status, r.reply)
    }

    private static func fine(_ status: Int, _ reply: [UInt8]) throws -> [UInt8] {
        if status < 400 { return reply }
        throw LinkError.refused(status: status, why: json(reply)["error"] as? String ?? "status \(status)")
    }

    /// In this run, by the pair's key: 0, its TV takes encrypted requests; else when it said that it doesn't know them.
    private final class Takes: @unchecked Sendable {
        private let lock = NSLock()
        private var at = [[UInt8]: Int64]()
        subscript(_ key: [UInt8]) -> Int64? {
            get {
                lock.lock()
                defer { lock.unlock() }
                return at[key]
            }
            set {
                lock.lock()
                defer { lock.unlock() }
                at[key] = newValue
            }
        }
    }
    private static let takes = Takes()

    /// One request as it goes over the Wi-Fi, again on the TV's clock if that's too far from this iPhone's: the TV's status and its answer. `seal`:
    /// both encrypted; `inside`: the answer was, so it's that TV's own.
    private func once(_ at: Address, _ method: String, _ path: String, _ body: [UInt8], _ who: Signer?, seal: Bool, _ seconds: Double) async throws -> (status: Int, reply: [UInt8], inside: Bool) {
        var time = now()
        for attempt in 0... {
            let nonce = Wire.nonce()
            var b = body
            if seal, let who { b = try Wire.sealAsk(key: who.key, time: time, nonce: nonce, body) }
            var (status, reply) = try await exchange(at, Self.request(at, method, path, b, who, time, nonce, type: seal ? "application/octet-stream" : "application/json; charset=utf-8"), seconds)
            var inside = false
            if seal, status < 400, let who { // the answer, whole, inside the answer
                guard let whole = Wire.openAnswer(key: who.key, time: time, nonce: nonce, reply), let r = try? Self.reply(whole, over: true) else { throw LinkError.refused(status: 502, why: "sealed") }
                (status, reply) = r
                inside = true
            }
            if status >= 400, attempt == 0 {
                let r = Self.json(reply)
                if r["error"] as? String == "time", let t = (r["time"] as? NSNumber)?.int64Value, t > 0 {
                    time = t
                    continue
                }
            }
            return (status, reply, inside)
        }
        throw LinkError.timedOut
    }

    static func request(_ at: Address, _ method: String, _ path: String, _ body: [UInt8], _ who: Signer?, _ time: Int64, _ nonce: String = Wire.nonce(), type: String = "application/json; charset=utf-8") -> [UInt8] {
        var h = "\(method) \(path) HTTP/1.1\r\nHost: \(at.host):\(at.port)\r\nAccept: application/json\r\nConnection: close\r\n"
        if let who {
            h += "\(Wire.headerPhone): \(who.phone)\r\n\(Wire.headerTime): \(time)\r\n\(Wire.headerNonce): \(nonce)\r\n"
            h += "\(Wire.headerSign): \(Wire.sign(key: who.key, method: method, path: path, time: time, nonce: nonce, body: body))\r\n"
        }
        if method == "POST" { h += "Content-Type: \(type)\r\nContent-Length: \(body.count)\r\n" }
        return Array((h + "\r\n").utf8) + body
    }

    private func exchange(_ at: Address, _ request: [UInt8], _ seconds: Double) async throws -> (Int, [UInt8]) {
        let line = try await dialer.open(at, seconds: min(seconds, 6))
        defer { line.close() }
        return try await within(seconds, stop: { line.close() }) {
            line.send(request)
            var got = [UInt8]()
            while true {
                let more = try await line.receive()
                got += more ?? []
                if let r = try Self.reply(got, over: more == nil) { return r }
                if more == nil { throw LinkError.odd("the TV closed the line") }
                if got.count > 1 << 20 { throw LinkError.odd("a reply too long") }
            }
        }
    }

    /// A whole reply out of what has come so far (its status and body), or nil until more comes. `over`: nothing more will.
    static func reply(_ b: [UInt8], over: Bool) throws -> (Int, [UInt8])? {
        guard let end = b.indices.dropLast(3).first(where: { b[$0] == 13 && b[$0 + 1] == 10 && b[$0 + 2] == 13 && b[$0 + 3] == 10 }) else { return nil }
        let head = String(decoding: b[..<end], as: UTF8.self).components(separatedBy: "\r\n")
        let first = head[0].split(separator: " ")
        guard first.count >= 2, first[0].hasPrefix("HTTP/"), let status = Int(first[1]) else { throw LinkError.odd("not a web reply") }
        let body = Array(b[(end + 4)...])
        for h in head.dropFirst() {
            let p = h.split(separator: ":", maxSplits: 1)
            if p.count == 2, p[0].lowercased() == "content-length", let n = Int(p[1].trimmingCharacters(in: .whitespaces)), n >= 0 {
                return body.count >= n ? (status, Array(body[..<n])) : nil
            }
        }
        return over ? (status, body) : nil
    }
}
