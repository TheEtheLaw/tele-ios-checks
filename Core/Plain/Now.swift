import Foundation

/// What a TV says is on it (its app from 4.66 on), and where it is by now.
struct Now: Equatable, Sendable {
    /// The TV says what's on; false: it's from before it could, or hasn't answered yet.
    var known = false
    /// The TV's screen is off.
    var asleep = false
    var what = "none", title = "", line = ""
    /// Its picture's number, to ask the TV for it; `sign`: a channel's logo, not a picture.
    var art: String?
    var sign = false
    /// Where it is and how long it is, in ms (0: not known, or live).
    var at: Int64 = 0, length: Int64 = 0
    var paused = false
    /// The TV can move it to another place.
    var seek = false
    /// When it was said, in seconds on the caller's clock.
    var heard = 0.0

    init() {}

    init(_ r: [String: Any], clock: Double) {
        func number(_ k: String) -> Int64 { (r[k] as? NSNumber)?.int64Value ?? 0 }
        known = true
        heard = clock
        asleep = r["asleep"] as? Bool ?? false
        what = r["what"] as? String ?? "none"
        title = r["title"] as? String ?? ""
        line = r["line"] as? String ?? ""
        art = (r["art"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        sign = r["logo"] as? Bool ?? false
        at = number("at")
        length = number("length")
        paused = r["paused"] as? Bool ?? false
        seek = r["seek"] as? Bool ?? false
    }

    /// Something's on.
    var on: Bool { known && what != "none" && !title.isEmpty }
    var live: Bool { what == "live" }
    /// It has a place to show, and maybe to move.
    var hasPlace: Bool { on && !live && length > 0 }

    /// Where it is now: it went on since the TV said.
    func at(_ clock: Double) -> Int64 {
        if paused || length <= 0 { return at }
        return max(0, min(length, at + Int64((clock - heard) * 1000)))
    }

    /// The line under its name: "Season 2, episode 3, 18 min left", "1 h 22 min left", a channel's name.
    func words(at place: Int64) -> String {
        let left = live || length <= 0 ? "" : Now.left(length - place)
        if line.isEmpty { return left.prefix(1).uppercased() + left.dropFirst() }
        return left.isEmpty ? line : "\(line), \(left)"
    }

    /// "1 h 22 min left", as the TV writes it on its cards too.
    static func left(_ ms: Int64) -> String {
        let m = Int((Double(ms) / 60_000).rounded())
        if m < 1 { return "under a minute left" }
        return (m >= 60 ? "\(m / 60) h" + (m % 60 > 0 ? " \(m % 60) min" : "") : "\(m) min") + " left"
    }
}

/// What a TV has to pick from: what he can go on with there, and its picks for him.
struct Shelf: Equatable, Sendable {
    struct Item: Equatable, Identifiable, Sendable {
        let id, title, line: String
        /// How far he is in it, in percent.
        let done: Int?
        let art: String?
        /// Why it's among the TV's picks ("New to stream"), as the TV has it over the name.
        var why = ""
    }

    struct Row: Equatable, Identifiable, Sendable {
        let name: String
        /// Wide pictures; if not, tall ones.
        let wide: Bool
        let items: [Item]
        var id: String { name }
    }

    var rows = [Row]()

    init(rows: [Row] = []) { self.rows = rows }

    init(_ r: [String: Any]) {
        for x in r["rows"] as? [[String: Any]] ?? [] {
            let items = (x["items"] as? [[String: Any]] ?? []).compactMap { i -> Item? in
                guard let id = i["id"] as? String, !id.isEmpty, let title = i["title"] as? String, !title.isEmpty else { return nil }
                return Item(id: id, title: title, line: i["line"] as? String ?? "", done: (i["done"] as? NSNumber)?.intValue,
                            art: (i["art"] as? String).flatMap { $0.isEmpty ? nil : $0 }, why: i["why"] as? String ?? "")
            }
            if !items.isEmpty { rows.append(Row(name: x["name"] as? String ?? "", wide: x["kind"] as? String == "wide", items: items)) }
        }
    }
}

/// The app that's up on a TV, by the names people know them by.
enum Front {
    private static let names = [
        "com.netflix.ninja": "Netflix", "com.google.android.youtube.tv": "YouTube", "com.google.android.youtube.tvunplugged": "YouTube TV",
        "com.amazon.amazonvideo.livingroom": "Prime Video", "com.disney.disneyplus": "Disney+", "com.hulu.livingroomplus": "Hulu", "com.wbd.stream": "HBO Max",
        "com.apple.atve.androidtv.appletv": "Apple TV", "com.plexapp.android": "Plex", "org.xbmc.kodi": "Kodi", "com.spotify.tv.android": "Spotify",
        "com.peacocktv.peacockandroid": "Peacock", "com.cbs.ott": "Paramount+", "com.espn.score_center": "ESPN", "tv.twitch.android.app": "Twitch",
        "com.tubitv": "Tubi", "tv.pluto.android": "Pluto TV", "ar.tvplayer.tv": "TiviMate", "com.stremio.one": "Stremio", "org.videolan.vlc": "VLC",
        "com.crunchyroll.crunchyroid": "Crunchyroll", "com.fubo.firetv.screen": "Fubo", "com.sling": "Sling", "com.android.vending": "Google Play"
    ]

    /// Its name, when it's one people know.
    static func name(_ app: String) -> String? { names[app] }

    /// The TV's own pages: the TV app's, and the ones Android TV brings.
    static func isHome(_ app: String) -> Bool {
        app.isEmpty || app.hasPrefix("com.ethan.") || app.hasSuffix("launcherx") || app.hasSuffix("tvlauncher") || app == "android"
    }
}
