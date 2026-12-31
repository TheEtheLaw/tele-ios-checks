import XCTest
#if canImport(HomeRemote)
@testable import HomeRemote
#else
@testable import Core
#endif

/// What's kept about the TVs, and the words for what goes wrong.
final class KeptTests: XCTestCase {
    private func tv(_ id: String, _ used: Double) -> Tv {
        Tv(id: id, name: "TV \(id)", address: Address(host: "192.168.1.8", port: 8791), key: [1, 2], used: Date(timeIntervalSince1970: used))
    }

    func testKept() throws {
        var k = Kept()
        XCTAssertTrue(Wire.isId(k.phone))
        k.put(tv("a", 1))
        k.put(tv("b", 3))
        k.put(tv("c", 2))
        XCTAssertEqual(k.inOrder.map(\.id), ["b", "c", "a"])
        var a = tv("a", 9)
        a.pin = "f"
        k.put(a)
        XCTAssertEqual(k.tvs.count, 3)
        XCTAssertEqual(k.inOrder.first, a)
        k.change("a") { $0.address.host = "192.168.1.9" }
        k.change("nobody") { $0.name = "x" }
        k.forget("b")
        let back = try JSONDecoder().decode(Kept.self, from: JSONEncoder().encode(k))
        XCTAssertEqual(back, k)
        XCTAssertEqual(back.inOrder.map(\.id), ["a", "c"])
        XCTAssertEqual(back.inOrder.first?.address.host, "192.168.1.9")
    }

    func testDemo() {
        XCTAssertTrue(Tv.demo().isDemo)
        XCTAssertTrue(Wire.isId(Tv.demoId))
        XCTAssertFalse(tv("a", 1).isDemo)
    }

    func testWords() {
        XCTAssertEqual(Words.why(LinkError.refused(status: 401, why: "unpaired"), "SHIELD"), "SHIELD doesn’t know this iPhone anymore. Pair it again.")
        XCTAssertTrue(Words.why(LinkError.unreachable, "SHIELD").hasPrefix("Couldn’t reach SHIELD."))
        XCTAssertEqual(Words.remote(LinkError.timedOut, "SHIELD"), "Is SHIELD on, and is this iPhone on its Wi-Fi?")
        XCTAssertEqual(Words.remote(AtvError.quiet, "SHIELD"), "SHIELD’s remote isn’t answering. Trying again.")
    }
}
