import XCTest
#if canImport(HomeRemote)
@testable import HomeRemote
#else
@testable import Core
#endif

/// "Show my screen": its line to the TV, byte for byte as the TV app writes it (ScreenWireTest has the same words there), and what it does
/// when the Wi-Fi can't keep up.
final class ScreenTests: XCTestCase {
    private let pair = (0..<32).map { UInt8(truncatingIfNeeded: $0 * 7 + 1) }

    func testWire() throws {
        let up = ScreenWire.key(pair, phone: "phone-nonce-0001", tv: "tv-nonce-0002", mine: true), down = ScreenWire.key(pair, phone: "phone-nonce-0001", tv: "tv-nonce-0002", mine: false)
        XCTAssertEqual(Bits.hex(up), "40c8eab7767aa749f3530914b47e2421")
        XCTAssertNotEqual(up, down)
        var o = ScreenWire.Out(up)
        var b = try o.part(ScreenWire.Mine.picture, at: 1_234_567_890_123, [1], Data([0, 0, 0, 1, 0x65, 9, 8, 7]))
        b += try o.part(ScreenWire.Mine.bye, at: 5)
        XCTAssertEqual(Bits.hex([UInt8](b)), "00000012679be44d564e6df8d7490306e72d16dffe1586b05b543b56e589766f503a1205639a00000009122a21d366cf93e2e1c4706baf6cad4a5e15d349fbf3031191")
        // In pieces, as a line gives them.
        var i = ScreenWire.In(up), got = [ScreenWire.In.Part]()
        for x in b {
            i.take([x])
            while let p = try i.next() { got.append(p) }
        }
        XCTAssertEqual(got, [.init(what: 2, at: 1_234_567_890_123, body: [1, 0, 0, 0, 1, 0x65, 9, 8, 7]), .init(what: 6, at: 5, body: [])])
    }

    func testNotTheOtherSides() throws {
        let k = ScreenWire.key(pair, phone: "a", tv: "b", mine: true)
        var o = ScreenWire.Out(k)
        let one = [UInt8](try o.part(2, at: 1, [], Data(repeating: 7, count: 40))), two = [UInt8](try o.part(2, at: 2, [], Data(repeating: 8, count: 33)))
        func read(_ b: [UInt8], _ key: [UInt8]) -> Int {
            var i = ScreenWire.In(key), n = 0
            i.take(b)
            do { while try i.next() != nil { n += 1 } } catch { return -1 - n }
            return n
        }
        XCTAssertEqual(read(one + two, k), 2)
        XCTAssertEqual(read(one + two, ScreenWire.key(pair, phone: "a", tv: "b", mine: false)), -1)
        for at in 0..<two.count {
            var x = one + two
            x[one.count + at] ^= 4
            XCTAssertTrue([-2, 1].contains(read(x, k)), "a bit changed at \(at)") // (1: a length that asks for more)
        }
        XCTAssertEqual(read(two, k), -1, "the first one missing")
        XCTAssertEqual(read(one + one, k), -2, "sent twice")
        XCTAssertEqual(read(Array("GET / HTTP/1.1\r\n\r\n".utf8), k), -1)
    }

    func testSizes() throws {
        let k = ScreenWire.key(pair, phone: "a", tv: "b", mine: true)
        var o = ScreenWire.Out(k), i = ScreenWire.In(k)
        for n in [0, 1, 15, 16, 17, 31, 32, 33, 1000, 5000] {
            let b = (0..<n).map { UInt8(truncatingIfNeeded: $0 * 31 + n) }
            i.take([UInt8](try o.part(4, at: Int64(n), [9], Data(b))))
            XCTAssertEqual(try i.next(), .init(what: 4, at: Int64(n), body: [9] + b))
        }
        XCTAssertNil(try i.next())
        XCTAssertThrowsError(try o.part(2, at: 0, [], Data(count: ScreenWire.most)))
    }

    func testOrder() {
        var q = ScreenQueue(most: 8_000_000)
        q.start(2, 886, 1920, Data([1]), now: 0)
        XCTAssertEqual(q.picture(Data([2]), whole: true, at: 5, now: 0), .init())
        q.sound(rate: 44100, per: 480, now: 0)
        q.packet(Data([3, 3, 3, 3]), at: 6, now: 0)
        let all = [q.next(), q.next(), q.next(), q.next()].compactMap { $0 }
        XCTAssertEqual(all.map(\.what), [3, 4, 1, 2], "sound first")
        XCTAssertEqual(all[0].head, [1, 0, 0, 0xac, 0x44, 1, 0xe0])
        XCTAssertEqual(all[2].head, [2, 3, 0x76, 7, 0x80])
        XCTAssertEqual(all[3].head, [1])
        XCTAssertNil(q.next())
        for n in 0..<200 { q.packet(Data(), at: Int64(n), now: 0) }
        var left = 0
        while let x = q.next() { left += 1; XCTAssertEqual(x.at, Int64(200 - 62 + left)) }
        XCTAssertEqual(left, 61, "sound that waits too long goes")
    }

    /// A Wi-Fi that carries a third of what's sent, then all of it again; the encoder does as it's asked.
    func testSlow() {
        var q = ScreenQueue(most: 12_000_000), now = 0.0, free = 0.0, meant = 12_000_000, whole = true, number = 0, last = -1, needs = true, worst = 0.0
        var wholeOnes = 0, lowest = 12_000_000, atTheEnd = 0.0
        for i in 0..<660 {
            now = Double(i) / 60
            let speed = i < 300 ? 4_000_000.0 : 60_000_000.0
            var b = Data(count: meant / 8 / 60 * (whole ? 4 : 1))
            b.replaceSubrange(0..<4, with: ScreenWire.bytes(UInt32(number)))
            let ask = q.picture(b, whole: whole, at: Int64(now * 1_000_000), now: now)
            number += 1
            whole = ask.whole
            if ask.whole { wholeOnes += 1 }
            if let to = ask.bits { meant = to }
            if i < 300 { lowest = min(lowest, meant) }
            while free < now + 1.0 / 60, let x = q.next() {
                free = max(free, now) + Double(x.body.count) * 8 / speed
                let n = x.body.prefix(4).reduce(0) { $0 << 8 | Int($1) }
                XCTAssertTrue(x.head == [1] || !needs && n == last + 1, "picture \(n) after \(last) is made of nothing")
                needs = false
                last = n
                worst = max(worst, free - Double(x.at) / 1_000_000)
                if i > 600 { atTheEnd = max(atTheEnd, free - Double(x.at) / 1_000_000) }
            }
        }
        XCTAssertLessThan(lowest, 5_000_000)
        XCTAssertLessThan(worst, 1)
        XCTAssertLessThan(atTheEnd, 0.06)
        XCTAssertGreaterThan(meant, lowest)
        XCTAssertGreaterThan(q.left, 0)
        XCTAssertLessThan(wholeOnes, 8)
        XCTAssertEqual(q.slower(3_000_000), 3_000_000)
        XCTAssertEqual(q.slower(1), ScreenQueue.least)
    }
}
