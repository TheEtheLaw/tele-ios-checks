import XCTest
#if canImport(HomeRemote)
@testable import HomeRemote
#else
@testable import Core
#endif

/// The link's sums and messages against values from the TVs' own Java code (Home's PhoneWire) and from androidtvremote2.
final class WireTests: XCTestCase {
    private func point(_ p: P256Math.Point?) -> String { p.map { Bits.b64($0.uncompressed) } ?? "none" }

    func testHashes() {
        XCTAssertEqual(Bits.hex(Bits.sha256(Array("abc".utf8))), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        // RFC 4231, case 2
        XCTAssertEqual(Bits.hex(Bits.hmac(Array("Jefe".utf8), Array("what do ya want for nothing?".utf8))),
                       "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
        XCTAssertEqual(Bits.unb64(Bits.b64([0xfb, 0xff, 0xfe, 0x01])), [0xfb, 0xff, 0xfe, 0x01])
        XCTAssertEqual(Bits.b64([0xfb, 0xff, 0xfe]), "-__-")
        XCTAssertNil(Bits.unhex("0g"))
    }

    func testCurve() {
        XCTAssertEqual(point(Wire.m), "BI76P9ermlm5qQA29pURGDb0KRrLiWPlilnJO9SkVqnlo_nB2XXStw5qmYWDjF_-9B7_Joc_WLUXzVJg4M2RUuw")
        XCTAssertEqual(point(Wire.n), "BMYpAIwupZcdwae3p62UEx1CM8BllTXUDXng_2TtcBvd_zDs5tCumn6WAqnIvIcgZdqm7-yYgxI6FS-L6oQJpNg")
        let k = P256Math.Number(bytes: Bits.unhex("7a1c3f5e9b2d4f60718293a4b5c6d7e8f90123456789abcdef0123456789abcd")!)!
        XCTAssertEqual(point(P256Math.multiply(k, .base)), "BGp_eQlKUr0xXamBNdjvtZZr8Qd3FiS0vRvWWspVUGo3R1SKYDUMD8AxZ71ToY7DSPvgibo1434rsydQqCv2rPY")
        XCTAssertEqual(point(P256Math.multiply(k, Wire.m)), "BN2y75WVwB86FMhsJB-HSGn29cTxtLLupobrkJ-SP81ZIh77eWzB1PvkAQlvKQYz06Aq4A6fr2GttNmHiL5nb-M")
        XCTAssertEqual(point(P256Math.add(.base, Wire.m)), "BNk0J_3XRDNQg-SuMMH2-VK-lO2Qkd1EdfAQJ1-r4lZseG_RBfTtvga0WtAWgXge1sSIkbuVheDn4jMVq4JSFxA")
        // The order less one gives the starting point upside down; the order itself, nothing.
        var last = P256Math.Number.order
        last.l0 -= 1
        XCTAssertEqual(P256Math.multiply(last, .base), P256Math.Point.base.negated)
        XCTAssertNil(P256Math.multiply(.order, .base))
        XCTAssertNil(P256Math.add(.base, P256Math.Point.base.negated))
        XCTAssertEqual(point(P256Math.add(.base, .base)), point(P256Math.multiply(P256Math.Number(l0: 2, l1: 0, l2: 0, l3: 0), .base)))
        // A point that isn't on the curve is turned away.
        var bad = P256Math.Point.base.uncompressed
        bad[64] ^= 1
        XCTAssertNil(P256Math.Point(uncompressed: bad))
        XCTAssertNil(P256Math.Point(uncompressed: [UInt8](repeating: 0, count: 65)))
    }

    func testCodeAndSignature() {
        XCTAssertEqual(Bits.hex(Wire.codeNumber("123456").bytes), "5690998dc1c66ef181e65f846e32e1694a2242f06a95e771fe1596afac449f58")
        XCTAssertEqual(Bits.hex(Wire.codeNumber("000000").bytes), "52ddf20a318644ff232e3aaec70522608de62feaac921f41c547de13f5d292eb")
        let key = (0..<32).map { UInt8($0 * 7 + 1) }
        XCTAssertEqual(Wire.sign(key: key, method: "POST", path: "/open", time: 1798676500123, nonce: "AAECAwQFBgcICQoLDA0ODw", body: Array("{\"text\":\"سلام Dune\"}".utf8)),
                       "iwjrpMeSExOAE9JDM1g9fRnNU8aCUgqtjEHs1ORCE0k")
        XCTAssertEqual(Wire.sign(key: key, method: "GET", path: "/hello", time: 1, nonce: "n", body: []), "W-jzSWuNyGSB7IxLxMD_HCdXvpqRilZQocNwBOhLToI")
    }

    /// (4.82) Encrypted requests: what this iPhone says is what the TV app's own code says, and that one's answer is read; nothing else is.
    func testSealed() throws {
        let key = (0..<32).map { UInt8($0) }, time: Int64 = 1_798_840_800_000, nonce = "AAECAwQFBgcICQoLDA0ODw"
        let ask = try Wire.sealAsk(key: key, time: time, nonce: nonce, Array("POST /open\n{\"text\":\"Bluey\"}".utf8))
        XCTAssertEqual(Bits.hex(ask), "59efc7a97e32c92f564c1e3531f26412327e971b6c8fd49e5457a640dddafb2f4b847312991b5381e54b69")
        let answer = Bits.unhex("e9dbd4bfbd620a4ff39a2a6652316bcf539dfb99afdc4c7b35aa4a051cd5f5a416658b79897aeccb02897d0bcfd245118f038db983c7cdaa1e713e00fd2ac0c309926577c022a85b8637624ae5dfd3fb33af")!
        XCTAssertEqual(Wire.openAnswer(key: key, time: time, nonce: nonce, answer).map { String(decoding: $0, as: UTF8.self) },
                       "HTTP/1.1 200 OK\r\nContent-Length: 11\r\n\r\n{\"ok\":true}")
        XCTAssertNil(Wire.openAnswer(key: key, time: time + 1, nonce: nonce, answer), "another request's")
        XCTAssertNil(Wire.openAnswer(key: key.reversed(), time: time, nonce: nonce, answer), "another TV's")
        var bent = answer
        bent[20] ^= 1
        XCTAssertNil(Wire.openAnswer(key: key, time: time, nonce: nonce, bent), "changed on the way")
        XCTAssertNil(Wire.openAnswer(key: key, time: time, nonce: nonce, Array(answer[..<20])))
        XCTAssertNil(Wire.openAnswer(key: key, time: time, nonce: nonce, []))
    }

    func testPairingBothWays() {
        let phone = Wire.newId(), tv = Wire.newId()
        let a = Wire.Pake(phone: true, code: "482913"), b = Wire.Pake(phone: false, code: "482913")
        let ka = a.finish(theirs: b.share, phoneId: phone, tvId: tv), kb = b.finish(theirs: a.share, phoneId: phone, tvId: tv)
        XCTAssertNotNil(ka)
        XCTAssertEqual(ka?.key, kb?.key)
        XCTAssertEqual(ka?.mine, kb?.theirs)
        XCTAssertEqual(ka?.theirs, kb?.mine)
        // Another code: other keys, and neither side takes the other's confirmation.
        let c = Wire.Pake(phone: false, code: "482914")
        let kc = c.finish(theirs: a.share, phoneId: phone, tvId: tv), kd = a.finish(theirs: c.share, phoneId: phone, tvId: tv)
        XCTAssertNotEqual(kc?.key, kd?.key)
        XCTAssertNotEqual(kc?.mine, kd?.theirs)
        XCTAssertNil(a.finish(theirs: "nonsense", phoneId: phone, tvId: tv))
    }

    func testMessages() throws {
        func same(_ m: Proto.Out, _ hex: String, line: UInt = #line) { XCTAssertEqual(Bits.hex(m.bytes), hex, line: line) }
        same(Atv.pairingRequest("Home Remote"), "080210c80152180a0961747672656d6f7465120b486f6d652052656d6f7465")
        same(Atv.options, "080210c801a201080a04080310061801")
        same(Atv.configuration, "080210c801f201080a04080310061001")
        same(Atv.secret((1...32).map { UInt8($0) }), "080210c801c202220a200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20")
        same(Atv.configureReply(Atv.wants), "0a1c08e704121718012201312a0961747672656d6f74653205312e302e30")
        same(Atv.setActiveReply(Atv.wants), "120308e704")
        same(Atv.pingReply(7), "4a020807")
        same(Atv.keyMessage(Key.ok, .start), "520408171001")
        same(Atv.keyMessage(Key.up, .short), "520408131003")
        same(Atv.textMessage(app: 5, field: 9, "abc"), "aa0113080510091a0d08011209080310031a03616263")
        func read(_ hex: String) throws -> Proto.In { try Proto.In(Bits.unhex(hex)!) }
        let ack = try read("080210c8015a080a06534849454c44")
        XCTAssertEqual(ack.num(2), 200)
        XCTAssertEqual(try ack.msg(11).str(1), "SHIELD")
        XCTAssertTrue(try read("080210c801fa0100").has(31))
        XCTAssertEqual(try read("0802109203").num(2), 402)
        let volume = try read("92030a1a025456306438234001").msg(50)
        XCTAssertEqual([volume.num(7), volume.num(6)], [35, 100])
        XCTAssertTrue(volume.bool(8))
        XCTAssertTrue(try read("c202020801").msg(40).bool(1))
        XCTAssertFalse(try read("c20200").msg(40).bool(1))
        XCTAssertEqual(try read("b2010c120a080a3206536561726368").msg(22).msg(2).str(6), "Search")
        XCTAssertThrowsError(try read("0a05ff"))
    }

    func testMessagesInPieces() throws {
        var r = Proto.Reader()
        let all = Atv.pingReply(7).framed + Atv.pairingRequest(String(repeating: "x", count: 300)).framed + Atv.options.framed
        var got = [Proto.In]()
        for b in all {
            r.add([b])
            while let m = try r.next() { got.append(m) }
        }
        XCTAssertEqual(got.count, 3)
        XCTAssertEqual(try got[0].msg(9).num(1), 7)
        XCTAssertEqual(try got[1].msg(10).str(2).count, 300)
        XCTAssertTrue(got[2].has(20))
    }

    func testStraight() {
        XCTAssertEqual(Straight.text("It\u{2019}s \u{201C}Dune\u{201D}\u{2026} a\u{2014}b c\u{2013}d"), "It's \"Dune\"... a--b c-d")
        XCTAssertEqual(Straight.text("سلام، «دنیا»"), "سلام، «دنیا»")
    }

    func testTyping() {
        func diff(_ a: String, _ b: String) -> [String] {
            let d = TypeDiff(from: a, to: b)
            return ["\(d.deletes)", d.insert]
        }
        XCTAssertEqual(diff("", "s"), ["0", "s"])
        XCTAssertEqual(diff("spec", "spectrum"), ["0", "trum"])
        XCTAssertEqual(diff("spectrum", "spec"), ["4", ""])
        XCTAssertEqual(diff("teh", "the"), ["2", "he"])
        XCTAssertEqual(diff("Dune", "Dune"), ["0", ""])
        XCTAssertEqual(diff("سلا", "سلام"), ["0", "م"])
        XCTAssertEqual(diff("hi 👨‍👩‍👧", "hi "), ["1", ""])
        XCTAssertEqual(diff("hi 😀", "hi 😁"), ["1", "😁"])
        XCTAssertEqual(diff("🇮🇷", ""), ["1", ""])
        XCTAssertEqual(diff("بِ", "ب"), ["2", "ب"])
        XCTAssertTrue(TypeDiff(from: "a", to: "a").isNothing)
        XCTAssertEqual([TypeDiff.without("abc", 2), TypeDiff.without("ab😀", 1), TypeDiff.without("a", 2), TypeDiff.without("", 0), TypeDiff.without("سَ", 1)], ["a", "ab", nil, "", "س"])
    }

    func testAddresses() {
        XCTAssertEqual(Address(typed: " 192.168.1.8 "), Address(host: "192.168.1.8", port: 8791))
        XCTAssertEqual(Address(typed: "http://192.168.1.8:8792/phone"), Address(host: "192.168.1.8", port: 8792))
        for bad in ["", "tv", "192.168.1", "192.168.1.256", "192.168.1.8:0", "192.168.1.8:x", "1.2.3.4.5", "::1"] { XCTAssertNil(Address(typed: bad), bad) }
    }

    func testReplies() throws {
        let r = Array("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\ncontent-length: 9\r\nConnection: close\r\n\r\n{\"a\":1}\r\n".utf8)
        for n in 0..<r.count { XCTAssertNil(try TvCall.reply(Array(r[..<n]), over: false).map { $0.0 }, "\(n)") }
        let whole = try TvCall.reply(r, over: false)
        XCTAssertEqual(whole?.0, 200)
        XCTAssertEqual(whole.map { String(decoding: $0.1, as: UTF8.self) }, "{\"a\":1}\r\n")
        let open = Array("HTTP/1.1 404 Not Found\r\n\r\nno".utf8)
        XCTAssertNil(try TvCall.reply(open, over: false).map { $0.0 })
        XCTAssertEqual(try TvCall.reply(open, over: true)?.0, 404)
        XCTAssertThrowsError(try TvCall.reply(Array("SSH-2.0 hello\r\n\r\n".utf8), over: true))
    }

    func testRequest() {
        let r = String(decoding: TvCall.request(Address(host: "10.0.0.2", port: 8791), "POST", "/open", Array("{}".utf8), .init(phone: "p", key: [1, 2, 3]), 5), as: UTF8.self)
        XCTAssertTrue(r.hasPrefix("POST /open HTTP/1.1\r\nHost: 10.0.0.2:8791\r\n"))
        XCTAssertTrue(r.contains("\r\nX-Phone: p\r\nX-Time: 5\r\nX-Nonce: "))
        XCTAssertTrue(r.hasSuffix("Content-Length: 2\r\n\r\n{}"))
        XCTAssertFalse(String(decoding: TvCall.request(Address(host: "h", port: 1), "GET", "/hello", [], nil, 5), as: UTF8.self).contains("X-"))
    }
}
