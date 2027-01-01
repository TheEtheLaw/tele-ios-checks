import Foundation

/// "Show my screen": whether it's on. iOS runs the piece of the app that sends the screen (Show/) apart from the app; they tell each other
/// through a small file in the folder they share, and a word from iOS when it changes.
struct ShowState: Codable, Equatable {
    /// The TV it's on, by id, and its name ("": none).
    var tv = "", name = ""
    /// It's on the TV's screen (not yet: it's starting).
    var seen = false
    /// Written again every few seconds while it's on: an old one is from a run that iOS cut short.
    var at = Date.distantPast

    var on: Bool { !tv.isEmpty && Date().timeIntervalSince(at) < 9 }

    /// The piece that sends it, as iOS knows it.
    static let piece = "com.qwerno.homeremote.show"
    private static let changed = "com.qwerno.homeremote.show.changed", stop = "com.qwerno.homeremote.show.stop"

    private static let file: URL = {
        let f = FileManager.default
        let home = f.containerURL(forSecurityApplicationGroupIdentifier: "group.com.qwerno.homeremote") ?? f.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return home.appendingPathComponent("show.json")
    }()

    static func read() -> ShowState {
        guard let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(ShowState.self, from: d) else { return ShowState() }
        return s
    }

    /// Says how it is now; `tell`: the app hears it at once.
    func write(tell: Bool = true) {
        var s = self
        s.at = Date()
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        if tell { Self.say(Self.changed) }
    }

    /// The app asks the piece that sends the screen to stop.
    static func askToStop() { say(stop) }

    private static func say(_ word: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(word as CFString), nil, nil, true)
    }

    /// Hears the other side's words for as long as it's kept.
    final class Ear {
        private let word: String, heard: () -> Void

        /// `heard` is called on the main thread.
        init(stop: Bool, _ heard: @escaping () -> Void) {
            word = stop ? ShowState.stop : ShowState.changed
            self.heard = heard
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(), { _, me, _, _, _ in
                guard let me else { return }
                let ear = Unmanaged<Ear>.fromOpaque(me).takeUnretainedValue()
                DispatchQueue.main.async { ear.heard() }
            }, word as CFString, nil, .deliverImmediately)
        }

        deinit {
            CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(), CFNotificationName(word as CFString), nil)
        }
    }
}
