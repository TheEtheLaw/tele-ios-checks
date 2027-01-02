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

    /// Each TV its own picture: the device it is, by what it says or by its name, or a place on the street; his pick stays when it's
    /// paired again.
    func testPlaces() throws {
        func t(_ id: String, _ name: String, _ kind: String? = nil, only: Bool = false, place: Int? = nil) -> Tv {
            var x = tv(id, 1)
            x.name = name
            x.kind = kind
            x.sendOnly = only
            x.place = place
            return x
        }
        let his = [t("a", "SHIELD", "box"), t("b", "XGIMI Horizon Pro"), t("c", "Nebula Capsule Air"), t("d", "Upstairs Chromecast"), t("e", "Living Room TV", only: true)]
        XCTAssertEqual(Places.of(his), ["a": Places.box, "b": Places.box + 1, "c": Places.box + 2, "d": Places.box + 3, "e": Places.box + 4])
        XCTAssertEqual(Places.of([t("a", "Living Room", "tv")]), ["a": Places.box + 4], "what it says goes before its name")
        XCTAssertNil(Places.guess(kind: "", name: "Connecticut", sendOnly: false)) // "onn" is a word of its own
        XCTAssertEqual(Places.guess(kind: "projector", name: "Bedroom", sendOnly: false), Places.cinema)
        let two = Places.of([t("a", "SHIELD"), t("b", "SHIELD"), t("c", "SHIELD")])
        XCTAssertEqual(Set(two.values).count, 3, "no two alike while there's a free one")
        XCTAssertEqual(two["a"], Places.box)
        XCTAssertEqual(two["b"], Places.house)
        XCTAssertEqual(Places.of([t("a", "SHIELD"), t("b", "Bedroom", place: Places.box)]), ["a": Places.house, "b": Places.box], "his pick comes first")
        XCTAssertEqual(Places.of([t("a", "Beach house TV")]), ["a": Places.lighthouse])
        XCTAssertEqual(Places.next(Places.of(his), [("x", "Kitchen"), ("y", "XGIMI")]), ["x": Places.house, "y": Places.cinema])
        var k = Kept()
        k.put(t("a", "SHIELD", "box", place: Places.tent))
        k.put(t("a", "SHIELD"))
        XCTAssertEqual(k.tvs.first?.place, Places.tent)
        XCTAssertEqual(k.tvs.first?.kind, "box")
        // Its remote, paired by this iPhone's own name: that stays when its link is paired again.
        k.change("a") { $0.own = true }
        k.put(t("a", "SHIELD"))
        XCTAssertEqual(k.tvs.first?.own, true)
        // Kept by 1.0, before there were places.
        let old = #"{"phone":"\#(k.phone)","tvs":[{"id":"a","name":"TV","address":{"host":"192.168.1.8","port":8791},"key":[1],"used":1,"sendOnly":false}]}"#
        let read = try JSONDecoder().decode(Kept.self, from: Data(old.utf8))
        XCTAssertEqual(read.tvs.count, 1)
        XCTAssertNil(read.tvs.first?.place)
        XCTAssertNil(read.tvs.first?.own)
    }

    /// A TV that has a remote of its own isn't one that only takes what's sent to it, whatever an older version took it for while it was starting.
    func testHasRemote() {
        func t(_ id: String, _ kind: String? = nil, pin: String? = nil, own: Bool? = nil) -> Tv {
            var x = tv(id, 1)
            x.kind = kind
            x.pin = pin
            x.own = own
            x.sendOnly = true
            return x
        }
        var k = Kept()
        k.tvs = [t("a", "projector"), t("b", pin: "12"), t("c", own: true), t("d", "tv"), t("e")]
        XCTAssertEqual(k.tvs.map(\.hasRemote), [true, true, true, false, false])
        k.putRight()
        XCTAssertEqual(k.tvs.map(\.sendOnly), [false, false, false, true, true])
    }

    /// The TV's answer in words: what it did, or why not.
    func testAnswers() {
        func a(_ ok: Bool, _ name: String, _ said: String) -> [String] {
            let x = Words.answer(.init(ok: ok, name: name, said: said), "SHIELD")
            return [x.ok ? "yes" : "no", x.title, x.line]
        }
        XCTAssertEqual(a(true, "Dune", "Showing it on SHIELD"), ["yes", "Dune", "Showing it on SHIELD"])
        XCTAssertEqual(a(true, "", "Playing it on SHIELD"), ["yes", "Sent to SHIELD", "Playing it on SHIELD"])
        XCTAssertEqual(a(false, "", "Couldn't tell what that is"), ["no", "Couldn’t tell what that is", "Try other words, or another link."])
        XCTAssertEqual(a(false, "", ""), ["no", "Couldn’t tell what that is", "Try other words, or another link."])
        XCTAssertEqual(a(false, "", "That channel isn’t live right now"), ["no", "Not on SHIELD", "That channel isn’t live right now."])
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
