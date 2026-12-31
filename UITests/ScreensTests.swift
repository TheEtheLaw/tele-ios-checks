import XCTest

/// The app as a person uses it, on a simulator: the demo TV, then the stand-in TV (standin/, with the TV app's own end of the link
/// and a pretend Android TV remote on this Mac), and sharing from Safari. Each screen's picture is kept with the results.
@MainActor
final class ScreensTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-fresh"]
    }

    private func picture(_ name: String) {
        // iOS's own notes over the top (Apple Intelligence's, say) go away first.
        let note = XCUIApplication(bundleIdentifier: "com.apple.springboard").otherElements["NotificationShortLookView"].firstMatch
        if note.exists {
            note.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    @discardableResult private func see(_ e: XCUIElement, _ seconds: Double = 8) -> XCUIElement {
        if !e.waitForExistence(timeout: seconds) {
            picture("missing")
            XCTFail("\(e)")
        }
        return e
    }

    private func type(_ code: String) { for c in code { app.buttons[String(c)].firstMatch.tap() } }

    private var tv: XCUIElement { app.buttons["tv"].firstMatch }

    /// Waits until an element's value and label are as wanted.
    private func wait(_ e: XCUIElement, _ seconds: Double = 8, _ ok: (String) -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        var said = "it isn't there"
        repeat {
            if e.exists { said = "\(e.value as? String ?? "") \(e.label)" }
            if ok(said) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        picture("not as wanted")
        XCTFail("\(e): \(said)")
    }

    private func gone(_ e: XCUIElement, _ seconds: Double = 8) {
        let end = Date().addingTimeInterval(seconds)
        while e.exists, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertFalse(e.exists, "\(e) is still there")
    }

    /// A press on a key, where it's drawn (an arrow is a part of the ring).
    private func press(_ key: String, _ seconds: Double = 0) {
        let k = see(app.buttons[key].firstMatch).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        if seconds > 0 { k.press(forDuration: seconds) } else { k.tap() }
    }

    /// What the page says is on, and the line under it.
    private var title: XCUIElement { app.staticTexts["title"].firstMatch }
    private var line: XCUIElement { app.staticTexts["line"].firstMatch }

    private func tab(_ name: String) { see(app.buttons[name].firstMatch).tap() }

    /// Play or pause, whatever it says it does now.
    private func pressPlay() {
        for n in ["Pause", "Play", "Play or pause"] where app.buttons[n].firstMatch.exists { return press(n) }
        XCTFail("no play key")
    }

    /// For finding out: what each touch does.
    func testTouch() async throws {
        app.launch()
        see(app.staticTexts["Pick your TV"])
        app.buttons["No TV here? Try the demo"].tap()
        see(app.staticTexts["Type the code on your TV"])
        type("482913")
        see(app.staticTexts["One more code"])
        type("7C41E9")
        see(tv)
        func note(_ s: String) {
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            print("TOUCH \(s): \(title.exists ? title.label : "-") | \(line.exists ? line.label : "-") | \(tv.exists ? "\(tv.value ?? "")" : "-")")
        }
        func frames(_ names: [String]) {
            for n in names {
                let e = app.descendants(matching: .any)[n].firstMatch
                print("TOUCH frame of \(n): \(e.exists ? "\(e.frame) \(e.elementType.rawValue) hittable \(e.isHittable)" : "none")")
            }
        }
        frames(["Pause", "Back", "Right", "OK", "Volume up", "Mute", "Home", "Type", "track", "Browse", "Remote"])
        note("start")
        press("Back"); note("Back")
        press("Right"); note("Right")
        press("Volume up"); note("Volume up")
        tab("Browse"); note("Browse")
        frames(["Remote", "Browse", "TVs", "search", "Nine Lanterns"])
        tab("Remote"); note("Remote")
        if !title.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.917)).tap(); note("Remote by its place") }
        picture("t1")
        if !title.exists { app.buttons["Nine Lanterns"].firstMatch.tap(); note("Nine Lanterns") }
        press("Volume up"); note("Volume up")
        tab("TVs"); note("TVs")
        app.buttons["Add a TV"].firstMatch.tap(); note("Add a TV")
        app.buttons["Close"].firstMatch.tap(); note("Close")
        tab("Remote"); note("Remote")
        press("Volume up"); note("Volume up")
        press("Home"); note("Home")
        picture("t2")
    }

    // MARK: - The demo TV

    func testDemo() async throws {
        app.launch()
        see(app.staticTexts["Pick your TV"])
        try await Task.sleep(nanoseconds: 700_000_000)
        picture("1 first screen")
        app.buttons["No TV here? Try the demo"].tap()
        see(app.staticTexts["Type the code on your TV"])
        type("111111")
        wait(app.staticTexts["pairing line"]) { $0.contains("not the code") }
        type("4829")
        picture("2 first code")
        type("13")
        see(app.staticTexts["One more code"])
        type("7C4")
        picture("3 second code")
        type("1E9")
        see(tv)
        wait(tv) { $0.contains("Connected") }
        wait(title) { $0.contains("The Quiet Orchard") }
        try await Task.sleep(nanoseconds: 700_000_000)
        picture("4 remote")
        press("Pause")
        see(app.buttons["Play"].firstMatch)
        press("Play")
        press("Back")
        wait(line) { $0.contains("OK plays it") }
        press("Right")
        wait(title) { $0.contains("Low Tide Radio") }
        press("OK")
        wait(line) { $0.contains("left") }
        press("Volume up")
        wait(tv) { $0.contains("volume 36%") }
        press("Volume up", 1.2)
        wait(tv) { !$0.contains("volume 36%") && !$0.contains("volume 37%") }
        // The volume's bar and the film's line, dragged.
        let bar = see(app.buttons["Mute"].firstMatch)
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.05, thenDragTo: bar.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        wait(tv) { $0.range(of: "volume (6|7|8)[0-9]%", options: .regularExpression) != nil }
        let track = see(app.descendants(matching: .any)["track"].firstMatch)
        track.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        wait(track) { $0.contains("20%") }
        picture("5 playing")
        press("Home")
        wait(title) { $0.contains("Good ") }
        press("Quick settings")
        wait(title) { $0.contains("Quick settings") }
        press("Back")
        wait(line) { $0.contains("Nothing’s playing") }
        try await Task.sleep(nanoseconds: 600_000_000)
        picture("5b nothing on")

        // Typing on the TV.
        press("Type")
        let field = see(app.textFields["typing"])
        field.typeText("orch")
        try await Task.sleep(nanoseconds: 500_000_000)
        picture("6 typing")
        field.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue)
        field.typeText("rbit\n")
        gone(field)
        wait(title) { $0.contains("Orbit Street") }

        // The TV's own search opens the keyboard here by itself.
        press("Home")
        press("OK")
        wait(title) { $0.contains("The Quiet Orchard") }
        press("Left")
        wait(title) { $0.contains("Search") }
        press("OK")
        see(app.textFields["typing"])
        app.buttons["Close"].firstMatch.tap()
        gone(app.textFields["typing"])

        // What to watch.
        tab("Browse")
        see(app.staticTexts["What to watch"])
        see(app.buttons["Nine Lanterns"].firstMatch)
        try await Task.sleep(nanoseconds: 500_000_000)
        picture("7 browse")
        app.buttons["Nine Lanterns"].firstMatch.tap()
        wait(title) { $0.contains("Nine Lanterns") }
        tab("Browse")
        let search = see(app.textFields["search"])
        search.tap()
        search.typeText("Low Tide Radio\n")
        wait(app.descendants(matching: .any)["answer"].firstMatch) { $0.contains("Low Tide Radio") }
        picture("8 the TV's answer")
        tab("Remote")
        wait(title) { $0.contains("Low Tide Radio") }

        // A page from Safari, through the Share sheet.
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        try await shareFrom(safari)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        picture("11 shared")
        try await Task.sleep(nanoseconds: 3_000_000_000)
        app.activate()
        wait(title) { $0.contains("Dune") }
        wait(line) { $0.contains("From your iPhone") }
        picture("12 the demo TV has it")

        // The power, and the TVs.
        press("Power")
        wait(title) { $0.contains("Asleep") }
        try await Task.sleep(nanoseconds: 600_000_000)
        picture("9 asleep")
        press("Power")
        wait(tv) { $0.contains("Connected") }
        tv.tap()
        see(app.staticTexts["Your TV"])
        try await Task.sleep(nanoseconds: 500_000_000)
        picture("10 TVs")
        app.buttons["Edit"].firstMatch.tap()
        see(app.buttons["Forget Demo TV"].firstMatch).tap()
        see(app.staticTexts["Forget Demo TV?"])
        try await Task.sleep(nanoseconds: 400_000_000)
        picture("10b forget it")
        app.buttons["Forget"].firstMatch.tap()
        see(app.staticTexts["Pick your TV"])
    }

    // MARK: - A TV

    /// What the stand-in TV says about itself, or asks it to do something.
    @discardableResult private func standIn(_ path: String) async throws -> [String: Any] {
        let a = Address(host: "127.0.0.1", port: 18799)
        let l = try await NetLine.open(a, seconds: 5)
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

    private func state(_ what: String, _ seconds: Double = 8, _ ok: ([String: Any]) -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while true {
            let s = try await standIn("/state")
            if ok(s) { return }
            if Date() > end { return XCTFail("\(what): \(s)") }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Pairs with the stand-in TV, from the first screen; its remote too, if it has one.
    private func pairLivingRoom(remote: Bool) async throws {
        see(app.staticTexts["Pick your TV"])
        // On the simulator there's no question about the local network; Bonjour comes from dns-sd on this Mac.
        let pair = app.buttons["Pair Living Room"].firstMatch
        if pair.waitForExistence(timeout: 12) {
            try await Task.sleep(nanoseconds: 500_000_000)
            picture("20 found")
            pair.tap()
        } else {
            XCTContext.runActivity(named: "Not found by itself: by its address") { _ in }
            see(app.buttons["Add a TV by its address"].firstMatch).tap()
            see(app.textFields["address"]).typeText("127.0.0.1:18791")
            picture("20 by its address")
            app.buttons["Next"].firstMatch.tap()
        }
        wait(app.staticTexts["pairing line"], 15) { $0.contains("Living Room is showing six numbers") }
        try await state("a code") { ($0["code"] as? String)?.count == 6 }
        type(try await standIn("/state")["code"] as? String ?? "")
        guard remote else { return }
        see(app.staticTexts["One more code"], 15)
        try await state("the remote's code") { ($0["remoteCode"] as? String)?.count == 6 }
        type((try await standIn("/state")["remoteCode"] as? String ?? "").uppercased())
        see(tv, 15)
        wait(tv, 15) { $0.contains("Connected") }
    }

    func testTv() async throws {
        try await standIn("/do?what=forget")
        try await standIn("/do?what=newremote")
        try await standIn("/do?what=clear")
        try await standIn("/do?what=play&film=0&at=1500000")
        app.launch()
        try await pairLivingRoom(remote: true)
        wait(line, 15) { $0.contains("left") }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        picture("21 connected")

        for k in ["Up", "Down", "Left", "Right", "OK", "Back", "Home", "Quick settings", "Rewind"] { press(k) }
        pressPlay()
        for k in ["Forward", "Volume up", "Volume down", "Mute"] { press(k) }
        try await state("the keys") { ($0["keys"] as? [String] ?? []) == ["19", "20", "21", "22", "23", "4", "3", "176", "89", "85", "90", "24", "25", "164"] }
        try await standIn("/do?what=clear")
        press("OK", 1)
        press("Right", 1)
        try await state("held keys") { let k = $0["keys"] as? [String] ?? []; return k.count == 5 && k[2] == "22" }

        // The film, moved to its middle.
        try await standIn("/do?what=play&film=0&at=1500000")
        let track = see(app.descendants(matching: .any)["track"].firstMatch, 10)
        track.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        try await state("moved") { ($0["at"] as? NSNumber)?.int64Value ?? 0 > 2_400_000 }

        // What it has to watch, with the TV's own pictures; one opened there.
        tab("Browse")
        see(app.staticTexts["Keep watching"], 15)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        picture("21b browse")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'min left'")).element(boundBy: 1).tap()
        wait(title, 12) { $0.contains("Low Tide Radio") }
        try await state("opened from the shelf") { "\($0["opened"] ?? "")".contains("cw:tt0000001") }

        // The TV's text field opens the keyboard here by itself.
        try await standIn("/do?what=typing")
        let field = see(app.textFields["typing"], 10)
        field.typeText("Dune")
        try await state("typing") { ($0["field"] as? String ?? "").hasSuffix("Dune") }
        picture("22 typing")
        app.buttons["Close"].firstMatch.tap()
        gone(field)

        // The TVs' page.
        tab("TVs")
        see(app.staticTexts["Your TV"])
        try await Task.sleep(nanoseconds: 2_000_000_000)
        picture("22b TVs")
        tab("Remote")

        // A TV from before it said what's on.
        try await standIn("/do?what=old&on=1")
        wait(line, 15) { $0.contains("Ready") }
        try await standIn("/do?what=old&on=0")
        wait(line, 15) { !$0.contains("Ready") }

        // A link from Safari.
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        picture("23 Safari")
        try await shareFrom(safari)
        try await state("the link", 20) { "\($0["opened"] ?? "")".contains("127.0.0.1:18799/page/Dune") }
        try await Task.sleep(nanoseconds: 700_000_000)
        picture("26 sent")
        try await Task.sleep(nanoseconds: 2_500_000_000)
        picture("27 the card went by itself")

        // Cut off, it comes back by itself.
        app.activate()
        wait(tv, 15) { $0.contains("Connected") }
        try await standIn("/do?what=cut")
        try await Task.sleep(nanoseconds: 300_000_000)
        wait(tv, 15) { $0.contains("Connected") }

        // Forgotten here, forgotten there.
        tv.tap()
        see(app.buttons["Edit"].firstMatch).tap()
        see(app.buttons["Forget Living Room"].firstMatch).tap()
        see(app.staticTexts["Forget Living Room?"])
        app.buttons["Forget"].firstMatch.tap()
        see(app.staticTexts["Pick your TV"])
        try await state("forgotten there") { ($0["phones"] as? Int ?? 1) == 0 }
    }

    /// Opens a page in Safari and shares it with Tele. In iOS 26's Safari, Share is in the "more" menu, and a tip can
    /// be in front of it the first time.
    private func shareFrom(_ safari: XCUIApplication) async throws {
        let bar = safari.textFields["Address"].firstMatch
        see(bar, 20).tap() // the first time, Safari takes a while
        for _ in 0..<3 where !safari.keyboards.firstMatch.waitForExistence(timeout: 4) { bar.tap() }
        safari.typeText("http://127.0.0.1:18799/page/Dune\n")
        try await Task.sleep(nanoseconds: 3_000_000_000)
        picture("24 a page")
        let share = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Share' OR identifier == 'ShareButton'")).firstMatch
        let more = safari.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'more' OR identifier CONTAINS[c] 'more'")).firstMatch
        for _ in 0..<4 where !share.exists {
            if more.exists { more.tap() } else { safari.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.944)).tap() }
            _ = share.waitForExistence(timeout: 2)
        }
        if !share.exists {
            let a = XCTAttachment(string: safari.debugDescription)
            a.name = "Safari's screen"
            a.lifetime = .keepAlways
            add(a)
        }
        see(share, 2).tap()
        try await Task.sleep(nanoseconds: 2_500_000_000)
        picture("25 the Share sheet")
        let ours = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Tele'")).firstMatch
        see(ours, 6).tap()
    }

    /// A TV with no remote service, as Samsung's: it takes searches and links, and says so. (Last: the stand-in's remote is
    /// gone for good after this.)
    func testZSendOnly() async throws {
        try await standIn("/do?what=forget")
        try await standIn("/do?what=noremote")
        app.launch()
        try await pairLivingRoom(remote: false)
        let ask = see(app.buttons["Search on it"].firstMatch, 15)
        try await Task.sleep(nanoseconds: 700_000_000)
        picture("30 a TV that takes searches only")
        ask.tap()
        let search = see(app.textFields["search"])
        search.tap()
        search.typeText("nonsense\n")
        wait(app.descendants(matching: .any)["answer"].firstMatch) { $0.contains("tell what that is") && $0.contains("Try other words") }
        picture("31 it couldn't tell")
        search.tap()
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "dune part two\n")
        wait(app.descendants(matching: .any)["answer"].firstMatch) { $0.contains("Dune: Part Two") }
        try await state("both sent") { ($0["opened"] as? [String] ?? []).suffix(2) == ["nonsense", "dune part two"] }
    }
}
