import XCTest
#if canImport(HomeRemote)
@testable import HomeRemote
#else
@testable import Core
#endif

/// What a TV says is on, and what it has to pick from, as this iPhone reads them.
final class NowTests: XCTestCase {
    /// What a TV's search finds, and a title's page, as the TV writes them.
    func testFinds() throws {
        let f = Finds(["rows": [["name": "Movies", "kind": "poster", "items": [["id": "t:tmm603:movie", "title": "The Matrix", "line": "1999", "art": "0123456789abcdef"], ["id": "", "title": "x"]]],
                                ["name": "Tube", "kind": "video", "next": 20, "items": [["id": "v:abc", "title": "A video", "length": "14:02", "done": 40, "line": "A channel, 2 days ago", "by": "A channel"]]],
                                ["name": "On now", "kind": "channel", "items": [["id": "l:1", "title": "News", "left": "22 min left", "live": true]]],
                                ["name": "Odd", "kind": "later", "items": [["id": "a", "title": "b"]]]], "down": true])
        XCTAssertEqual(f.rows.map(\.name), ["Movies", "Tube", "On now"])
        XCTAssertEqual(f.rows[0].items.count, 1)
        XCTAssertTrue(f.rows[0].items[0].isMovie && !f.rows[0].items[0].isShow && f.down)
        XCTAssertEqual(f.rows[1].items[0].length, "14:02")
        XCTAssertEqual(f.rows[1].items[0].done, 40)
        XCTAssertEqual(f.rows.map(\.next), [0, 20, 0])
        XCTAssertEqual(f.rows[1].items[0].by, "A channel")
        XCTAssertTrue(f.rows[2].items[0].live)
        let t = try XCTUnwrap(TitleInfo(["id": "t:tt0903747:series", "title": "Breaking Bad", "facts": ["2008", "5 seasons"], "rating": "9.5", "seasons": [1, 2], "season": 2,
                                         "episodes": [["episode": 1, "title": "Seven Thirty-Seven", "line": "47 min", "seen": true], ["episode": 2, "later": true], ["title": "none"]],
                                         "up": ["season": 2, "episode": 1, "fresh": false], "like": [["id": "t:tmt1:series", "title": "x"]]]))
        XCTAssertTrue(t.isShow)
        XCTAssertEqual(t.episodes.map(\.number), [1, 2])
        XCTAssertEqual(t.episodes[1].title, "Episode 2")
        XCTAssertTrue(t.episodes[0].seen && t.episodes[1].later)
        XCTAssertEqual(t.up, TitleInfo.Up(season: 2, episode: 1, fresh: false))
        XCTAssertNil(TitleInfo(["title": "no id"]))
        XCTAssertEqual(TitleInfo.play("t:tt0903747:series", season: 2, episode: 3), "p:tt0903747:series:2:3")
        XCTAssertEqual(TitleInfo.play("t:tt15239678:movie"), "p:tt15239678:movie")
        XCTAssertEqual(TitleInfo.link("p:tt15239678:movie"), "https://www.imdb.com/title/tt15239678/")
        XCTAssertEqual(TitleInfo.link("v:dQw4w9WgXcQ"), "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        XCTAssertNil(TitleInfo.link("l:0123"))
        XCTAssertNil(TitleInfo.link("p:tmm603:movie"))
        for s in ["https://example.com/a", "www.imdb.com/title/tt1", "youtu.be/abc", "letterboxd.com/film/dune/"] { XCTAssertTrue(Finds.isLink(s), s) }
        for s in ["dune", "the bear season 2", "mr. robot", "a.b", "and/or"] { XCTAssertFalse(Finds.isLink(s), s) }
    }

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
        {"rows":[{"name":"Continue watching","kind":"wide","items":[{"id":"cw:tt1:movie","title":"A","line":"1 h left","done":34,"art":"00000000000000aa"},{"id":"","title":"no id"}]},
        {"name":"For you","kind":"poster","items":[{"id":"t:tt2:movie","title":"B","why":"New to stream"},{"id":"t:tt3:movie","title":"C"}]},{"name":"Empty","kind":"poster","items":[]}]}
        """#.utf8)) as? [String: Any]))
        XCTAssertEqual(s.rows.map(\.name), ["Continue watching", "For you"])
        XCTAssertTrue(s.rows[0].wide && !s.rows[1].wide)
        XCTAssertEqual(s.rows[0].items, [.init(id: "cw:tt1:movie", title: "A", line: "1 h left", done: 34, art: "00000000000000aa")])
        XCTAssertNil(s.rows[1].items[0].done)
        XCTAssertEqual(s.rows[1].items.map(\.why), ["New to stream", ""])
        XCTAssertTrue(Shelf([:]).rows.isEmpty)
    }

    func testApps() {
        XCTAssertEqual(Front.name("com.netflix.ninja"), "Netflix")
        XCTAssertNil(Front.name("com.someone.else"))
        XCTAssertTrue(Front.isHome("com.ethan.home") && Front.isHome("") && Front.isHome("com.google.android.apps.tv.launcherx"))
        XCTAssertFalse(Front.isHome("com.netflix.ninja"))
    }
}
