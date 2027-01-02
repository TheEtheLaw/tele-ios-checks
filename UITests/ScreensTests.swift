import XCTest

/// The app as a person uses it, on a simulator: the demo TV, then the stand-in TV (standin/, with the TV app's own end of the link
/// and a pretend Android TV remote on this Mac), and sharing from Safari. Each screen's picture is kept with the results.
@MainActor
final class ScreensTests: XCTestCase {
    private var app: XCUIApplication!
    /// Something wasn't as it should be: the rest is let go of quickly.
    private var over = false

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-fresh"]
        try await standIn("/do?what=remoteup") // (whatever the test before this one left)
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

    @discardableResult private func see(_ e: XCUIElement, _ seconds: Double = 8, line: UInt = #line) -> XCUIElement {
        if !over, !e.exists, !e.waitForExistence(timeout: seconds) { fail("\(e) isn't there", line) }
        return e
    }

    private func fail(_ s: String, _ line: UInt) {
        picture("99 not as wanted, line \(line)")
        over = true
        XCTFail(s, line: line)
    }

    private func type(_ code: String) { for c in code where !over { app.buttons[String(c)].firstMatch.tap() } }

    private var tv: XCUIElement { app.buttons["tv"].firstMatch }

    /// Waits until an element's value and label are as wanted.
    private func wait(_ e: XCUIElement, _ seconds: Double = 8, line: UInt = #line, _ ok: (String) -> Bool) {
        if over { return }
        let end = Date().addingTimeInterval(seconds)
        var said = "it isn't there"
        repeat {
            if e.exists { said = "\(e.value as? String ?? "") \(e.label)" }
            if ok(said) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        fail("\(e): \(said)", line)
    }

    private func gone(_ e: XCUIElement, _ seconds: Double = 8, line: UInt = #line) {
        if over { return }
        let end = Date().addingTimeInterval(seconds)
        while e.exists, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        if e.exists { fail("\(e) is still there", line) }
    }

    /// A press on a key, where it's drawn (an arrow is a part of the ring).
    private func press(_ key: String, _ seconds: Double = 0, line: UInt = #line) {
        let b = see(app.buttons[key].firstMatch, line: line)
        if over { return }
        let k = b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        if seconds > 0 { k.press(forDuration: seconds) } else { k.tap() }
    }

    /// What the page says is on, and the line under it.
    private var title: XCUIElement { app.staticTexts["title"].firstMatch }
    private var line: XCUIElement { app.staticTexts["line"].firstMatch }

    /// A button with these words in its name.
    private func having(_ words: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch }

    private func tab(_ name: String, line: UInt = #line) { tap(app.buttons[name].firstMatch, line: line) }

    private func tap(_ e: XCUIElement, _ seconds: Double = 8, line: UInt = #line) {
        see(e, seconds, line: line)
        if !over { e.tap() }
    }

    /// Types into a field, with the keyboard up for it (a tap brings it, if the app didn't).
    private func write(_ e: XCUIElement, _ s: String, line: UInt = #line) {
        see(e, line: line)
        var tries = 0
        while !over, tries < 3, !app.keyboards.firstMatch.waitForExistence(timeout: 4) {
            e.tap()
            tries += 1
        }
        if !over { e.typeText(s) }
    }

    /// Play or pause, whatever it says it does now.
    private func pressPlay() {
        for n in ["Pause", "Play", "Play or pause"] where !over && app.buttons[n].firstMatch.exists { return press(n) }
    }

    // MARK: - The demo TV

    /// A page from Safari, through the Share sheet, to the demo TV.
    func testShare() async throws {
        app.launch()
        tap(app.buttons["No TV here? Try the demo"].firstMatch)
        see(app.staticTexts["Type the code on your TV"])
        type("482913")
        see(app.staticTexts["One more code"])
        type("7C41E9")
        wait(tv) { $0.contains("Connected") }
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        try await shareFrom(safari)
        _ = safari.descendants(matching: .any)["share words"].firstMatch.waitForExistence(timeout: 12)
        try await Task.sleep(nanoseconds: 700_000_000)
        picture("40 shared")
        try await Task.sleep(nanoseconds: 3_500_000_000)
        app.activate()
        wait(title, 20) { $0.contains("Dune") }
        wait(line) { $0.contains("From your iPhone") }
        picture("41 the demo TV has it")
    }

    func testDemo() async throws {
        app.launch()
        see(app.staticTexts["Pick your TV"])
        try await Task.sleep(nanoseconds: 700_000_000)
        picture("1 first screen")
        tap(app.buttons["No TV here? Try the demo"].firstMatch)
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
        picture("4 a new TV on this Wi-Fi")
        tab("TVs") // seen there, it isn't offered on the remote's page anymore
        try await Task.sleep(nanoseconds: 700_000_000)
        picture("4b TVs")
        tab("Remote")
        gone(app.buttons["Pair Living Room"].firstMatch)
        try await Task.sleep(nanoseconds: 700_000_000)
        picture("4c remote")
        tap(app.buttons["Show my screen"].firstMatch) // the demo is only in the app
        wait(app.staticTexts["said"]) { $0.contains("demo TV can’t show it") }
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
        if !over { bar.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.05, thenDragTo: bar.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))) }
        wait(tv) { $0.range(of: "volume (6|7|8)[0-9]%", options: .regularExpression) != nil }
        press("Mute")
        wait(tv) { $0.contains("muted") }
        press("Mute")
        wait(tv) { $0.range(of: "volume (6|7|8)[0-9]%", options: .regularExpression) != nil }
        let track = see(app.descendants(matching: .any)["track"].firstMatch)
        if !over { track.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap() }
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
        write(field, "orch")
        try await Task.sleep(nanoseconds: 500_000_000)
        picture("6 typing")
        write(field, String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "rbit\n")
        gone(field, 30) // the simulator's keyboard can take its time, the first time
        wait(title) { $0.contains("Orbit Street") }

        // The TV's own search opens the keyboard here by itself.
        press("Home")
        press("OK")
        wait(title) { $0.contains("The Quiet Orchard") }
        press("Left")
        wait(title) { $0.contains("Search") }
        press("OK")
        see(app.textFields["typing"])
        tap(app.buttons["Close"].firstMatch)
        gone(app.textFields["typing"])

        // What to watch.
        tab("Browse")
        see(app.staticTexts["What to watch"])
        see(app.buttons["Nine Lanterns, New to stream"].firstMatch) // and why it's picked
        try await Task.sleep(nanoseconds: 500_000_000)
        picture("7 browse")
        tap(app.buttons["Nine Lanterns, New to stream"].firstMatch)
        wait(title) { $0.contains("Nine Lanterns") }

        // Looked for here: what's found as he types, a show's page, another season of it, the TV to play on.
        tab("Browse")
        let search = see(app.textFields["search"])
        write(search, "t")
        see(app.buttons["The Quiet Orchard, 2023"].firstMatch)
        try await Task.sleep(nanoseconds: 600_000_000)
        picture("7b found as he types")
        write(search, "\n") // the keyboard goes
        tap(app.buttons["Shows"].firstMatch)
        gone(app.buttons["The Quiet Orchard, 2023"].firstMatch)
        tap(app.buttons["Low Tide Radio, 2021"].firstMatch)
        wait(app.staticTexts["title name"]) { $0.contains("Low Tide Radio") }
        wait(app.buttons["play it"].firstMatch) { $0.contains("Continue season 1, episode 4") }
        try await Task.sleep(nanoseconds: 600_000_000)
        picture("7c a show's page")
        tap(app.buttons["Season 2"].firstMatch)
        app.swipeUp()
        see(having("Signal Fire"))
        try await Task.sleep(nanoseconds: 900_000_000)
        picture("7d its second season")
        app.swipeDown()
        tap(app.buttons["play on"].firstMatch)
        see(app.staticTexts["Play on"])
        try await Task.sleep(nanoseconds: 500_000_000)
        picture("7e the TV to play on")
        tap(app.buttons["Close"].firstMatch)
        gone(app.staticTexts["Play on"])
        tap(app.buttons["Back"].firstMatch)
        tap(app.buttons["Movies"].firstMatch)
        tap(app.buttons["Nine Lanterns, 2024"].firstMatch)
        wait(app.buttons["play it"].firstMatch) { $0.contains("Play on Demo TV") }
        try await Task.sleep(nanoseconds: 600_000_000)
        picture("7f a film's page")
        tap(app.buttons["play it"].firstMatch)
        wait(title) { $0.contains("Nine Lanterns") }
        // The words themselves to the TV, as before.
        tab("Browse")
        tab("Browse") // its page is still up: once more, and Browse is back as it was
        tap(app.buttons["Clear"].firstMatch)
        see(app.staticTexts["Continue watching"])
        write(search, "Low Tide Radio")
        tap(app.buttons["send it"].firstMatch)
        wait(app.descendants(matching: .any)["answer"].firstMatch) { $0.contains("Low Tide Radio") }
        picture("8 the TV's answer")
        tab("Remote")
        wait(title) { $0.contains("Low Tide Radio") }

        // The power, and the TVs.
        press("Power")
        wait(title) { $0.contains("Asleep") }
        try await Task.sleep(nanoseconds: 600_000_000)
        picture("9 asleep")
        press("Power")
        wait(tv) { $0.contains("Connected") }
        tap(tv)
        see(app.staticTexts["Your TV"])
        try await Task.sleep(nanoseconds: 500_000_000)
        picture("10 TVs")
        // The TVs on this Wi-Fi over it, and back: the keys still work after that.
        tap(app.buttons["Add a TV"].firstMatch)
        see(app.buttons["Add a TV by its address"].firstMatch)
        try await Task.sleep(nanoseconds: 500_000_000)
        picture("10a add a TV")
        tap(app.buttons["Close"].firstMatch)
        tab("Remote")
        press("Home")
        wait(line) { $0.contains("Nothing’s playing") }
        // With a film on, another picture for it: a place on the street, then each of the devices; and forgetting it.
        press("OK")
        press("OK")
        wait(line) { $0.contains("left") }
        tab("TVs")
        tap(app.buttons["Edit"].firstMatch)
        try await Task.sleep(nanoseconds: 400_000_000)
        picture("10c changing them")
        press("Change Demo TV") // in its middle, not on its cross
        see(app.buttons["Lighthouse"].firstMatch)
        try await Task.sleep(nanoseconds: 500_000_000)
        picture("10d its place on the street")
        tap(app.buttons["Lighthouse"].firstMatch)
        gone(app.buttons["Lighthouse"].firstMatch)
        try await Task.sleep(nanoseconds: 500_000_000)
        picture("10e at the lighthouse")
        for (i, d) in ["Streaming box", "Projector", "Portable projector", "Streaming stick", "TV"].enumerated() {
            press("Change Demo TV")
            tap(app.buttons[d].firstMatch)
            gone(app.buttons["Lighthouse"].firstMatch)
            try await Task.sleep(nanoseconds: 700_000_000)
            picture("10f\(i) \(d)")
        }
        tap(app.buttons["Forget Demo TV"].firstMatch)
        see(app.staticTexts["Forget Demo TV?"])
        try await Task.sleep(nanoseconds: 400_000_000)
        picture("10b forget it")
        tap(app.buttons["Forget"].firstMatch)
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

    private func state(_ what: String, _ seconds: Double = 8, line: UInt = #line, _ ok: ([String: Any]) -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !over {
            let s = try await standIn("/state")
            if ok(s) { return }
            if Date() > end { return fail("\(what): \(s)", line) }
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
            tap(pair)
        } else {
            XCTContext.runActivity(named: "Not found by itself: by its address") { _ in }
            tap(app.buttons["Add a TV by its address"].firstMatch)
            write(app.textFields["address"], "127.0.0.1:18791")
            picture("20 by its address")
            tap(app.buttons["Next"].firstMatch)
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

    /// Quick presses one after the other, and long ones: each arrives, once, as what it was.
    func testQuick() async throws {
        try await standIn("/do?what=forget")
        try await standIn("/do?what=newremote")
        try await standIn("/do?what=clear")
        app.launch()
        try await pairLivingRoom(remote: true)
        for _ in 0..<6 { for k in ["Mute", "Right", "OK"] { press(k) } }
        try await state("quick keys") { ($0["keys"] as? [String] ?? []) == Array(repeating: ["164", "22", "23"], count: 6).flatMap { $0 } }
        for _ in 0..<3 where !over {
            try await standIn("/do?what=clear")
            press("OK", 0.9)
            try await Task.sleep(nanoseconds: 1_200_000_000)
            try await state("a long OK", 0) { ($0["keys"] as? [String] ?? []) == ["23 down", "23 up"] }
        }
    }

    /// Two phones on one TV. This iPhone was paired when all phones had one name: it goes on with no code. Another one pairs by that
    /// name, and the TV forgets this one: it's asked for a code a last time, and from then on nobody's pairing forgets it.
    func testTwoPhones() async throws {
        try await standIn("/do?what=forget")
        try await standIn("/do?what=newremote")
        try await standIn("/do?what=clear")
        func names() async throws -> [String] { try await standIn("/state")["remoteNames"] as? [String] ?? [] }
        func again() {
            app.terminate()
            app.launchArguments = []
            app.launch()
        }
        app.launchArguments = ["-fresh", "-before"]
        app.launch()
        try await pairLivingRoom(remote: true)
        var known = try await names()
        XCTAssertEqual(known, ["CN=atvremote"])
        again()
        wait(tv, 15) { $0.contains("Connected") }
        app.terminate()
        try await standIn("/do?what=rival")
        again()
        tap(app.buttons["Show the code"].firstMatch, 15)
        see(app.staticTexts["One more code"], 15)
        try await state("the remote's code") { ($0["remoteCode"] as? String)?.count == 6 }
        type((try await standIn("/state")["remoteCode"] as? String ?? "").uppercased())
        wait(tv, 15) { $0.contains("Connected") }
        known = try await names()
        XCTAssertTrue(known.count == 2 && known[0] == "CN=atvremote" && known[1].range(of: "^CN=atvremote/[0-9a-f]{16}$", options: .regularExpression) != nil, "\(known)")
        app.terminate()
        try await standIn("/do?what=rival")
        try await standIn("/do?what=rival&name=CN%3Datvremote%2F0011223344556677")
        again()
        wait(tv, 15) { $0.contains("Connected") }
        press("Up")
        try await state("a key") { ($0["keys"] as? [String] ?? []).last == "19" }
    }

    /// A TV that was just turned on: Tele there answers before its own remote does. The keys stay, and it connects by itself.
    func testStarting() async throws {
        try await standIn("/do?what=forget")
        try await standIn("/do?what=newremote")
        try await standIn("/do?what=clear")
        try await standIn("/do?what=play&film=-1") // nothing on: the page says how it is with the TV
        app.launch()
        try await pairLivingRoom(remote: true)
        wait(line, 30) { !$0.contains("Connecting") }
        try await standIn("/do?what=remotedown")
        wait(line, 40) { $0.contains("Connecting") }
        try await Task.sleep(nanoseconds: 8_000_000_000)
        see(app.buttons["OK"].firstMatch)
        XCTAssertFalse(app.buttons["Search on it"].exists, "taken for a TV without a remote")
        wait(line, 20) { $0.contains("Connecting") }
        picture("29 a TV that is starting")
        try await standIn("/do?what=remoteup")
        wait(line, 40) { !$0.contains("Connecting") }
        press("OK")
        try await state("a key after it") { ($0["keys"] as? [String] ?? []).contains("23") }
    }

    /// Words typed on another kind are looked for on Tube as he goes over to it, and its videos go on for as long as the TV has more.
    func testTubeGoesOn() async throws {
        try await standIn("/do?what=play&film=-1")
        app.launch()
        try await pairLivingRoom(remote: true)
        tab("Browse")
        write(app.textFields["search"], "endless lakes")
        see(app.buttons["Search Tube for “endless lakes”"].firstMatch, 20)
        tap(app.buttons["Movies"].firstMatch)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        try await state("Tube not asked yet") { !($0["opened"] as? [String] ?? []).contains { $0.hasPrefix("find tube") } }
        tap(app.buttons["Tube"].firstMatch)
        see(having("Lake crossing number 2, The Workshop"), 20)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        picture("21e Tube alone")
        let far = having("Lake crossing number 95, The Workshop")
        for _ in 0..<40 where !far.exists || !far.isHittable { app.swipeUp(velocity: .fast) }
        see(far, 10)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        picture("21f the last of them")
        try await state("each part asked for once") { ($0["opened"] as? [String] ?? []).filter { $0.hasPrefix("find tube+ endless lakes") }.count == 5 }
        for _ in 0..<40 where !app.textFields["search"].isHittable { app.swipeDown(velocity: .fast) }
        see(having("Lake crossing number 2, The Workshop"), 10)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        picture("21g back at the top")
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
        see(app.buttons["Show my screen"].firstMatch)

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
        if !over { track.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        try await state("moved") { ($0["at"] as? NSNumber)?.int64Value ?? 0 > 2_400_000 }

        // What it has to watch, with the TV's own pictures; one opened there.
        tab("Browse")
        see(app.staticTexts["Continue watching"], 15)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        picture("21b browse")
        // It stays current while it's open: less left of the film, and a game on now comes first; pressed, it plays there.
        try await standIn("/do?what=left&min=21")
        try await standIn("/do?what=game&on=1")
        see(app.buttons["Herons at Lanterns, Live, 12 channels"].firstMatch, 45)
        see(having("1 h 21 min left"))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        picture("21b2 a game on now")
        tap(app.buttons["Herons at Lanterns, Live, 12 channels"].firstMatch)
        try await state("the game played") { "\($0["opened"] ?? "")".contains("l:00000000000000a3") }
        try await standIn("/do?what=game&on=0")
        try await standIn("/do?what=left&min=22")
        try await standIn("/do?what=play&film=0&at=1500000")
        tab("Browse")
        see(having("1 h 22 min left"), 45)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'min left'")).element(boundBy: 1))
        wait(title, 12) { $0.contains("Low Tide Radio") }
        try await state("opened from the shelf") { "\($0["opened"] ?? "")".contains("cw:tt0000001") }

        // Looked for on the TV, shown here: nothing changes there until an episode's played.
        tab("Browse")
        write(app.textFields["search"], "lo")
        see(app.buttons["Low Tide Radio, 2023"].firstMatch, 12)
        // Tube isn't looked through before he presses Search (YouTube counts how often it's asked).
        see(app.buttons["Search Tube for “lo”"].firstMatch, 12)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        picture("21b3 Tube waits")
        try await state("Tube not asked yet") { !($0["opened"] as? [String] ?? []).contains { $0.hasPrefix("find tube") } }
        write(app.textFields["search"], "\n")
        see(having("How lo is made, part 1"), 12)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        picture("21c found on the TV")
        try await state("looked for there") { let o = $0["opened"] as? [String] ?? []; return o.contains("find titles lo") && o.last?.hasPrefix("find ") == true }
        tap(app.buttons["Low Tide Radio, 2023"].firstMatch)
        wait(app.buttons["play it"].firstMatch, 12) { $0.contains("Continue season 1, episode 4") }
        tap(app.buttons["Season 2"].firstMatch)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        picture("21d a show's page from the TV")
        tap(having("Part 3"))
        try await state("an episode played") { "\($0["opened"] ?? "")".contains("p:tt0000001:series:2:3") }
        wait(title, 12) { $0.contains("Low Tide Radio") }

        // The TV's text field opens the keyboard here by itself.
        try await standIn("/do?what=typing")
        let field = see(app.textFields["typing"], 10)
        write(field, "Dune")
        try await state("typing") { ($0["field"] as? String ?? "").hasSuffix("Dune") }
        picture("22 typing")
        tap(app.buttons["Close"].firstMatch)
        gone(field)

        // Half a word typed on the TV, in Tele's own box: here at once to go on with, and one text on both; then its Search.
        try await standIn("/do?what=clear")
        try await standIn("/do?what=box&value=blue%20pl&hint=Search%20Tube")
        press("Type")
        see(field, 10)
        wait(field) { $0.hasPrefix("blue pl ") }
        picture("22a half a word from the TV")
        write(field, "anet")
        try await state("gone on with") { $0["box"] as? String == "blue planet" }
        try await standIn("/do?what=letters&value=s")
        wait(field) { $0.hasPrefix("blue planets") }
        write(field, "\n")
        gone(field)
        try await state("searched for there") { $0["boxWent"] as? [String] == ["blue planets"] && ($0["keys"] as? [String] ?? []).allSatisfy { $0 != "67" && $0 != "66" } }
        try await standIn("/do?what=box")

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
        try await state("the link", 30) { "\($0["opened"] ?? "")".contains("127.0.0.1:18799/page/Dune") }
        _ = safari.descendants(matching: .any)["share words"].firstMatch.waitForExistence(timeout: 4)
        picture("26 sent")
        try await Task.sleep(nanoseconds: 2_500_000_000)
        picture("27 the card went by itself")
        // One that the TV can't get: the card says why, and Tele has it ready.
        try await shareFrom(safari, "Private")
        wait(safari.descendants(matching: .any)["share words"].firstMatch, 15) { $0.contains("Not on Living Room") && $0.contains("Open Tele to show it") }
        picture("28 only this iPhone can show it")
        app.activate()
        wait(app.descendants(matching: .any)["answer"].firstMatch, 15) { $0.contains("Not on Living Room") && $0.contains("signed in there") }
        see(app.buttons["Show it from this iPhone"].firstMatch)
        picture("29 and Tele offers to")
        tab("Remote")

        // Cut off, it comes back by itself.
        app.activate()
        wait(tv, 15) { $0.contains("Connected") }
        try await standIn("/do?what=cut")
        try await Task.sleep(nanoseconds: 300_000_000)
        wait(tv, 15) { $0.contains("Connected") }

        // Forgotten here, forgotten there.
        tap(tv)
        tap(app.buttons["Edit"].firstMatch)
        tap(app.buttons["Forget Living Room"].firstMatch)
        see(app.staticTexts["Forget Living Room?"])
        tap(app.buttons["Forget"].firstMatch)
        see(app.staticTexts["Pick your TV"])
        try await state("forgotten there") { ($0["phones"] as? Int ?? 1) == 0 }
    }

    /// Opens a page in Safari and shares it with Tele. In iOS 26's Safari, Share is in the "more" menu, and a tip can
    /// be in front of it the first time.
    private func shareFrom(_ safari: XCUIApplication, _ page: String = "Dune") async throws {
        if over { return }
        let bar = safari.textFields["Address"].firstMatch
        see(bar, 90).tap() // the first time, Safari takes a while (most of all with an iOS that was just put on)
        for _ in 0..<3 where !safari.keyboards.firstMatch.waitForExistence(timeout: 4) { bar.tap() }
        safari.typeText("http://127.0.0.1:18799/page/\(page)\n")
        see(safari.staticTexts[page].firstMatch, 30) // while it loads, there's no Share in Safari's menu
        try await Task.sleep(nanoseconds: 1_500_000_000)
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
        see(ours, 25).tap() // (the sheet stays empty for a while on a slow Mac)
    }

    /// "Show my screen" on, as far as the app knows (Apple's broadcast doesn't run in a simulator): what the pages say, stopping it, and Apple's
    /// sheet for it, if it comes up here.
    func testShowing() async throws {
        try await standIn("/do?what=forget")
        try await standIn("/do?what=newremote")
        try await standIn("/do?what=play&film=0&at=1500000")
        app.launchArguments.append("-showing")
        app.launch()
        try await pairLivingRoom(remote: true)
        wait(title, 15) { $0.contains("Your screen is on the TV") }
        see(app.buttons["Stop"].firstMatch)
        try await Task.sleep(nanoseconds: 1_200_000_000)
        picture("32 its screen on the TV")
        // A link the TV can't get by itself: its screen is on the TV already, so the link opens here.
        tab("Browse")
        let answer = app.descendants(matching: .any)["answer"].firstMatch
        write(app.textFields["search"], "http://127.0.0.1:18799/page/Private\n")
        wait(answer, 12) { $0.contains("Not on Living Room") && $0.contains("signed in there") }
        tap(app.buttons["Show it from this iPhone"].firstMatch)
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        if !over, !safari.wait(for: .runningForeground, timeout: 15) { fail("the link didn't open here", #line) }
        see(safari.staticTexts["A page to share."].firstMatch, 40)
        picture("32b the link, opened here")
        app.activate()
        tab("TVs")
        see(app.buttons["Stop showing my screen"].firstMatch)
        try await Task.sleep(nanoseconds: 900_000_000)
        picture("33 TVs, its screen on one")
        tab("Remote")
        tap(app.buttons["Stop"].firstMatch)
        wait(line, 15) { $0.contains("left") }
        tab("TVs")
        let show = see(app.buttons["Show my screen"].firstMatch)
        try await Task.sleep(nanoseconds: 900_000_000)
        picture("34 TVs")
        if !over { show.tap() }
        wait(app.buttons["Show my screen"].firstMatch) { $0.contains("pressed") }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        picture("35 Apple's sheet for it")
        tab("Remote")
        press("Show my screen")
        wait(app.buttons["Show my screen"].firstMatch) { $0.contains("pressed") }
        // That link with its screen not on the TV: Apple's sheet comes first.
        tab("Browse")
        see(app.buttons["Show it from this iPhone"].firstMatch)
        try await Task.sleep(nanoseconds: 700_000_000)
        picture("36 a link that only this iPhone can show")
        tap(app.buttons["Show it from this iPhone"].firstMatch)
        wait(app.buttons["Show it from this iPhone"].firstMatch) { $0.contains("pressed") }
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
        tap(app.buttons["Show my screen"].firstMatch)
        wait(app.staticTexts["said"]) { $0.contains("Control Center") }
        tap(ask)
        let search = see(app.textFields["search"])
        write(search, "nonsense\n")
        wait(app.descendants(matching: .any)["answer"].firstMatch) { $0.contains("tell what that is") && $0.contains("Try other words") }
        picture("31 it couldn't tell")
        write(search, String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "dune part two\n")
        wait(app.descendants(matching: .any)["answer"].firstMatch) { $0.contains("Dune: Part Two") }
        try await state("both sent") { ($0["opened"] as? [String] ?? []).suffix(2) == ["nonsense", "dune part two"] }
    }
}
