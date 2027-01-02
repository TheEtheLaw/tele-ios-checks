import XCTest
#if canImport(HomeRemote)
@testable import HomeRemote
#else
@testable import Core
#endif

/// The app's code talking to the stand-in TV (standin/): the TV app's own end of the phone link, and a pretend Android TV remote.
final class TalkTests: XCTestCase {
    private let call = TvCall(dialer: TestNet())
    private let at = Address(host: TestNet.host, port: TestNet.link)

    /// What the stand-in says about itself, or asks it to do something.
    static func control(_ path: String) async throws -> [String: Any] {
        let a = Address(host: TestNet.host, port: TestNet.control)
        let l = try await TestNet().open(a, seconds: 5)
        defer { l.close() }
        l.send(TvCall.request(a, "GET", path, [], nil, 0))
        var got = [UInt8]()
        while true {
            let more = try await l.receive()
            got += more ?? []
            if let r = try TvCall.reply(got, over: more == nil) { return try JSONSerialization.jsonObject(with: Data(r.1)) as? [String: Any] ?? [:] }
            if more == nil { throw LinkError.odd("the stand-in closed the line") }
        }
    }

    private func state() async throws -> [String: Any] { try await Self.control("/state") }

    /// Waits until the stand-in's state is as wanted.
    private func wait(_ what: String, _ seconds: Double = 5, _ ok: ([String: Any]) -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while true {
            let s = try await state()
            if ok(s) { return }
            if Date() > end { return XCTFail("\(what): \(s)") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func refused(_ what: String, _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("not refused (\(what))")
        } catch LinkError.refused(_, let why) {
            XCTAssertEqual(why, what)
        } catch {
            XCTFail("\(what): \(error)")
        }
    }

    /// Asks for a code; the TV takes one start every 4 s.
    private func start(_ phone: String) async throws -> TvCall.Hello {
        for _ in 0..<20 {
            do {
                let r = try await call.startPairing(at, phone: phone, phoneName: "A phone")
                XCTAssertEqual(r.digits, 6)
                return r.tv
            } catch LinkError.refused(_, let why) where why == "wait" || why == "busy" { try await Task.sleep(nanoseconds: 500_000_000) }
        }
        throw LinkError.timedOut
    }

    private func paired() async throws -> TvCall.Signer {
        let phone = Wire.newId(), tv = try await start(phone)
        let code = try await state()["code"] as? String ?? ""
        return .init(phone: phone, key: try await call.pair(at, phone: phone, tv: tv.id, code: code))
    }

    func testPairingAndSending() async throws {
        _ = try await Self.control("/do?what=clock&ms=0")
        let phone = Wire.newId(), hello = try await call.hello(at)
        XCTAssertEqual(hello.name, "Living Room")
        XCTAssertNil(hello.paired)
        let tv = try await start(phone)
        XCTAssertEqual(tv.id, hello.id)
        let code = try await state()["code"] as? String ?? ""
        XCTAssertEqual(code.count, 6)
        // Another iPhone can't cut in, and a wrong code doesn't pair.
        await refused("busy") { _ = try await self.call.startPairing(self.at, phone: Wire.newId(), phoneName: "x") }
        await refused("code") { _ = try await self.call.pair(self.at, phone: phone, tv: tv.id, code: code == "111111" ? "222222" : "111111") }
        let me = TvCall.Signer(phone: phone, key: try await call.pair(at, phone: phone, tv: tv.id, code: code))
        let again = try await call.hello(at, as: me)
        XCTAssertEqual(again.paired, true)
        let stranger = try await call.hello(at, as: .init(phone: Wire.newId(), key: me.key))
        XCTAssertEqual(stranger.paired, false)
        // Sending: a film, a video, words, nonsense, nothing.
        let film = try await call.send(at, as: me, text: "https://www.imdb.com/title/tt15239678/", subject: "Dune: Part Two (2024)")
        XCTAssertEqual(film, .init(ok: true, name: "Dune: Part Two", said: "Showing it on Living Room"))
        let words = try await call.send(at, as: me, text: "بلویی 🐶", subject: nil)
        XCTAssertEqual(words.name, "\u{201C}بلویی 🐶\u{201D}")
        let odd = try await call.send(at, as: me, text: "nonsense", subject: "")
        XCTAssertFalse(odd.ok)
        await refused("empty") { _ = try await self.call.send(self.at, as: me, text: " ", subject: nil) }
        let opened = try await state()["opened"] as? [String]
        XCTAssertEqual(opened?.suffix(3), ["https://www.imdb.com/title/tt15239678/ | Dune: Part Two (2024)", "بلویی 🐶", "nonsense"])
        // A post that only people signed in there see: why not, and the link that this iPhone can show by its own screen.
        let post = "https://www.instagram.com/p/abc/", walled = try await call.send(at, as: me, text: post, subject: nil)
        let why = "Instagram only shows that to people signed in there"
        XCTAssertEqual(walled, .init(ok: false, name: "", said: why, show: post))
        XCTAssertEqual(odd.show + film.show, "")
        // Shared, it waits on the TV for the app, which hears of it once.
        let sent = try await call.hello(at, as: me)
        XCTAssertNil(sent.later)
        let shared = try await call.send(at, as: me, text: post, subject: nil, share: true)
        XCTAssertEqual(shared, .init(ok: false, name: "", said: why, show: post, kept: true))
        let told = try await call.hello(at, as: me), once = try await call.hello(at, as: me)
        XCTAssertEqual(told.later, .init(ok: false, name: "", said: why, show: post))
        XCTAssertNil(once.later)
        // The TV's clock ten minutes off: the request goes again on the TV's time.
        _ = try await Self.control("/do?what=clock&ms=600000")
        let late = try await call.send(at, as: me, text: "Bluey", subject: nil)
        XCTAssertTrue(late.ok)
        _ = try await Self.control("/do?what=clock&ms=0")
        // The remote open, and typing.
        try await call.remote(at, as: me, true)
        try await call.typing(at, as: me, true)
        try await wait("remote open and typing") { $0["remote"] as? Bool == true && $0["typing"] as? Bool == true }
        try await call.typing(at, as: me, false)
        try await call.remote(at, as: me, false)
        try await call.note(at, as: me, "remote: a check")
        try await wait("closed, and the note") { s in
            s["remote"] as? Bool == false && s["typing"] as? Bool == false && (s["log"] as? [String] ?? []).contains { $0.hasSuffix("says: remote: a check") }
        }
        // Forgotten: it has to pair again.
        try await call.forget(at, as: me)
        await refused("unpaired") { _ = try await self.call.send(self.at, as: me, text: "Bluey", subject: nil) }
    }

    /// (4.82) Everything a paired iPhone asks goes encrypted; a TV with an older app gets it as before, but never one that has taken an encrypted one.
    func testEncrypted() async throws {
        _ = try await Self.control("/do?what=seals&on=1")
        let heard = Heard(), asked = Asked()
        let call = TvCall(dialer: Tap(net: TestNet(), asked: asked), keep: { heard.add($0) })
        let who = try await paired()
        let sent = try await call.send(at, as: who, text: "a very quiet search", subject: nil)
        XCTAssertTrue(sent.ok)
        _ = try await call.whatsOn(at, as: who) { 0 }
        XCTAssertEqual(heard.keys, [who.key], "said once, to be kept")
        let out = asked.text
        XCTAssertTrue(out.contains("POST /sealed"))
        XCTAssertFalse(out.contains("quiet search") || out.contains("/open") || out.contains("/now"), "nothing of it can be read on the way")
        // It has taken one: an older app there now (or something that says it is) gets nothing at all.
        _ = try await Self.control("/do?what=seals&on=0")
        await refused("old") { _ = try await call.send(self.at, as: who, text: "a second search", subject: nil) }
        XCTAssertFalse(asked.text.contains("second search"))
        let other = try await paired(), known = TvCall.Signer(phone: other.phone, key: other.key, sealed: true) // (kept from another run)
        await refused("old") { _ = try await call.hello(self.at, as: known) }
        // One that never has: signed, as before.
        let new = try await paired(), plain = try await call.send(at, as: new, text: "Bluey", subject: nil)
        XCTAssertTrue(plain.ok)
        XCTAssertTrue(asked.text.contains("Bluey"))
        XCTAssertEqual(heard.keys, [who.key])
        _ = try await Self.control("/do?what=seals&on=1")
    }

    /// What's on, what there is to pick from, and moving it (the TV app from 4.66 on).
    func testWhatsOn() async throws {
        let me = try await paired(), clock: @Sendable () -> Double = { Date().timeIntervalSince1970 }
        _ = try await Self.control("/do?what=old&on=0")
        _ = try await Self.control("/do?what=play&film=0&at=2530000")
        let n = try await call.whatsOn(at, as: me, clock: clock)
        XCTAssertTrue(n.on && n.hasPlace && n.seek && !n.paused)
        XCTAssertEqual(n.title, "The Quiet Orchard")
        XCTAssertEqual(n.words(at: n.at(clock())), "1 h 22 min left")
        let picture = try await call.art(at, as: me, try XCTUnwrap(n.art), 390, 336)
        XCTAssertEqual(picture.prefix(3), [0xFF, 0xD8, 0xFF]) // a JPEG
        await refused("no picture") { _ = try await self.call.art(self.at, as: me, "0123456789abcdef", 390, 336) }
        let moved = try await call.seek(at, as: me, 3_600_000)
        XCTAssertTrue(moved)
        let later = try await call.whatsOn(at, as: me, clock: clock)
        XCTAssertTrue(later.at >= 3_600_000 && later.at < 3_610_000)
        let shelf = try await call.shelf(at, as: me)
        XCTAssertEqual(shelf.rows.map(\.name), ["Continue watching", "For you"])
        XCTAssertEqual(shelf.rows.map(\.items.count), [2, 6])
        XCTAssertEqual(shelf.rows[0].items[0].done, 34)
        XCTAssertEqual(shelf.rows[1].items[0].why, "Highly rated")
        let did = try await call.go(at, as: me, shelf.rows[1].items[0].id)
        XCTAssertEqual(did, .init(ok: true, name: "Nine Lanterns", said: "Playing on Living Room"))
        await refused("gone") { _ = try await self.call.go(self.at, as: me, "t:tt0000099:movie") }
        // A TV from before that doesn't say, and the app takes it as not known.
        _ = try await Self.control("/do?what=old&on=1")
        let old = try? await call.whatsOn(at, as: me, clock: clock)
        XCTAssertNil(old)
        _ = try await Self.control("/do?what=old&on=0")
        try await call.forget(at, as: me)
    }

    /// The TV's own search and its titles' pages, for this phone (the TV app from 4.69 on).
    func testLookingThingsUp() async throws {
        let me = try await paired()
        _ = try await Self.control("/do?what=old&on=0")
        let all = try await call.find(at, as: me, "la", in: "titles", only: false)
        XCTAssertEqual(all.rows.map(\.name), ["Movies"])
        XCTAssertEqual(all.rows[0].items.map(\.title), ["Nine Lanterns", "The Last Ferry North"])
        let show = try await call.find(at, as: me, "Low Tide", in: "titles", only: false)
        XCTAssertEqual(show.rows.map(\.name), ["Shows"])
        let id = try XCTUnwrap(show.rows.first?.items.first?.id)
        // Words of any kind get there as they were typed.
        let odd = "بلویی & 50% 🐶 a+b=c/d?", tube = try await call.find(at, as: me, odd, in: "tube", only: true)
        XCTAssertEqual(tube.rows.first?.items.first?.title, "How \(odd) is made, part 1")
        XCTAssertEqual(tube.rows.first?.items.count, 6)
        // A row that goes on: from where this iPhone is, to the last of it.
        let first = try await call.find(at, as: me, "endless lakes", in: "tube", only: true)
        XCTAssertEqual(first.rows.first?.items.count, 20)
        XCTAssertEqual(first.rows.first?.next, 20)
        let last = try await call.find(at, as: me, "endless lakes", in: "tube", only: true, from: 80)
        XCTAssertEqual(last.rows.first?.items.first?.title, "Lake crossing number 81")
        XCTAssertEqual(last.rows.first?.items.count, 15)
        XCTAssertEqual(last.rows.first?.next, 0)
        let live = try await call.find(at, as: me, "news", in: "live", only: false)
        XCTAssertEqual(live.rows.map(\.name), ["On now", "Channels"])
        XCTAssertTrue(live.rows[0].items[0].live)
        let none = try await call.find(at, as: me, "nothing", in: "live", only: false)
        XCTAssertTrue(none.rows.isEmpty)
        // A show's page, another season of it, an episode played; a title it doesn't know.
        let t = try await call.title(at, as: me, id, season: 0)
        XCTAssertTrue(t.isShow && t.seasons == [1, 2] && t.season == 1 && t.episodes.count == 6 && !t.like.isEmpty)
        XCTAssertEqual(t.up.map { [$0.season, $0.episode] }, [1, 4])
        let two = try await call.title(at, as: me, id, season: 2)
        XCTAssertEqual(two.season, 2)
        XCTAssertTrue(two.like.isEmpty)
        let did = try await call.go(at, as: me, TitleInfo.play(id, season: 2, episode: 3))
        XCTAssertTrue(did.ok)
        await refused("gone") { _ = try await self.call.title(self.at, as: me, "t:tt0000099:movie", season: 0) }
        // A TV from before can't, and says so by a 404.
        _ = try await Self.control("/do?what=old&on=1")
        do {
            _ = try await call.find(at, as: me, "la", in: "titles", only: false)
            XCTFail("an older TV looked it up")
        } catch LinkError.refused(let status, _) { XCTAssertEqual(status, 404) }
        _ = try await Self.control("/do?what=old&on=0")
        try await call.forget(at, as: me)
    }

    func testTooManyTries() async throws {
        let phone = Wire.newId(), tv = try await start(phone)
        let code = try await state()["code"] as? String ?? "", wrong = code == "111111" ? "222222" : "111111"
        for _ in 0..<3 { await refused("code") { _ = try await self.call.pair(self.at, phone: phone, tv: tv.id, code: wrong) } }
        await refused("tries") { _ = try await self.call.pair(self.at, phone: phone, tv: tv.id, code: code) }
        await refused("no pairing") { _ = try await self.call.pair(self.at, phone: phone, tv: tv.id, code: code) }
    }

    func testNobodyThere() async throws {
        do {
            _ = try await call.hello(Address(host: TestNet.host, port: 18790), seconds: 3)
            XCTFail("answered")
        } catch { XCTAssertEqual(error as? LinkError, .nobodyHome) }
    }

    /// What a session said, kept in order.
    private final class News: @unchecked Sendable {
        private let lock = NSLock()
        private var all = [AtvSession.News]()
        func add(_ n: AtvSession.News) { lock.withLock { all.append(n) } }
        var said: [AtvSession.News] { lock.withLock { all } }

        func wait(_ seconds: Double = 5, _ ok: (AtvSession.News) -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if said.contains(where: ok) { return true }
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
            return false
        }
    }

    func testRemote() async throws {
        let me = try TestNet.Me()
        // Before pairing, the TV just ends the session.
        do {
            _ = try await AtvSession.start(try await me.line(TestNet.remote), pin: nil) { _ in }
            XCTFail("a session before pairing")
        } catch LinkError.tls { // (turned away in TLS's own greeting already, on a slow Mac: the app takes it the same way)
        } catch { XCTAssertEqual(error as? AtvError, .needsPairing, "\(error)") }
        let p = try await AtvPairing(try await me.line(TestNet.pair), mine: me.key, name: "Tele on iPhone")
        let s = try await state(), code = s["remoteCode"] as? String ?? ""
        XCTAssertEqual(code.count, 6)
        XCTAssertEqual(s["client"] as? String, "Tele on iPhone")
        let first = UInt8(code.prefix(2), radix: 16)!
        let typo = try await p.finish(Bits.hex([first &+ 1]) + code.suffix(4))
        XCTAssertFalse(typo)
        let short = try await p.finish("12")
        XCTAssertFalse(short)
        let right = try await p.finish(code.lowercased())
        XCTAssertTrue(right)
        p.close()

        let news = News()
        let session = try await AtvSession.start(try await me.line(TestNet.remote), pin: nil) { news.add($0) }
        XCTAssertEqual([session.model, session.maker, session.version], ["Living Room", "Qwerno", "6.3"])
        XCTAssertEqual(news.said.first, .ready(on: true))
        let loud = await news.wait { $0 == .volume(level: 35, max: 100, muted: false) }
        XCTAssertTrue(loud)
        let front = await news.wait { $0 == .front("com.ethan.home") }
        XCTAssertTrue(front)
        _ = try await Self.control("/do?what=clear")
        session.key(Key.up)
        session.key(Key.ok, .start)
        session.key(Key.ok, .end)
        session.key(Key.volumeUp)
        session.key(Key.mute)
        let louder = await news.wait { $0 == .volume(level: 40, max: 100, muted: true) }
        XCTAssertTrue(louder)
        try await wait("the keys") { $0["keys"] as? [String] == ["19", "23 down", "23 up", "24", "164"] }
        session.key(Key.mute)
        session.key(Key.volumeDown)
        try await wait("the last keys") { ($0["keys"] as? [String] ?? []).suffix(2) == ["164", "25"] } // before the stand-in is cleared
        // The TV wants typing; what's typed goes as it changes.
        _ = try await Self.control("/do?what=typing&value=Blu&label=Search")
        let asked = await news.wait { $0 == .typing(value: "Blu", label: "Search") }
        XCTAssertTrue(asked)
        _ = try await Self.control("/do?what=clear")
        _ = try await Self.control("/do?what=typing&value=&label=Name")
        let empty = await news.wait { $0 == .field(value: "", label: "Name", fresh: true) }
        XCTAssertTrue(empty)
        for t in ["B", "Bl", "Blue", "Bluey", "Blu", "Blu 😀", "Blu سلام"] { session.type(t) }
        try await wait("the typing") { $0["field"] as? String == "Blu سلام" && ($0["keys"] as? [String] ?? []).allSatisfy { $0 == "67" } }
        let asks = news.said.filter { if case .typing = $0 { return true } else { return false } }.count
        XCTAssertEqual(asks, 2, "told back of what was typed here isn't a field asking for typing")
        // What a field holds already is known at once, and letters in the place of others come out right: they wait for the Deletes.
        _ = try await Self.control("/do?what=typing&value=half%20a%20wo&label=Search")
        let held = await news.wait { $0 == .field(value: "half a wo", label: "Search", fresh: true) }
        XCTAssertTrue(held)
        session.type("half a word")
        session.type("half a worry")
        try await wait("letters in the place of others") { $0["field"] as? String == "half a worry" }
        var want = "half a worry"
        var r = SystemRandomNumberGenerator()
        for _ in 0..<40 {
            want.removeLast(Int.random(in: 0...min(4, want.count), using: &r))
            for _ in 0..<Int.random(in: 0...3, using: &r) { want.append("abcdefghijklmnopqrstuvwxyz ".randomElement(using: &r)!) }
            session.type(want)
        }
        try await wait("forty changes one after the other: \(want)") { $0["field"] as? String == want }
        // Typed on the TV meanwhile, its cursor left in the middle.
        _ = try await Self.control("/do?what=typing&value=hello%20there&label=Search")
        _ = try await Self.control("/do?what=cursor&at=5")
        _ = try await Self.control("/do?what=letters&value=,")
        let there = await news.wait { $0 == .field(value: "hello, there", label: "Search", fresh: false) }
        XCTAssertTrue(there)
        try await Task.sleep(nanoseconds: 1_100_000_000)
        session.type("hello, there you")
        try await wait("on at the end") { $0["field"] as? String == "hello, there you" }
        // The TV's screen off, and on.
        _ = try await Self.control("/do?what=screen&to=off")
        let off = await news.wait { $0 == .ready(on: false) }
        XCTAssertTrue(off)
        _ = try await Self.control("/do?what=screen&to=on")
        // Another TV at its address is turned away; the same one isn't.
        do {
            _ = try await AtvSession.start(try await me.line(TestNet.remote), pin: String(repeating: "0", count: 64)) { _ in }
            XCTFail("another TV's session")
        } catch { XCTAssertEqual(error as? AtvError, .notSameTv) }
        // Closed here: nothing's said. Cut by the TV: said.
        session.close()
        XCTAssertFalse(session.isOpen)
        let two = News()
        let second = try await AtvSession.start(try await me.line(TestNet.remote), pin: session.pin) { two.add($0) }
        XCTAssertFalse(news.said.contains(.ended))
        _ = try await Self.control("/do?what=cut")
        let ended = await two.wait { $0 == .ended }
        XCTAssertTrue(ended)
        XCTAssertFalse(second.isOpen)
        // A TV gone quiet.
        _ = try await Self.control("/do?what=silent")
        let three = News()
        let third = try await AtvSession.start(try await me.line(TestNet.remote), pin: session.pin, quiet: 1.5) { three.add($0) }
        let gone = await three.wait { $0 == .ended }
        XCTAssertTrue(gone)
        XCTAssertFalse(third.isOpen)
        _ = try await Self.control("/do?what=silent&to=off")
    }

    /// Tele's own text box on the TV and the typing box here, kept the same (`TypeLink`).
    @MainActor
    func testTypeLink() async throws {
        let me = try await paired(), call = call, at = at
        _ = try await Self.control("/do?what=clear")
        _ = try await Self.control("/do?what=nobox&on=0")
        final class Box {
            var text = "", hint = "", shows = 0, own: Bool?
        }
        func link(_ b: Box, _ shown: String = "") -> TypeLink {
            b.text = shown
            return TypeLink(.init(look: { try await call.field(at, as: me, after: $0, wait: $1) }, put: { try await call.type(at, as: me, box: $0, $1, $2, $3, go: $4) }),
                            shown: shown, show: { b.text = $0; b.hint = $1; b.shows += 1 }, own: { b.own = $0 })
        }
        func until(_ what: String, _ ok: () -> Bool) async throws {
            for _ in 0..<100 {
                if ok() { return }
                try await Task.sleep(nanoseconds: 30_000_000)
            }
            XCTFail(what)
        }
        // Half a word on the TV: here at once, and on from there, once.
        _ = try await Self.control("/do?what=box&value=half%20a%20wo&hint=Search%20Tube")
        let b = Box(), l = link(b)
        l.start()
        try await until("what's on the TV already") { b.text == "half a wo" && b.hint == "Search Tube" && b.own == true }
        for c in "rd 😀 سلام" {
            b.text.append(c)
            l.typed(b.text)
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        try await wait("typed on") { $0["box"] as? String == "half a word 😀 سلام" }
        XCTAssertEqual(b.shows, 1, "this box was left alone")
        // Typed on the TV: here too. Changed at the front, its cursor there.
        _ = try await Self.control("/do?what=letters&value=!")
        try await until("a letter on the TV") { b.text == "half a word 😀 سلام!" }
        b.text = "full word 😀 سلام!"
        l.typed(b.text)
        try await wait("changed at the front") { $0["box"] as? String == "full word 😀 سلام!" && $0["boxAt"] as? Int == 4 }
        // Enter: the TV's own Search.
        XCTAssertTrue(l.go())
        try await wait("searched") { $0["boxWent"] as? [String] == ["full word 😀 سلام!"] }
        // None any more: what's typed goes the other way.
        _ = try await Self.control("/do?what=box")
        try await until("none") { b.own == false }
        XCTAssertFalse(l.go())
        // Another one.
        _ = try await Self.control("/do?what=box&value=new")
        try await until("another box") { b.own == true && b.text == "new" }
        l.close()
        // Typed before the TV answered; then a hundred letters and Deletes, fast.
        _ = try await Self.control("/do?what=box&value=the%20")
        let c = Box(), m = link(c)
        m.start()
        c.text = "moon"
        m.typed("moon")
        try await until("typed before it answered") { c.text == "the moon" }
        try await wait("there too") { $0["box"] as? String == "the moon" }
        let shows = c.shows
        for _ in 0..<100 {
            if Int.random(in: 0..<5) == 0, !c.text.isEmpty { c.text.removeLast() } else { c.text.append("abcdefghijklmnopqrstuvwxyz".randomElement()!) }
            m.typed(c.text)
            if Int.random(in: 0..<3) == 0 { try await Task.sleep(nanoseconds: UInt64.random(in: 0...8) * 1_000_000) }
        }
        m.close() // what was typed last still goes
        try await wait("all of it") { $0["box"] as? String == c.text }
        XCTAssertEqual(c.shows, shows)
        // A Tele from before this.
        _ = try await Self.control("/do?what=nobox&on=1")
        let d = Box(), o = link(d)
        o.start()
        try await until("a Tele from before") { d.own == false }
        o.close()
        _ = try await Self.control("/do?what=nobox&on=0")
        _ = try await Self.control("/do?what=clear")
        XCTAssertEqual(TypeLink.cursor(from: "ab😀", to: "ab😃"), 4)
        XCTAssertEqual(TypeLink.cursor(from: "abcd", to: "abXcd"), 3)
        XCTAssertEqual(TypeLink.cursor(from: "abcd", to: "ad"), 1)
    }

    /// A TV keeps one phone for each name: two that say the same take turns being forgotten; one with a name of its own stays.
    func testTwoPhones() async throws {
        func pair(_ me: TestNet.Me) async throws {
            let p = try await AtvPairing(try await me.line(TestNet.pair), mine: me.key, name: "A phone")
            let right = try await p.finish(try await state()["remoteCode"] as? String ?? "")
            XCTAssertTrue(right)
            p.close()
        }
        func known(_ me: TestNet.Me) async throws -> Bool {
            do {
                try await AtvSession.start(try await me.line(TestNet.remote), pin: nil) { _ in }.close()
                return true
            } catch AtvError.needsPairing { return false }
        }
        _ = try await Self.control("/do?what=newremote")
        let one = try TestNet.Me("atvremote"), two = try TestNet.Me("atvremote"), own = try TestNet.Me("atvremote/0011223344556677"), other = try TestNet.Me("atvremote/8899aabbccddeeff")
        try await pair(one)
        try await pair(two)
        var now = [try await known(one), try await known(two)]
        XCTAssertEqual(now, [false, true], "as it was: the second one's pairing forgot the first")
        try await pair(own)
        try await pair(other)
        try await pair(one)
        now = [try await known(one), try await known(two), try await known(own), try await known(other)]
        XCTAssertEqual(now, [true, false, true, true])
    }

    func testCertificate() throws {
        let me = try TestNet.Me()
        let read = Der.rsaKey(certificate: me.certificate)
        XCTAssertEqual(read?.key, me.key)
        XCTAssertEqual(me.key.modulus.count, 256)
        XCTAssertEqual(me.key.exponent, [1, 0, 1])
        XCTAssertEqual(AtvSession.pin(me.certificate)?.count, 64)
        XCTAssertNil(Der.rsaKey(certificate: Array(me.certificate.dropLast(5))).map { _ in 1 })
        XCTAssertNil(Der.rsaKey(certificate: [1, 2, 3]).map { _ in 1 })
    }
}

/// The keys that a `TvCall` said to keep.
private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var all = [[UInt8]]()
    func add(_ k: [UInt8]) {
        lock.lock()
        all.append(k)
        lock.unlock()
    }
    var keys: [[UInt8]] {
        lock.lock()
        defer { lock.unlock() }
        return all
    }
}

/// What went out, as anyone on the Wi-Fi would read it.
private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var all = [UInt8]()
    func add(_ b: [UInt8]) {
        lock.lock()
        all += b
        lock.unlock()
    }
    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: all, as: UTF8.self)
    }
}

private struct Tap: Dialer {
    let net: TestNet
    let asked: Asked
    func open(_ to: Address, seconds: Double) async throws -> Line { TapLine(try await net.open(to, seconds: seconds), asked) }
}

private final class TapLine: Line, @unchecked Sendable {
    private let line: Line, asked: Asked
    init(_ line: Line, _ asked: Asked) {
        self.line = line
        self.asked = asked
    }
    func send(_ b: [UInt8]) {
        asked.add(b)
        line.send(b)
    }
    func receive() async throws -> [UInt8]? { try await line.receive() }
    func close() { line.close() }
}
