import XCTest
#if canImport(HomeRemote)
@testable import HomeRemote
#else
@testable import Core
#endif

/// What a TV says is on, and what it has to pick from, as this iPhone reads them.
final class NowTests: XCTestCase {
    private func now(_ json: String, _ clock: Double = 100) throws -> Now {
        Now(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]), clock: clock)
    }

    func testAFilm() throws {
        let f = try now(#"{"what":"film","title":"The Quiet Orchard","at":2530000,"length":7440000,"paused":false,"seek":true,"art":"00000000000000aa"}"#)
        XCTAssertTrue(f.known && f.on && f.hasPlace && f.seek && !f.live && !f.asleep)
        XCTAssertEqual(f.art, "00000000000000aa")
        XCTAssertEqual(f.words(at: f.at(100)), "1 h 22 min left")
        XCTAssertEqual(f.at(160), 2_590_000) // a minute later it's a minute on
        XCTAssertEqual(f.at(1_000_000), 7_440_000) // never past its end
        XCTAssertEqual(f.words(at: 7_440_000), "Under a minute left")
        var p = f
        p.paused = true
        XCTAssertEqual(p.at(160), 2_530_000)
    }

    func testOthers() throws {
        let s = try now(#"{"what":"show","title":"Low Tide Radio","line":"Season 1, episode 4: The Mast","at":1800000,"length":2880000,"paused":false,"seek":true}"#)
        XCTAssertEqual(s.words(at: s.at(100)), "Season 1, episode 4: The Mast, 18 min left")
        XCTAssertNil(s.art)
        let l = try now(#"{"what":"live","title":"Lakers at Celtics","line":"TNT","at":0,"length":0,"paused":false,"seek":false,"art":"00000000000000bb","logo":true}"#)
        XCTAssertTrue(l.on && l.live && l.sign && !l.hasPlace)
        XCTAssertEqual(l.words(at: 0), "TNT")
        let none = try now(#"{"what":"none"}"#), asleep = try now(#"{"what":"none","asleep":true}"#)
        XCTAssertTrue(none.known && !none.on && !none.asleep && asleep.asleep)
        XCTAssertFalse(Now().known)
        XCTAssertEqual(Now.left(3_600_000), "1 h left")
        XCTAssertEqual(Now.left(59 * 60_000), "59 min left")
    }

    func testShelf() throws {
        let s = Shelf(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(#"""
        {"rows":[{"name":"Keep watching","kind":"wide","items":[{"id":"cw:tt1:movie","title":"A","line":"1 h left","done":34,"art":"00000000000000aa"},{"id":"","title":"no id"}]},
        {"name":"Tonight","kind":"poster","items":[{"id":"t:tt2:movie","title":"B"}]},{"name":"Empty","kind":"poster","items":[]}]}
        """#.utf8)) as? [String: Any]))
        XCTAssertEqual(s.rows.map(\.name), ["Keep watching", "Tonight"])
        XCTAssertTrue(s.rows[0].wide && !s.rows[1].wide)
        XCTAssertEqual(s.rows[0].items, [.init(id: "cw:tt1:movie", title: "A", line: "1 h left", done: 34, art: "00000000000000aa")])
        XCTAssertNil(s.rows[1].items[0].done)
        XCTAssertTrue(Shelf([:]).rows.isEmpty)
    }

    func testApps() {
        XCTAssertEqual(Front.name("com.netflix.ninja"), "Netflix")
        XCTAssertNil(Front.name("com.someone.else"))
        XCTAssertTrue(Front.isHome("com.ethan.home") && Front.isHome("") && Front.isHome("com.google.android.apps.tv.launcherx"))
        XCTAssertFalse(Front.isHome("com.netflix.ninja"))
    }
}
