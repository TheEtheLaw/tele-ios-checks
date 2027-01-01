import SwiftUI

/// A TV that's only in the app, for anyone without a TV that runs Tele: it takes the remote's keys, typing and what's sent to
/// it, plays made-up films (their pictures are drawings), and says what's on as a real one does. Everything stays here.
@MainActor
final class DemoTv {
    struct Film {
        let name, picture: String
        let minutes: Int64
        /// How far in he is, in percent (nil: not begun).
        var done: Int?

        var length: Int64 { minutes * 60_000 }
        var begun: Int64 { length * Int64(done ?? 0) / 100 }
    }

    nonisolated static let films = zip(Demo.films, [
        ("orchard", 124, 34), ("radio", 48, 62), ("lanterns", 112, nil), ("ferry", 131, nil), ("orbit", 97, nil), ("harbor", 88, nil), ("rain", 105, nil), ("postcards", 93, nil)
    ] as [(String, Int64, Int?)]).map { Film(name: $0, picture: $1.0, minutes: $1.1, done: $1.2) }

    private enum Page: Equatable {
        /// Its home page, with nothing playing.
        case home
        /// Its home page, a film (or with -1, its search) lit up.
        case pick(Int)
        case search, settings
        case play(Int)
        /// A link sent to it, by its title.
        case link(String)
    }

    private(set) var on = true, volume = 35, muted = false
    private var page = Page.play(0), before = Page.home
    private var typed = ""
    private var paused = false
    /// Where the film was at a moment.
    private var at = DemoTv.films[0].begun, since = HomeModel.clock

    private weak var remote: RemoteModel?
    private var repeating: Task<Void, Never>?
    /// What was sent to it up to here has been shown.
    private var seen = Date().addingTimeInterval(-300)

    init(_ remote: RemoteModel) {
        self.remote = remote
        look()
    }

    // MARK: - What it says

    /// What's on, as a TV says it. What isn't a film is a page of its own ("page"): its words, and maybe a picture.
    var now: Now {
        var n = Now()
        n.known = true
        n.heard = HomeModel.clock
        n.asleep = !on
        guard on else { return n }
        func page(_ title: String, _ line: String, _ art: String? = nil) {
            n.what = "page"
            n.title = title
            n.line = line
            n.art = art
            n.paused = true
        }
        switch self.page {
        case .home: break
        case .pick(-1): page("Search", "OK opens this iPhone’s keyboard")
        case .pick(let i): page(Self.films[i].name, "OK plays it on the demo TV", Self.films[i].picture)
        case .search:
            let i = Self.find(typed)
            page(typed.isEmpty ? "Search" : typed, i.map { "Enter plays \(Self.films[$0].name)" } ?? (typed.isEmpty ? "What you type shows here" : "Nothing by that name"), i.map { Self.films[$0].picture })
        case .settings: page("Quick settings", "Back closes them")
        case .link(let s): page(s, "From your iPhone")
        case .play(let i):
            n.what = "film"
            n.title = Self.films[i].name
            n.art = Self.films[i].picture
            n.length = Self.films[i].length
            n.at = place
            n.paused = paused
            n.seek = true
        }
        return n
    }

    /// What it has to pick from.
    nonisolated static var shelf: Shelf {
        let all = films.map { f in
            Shelf.Item(id: f.picture, title: f.name, line: f.done == nil ? "" : words(f), done: f.done, art: f.picture, why: Demo.why[f.name] ?? "")
        }
        return Shelf(rows: [.init(name: "Continue watching", wide: true, items: all.filter { $0.done != nil }), .init(name: "For you", wide: false, items: all.filter { $0.done == nil })])
    }

    nonisolated private static func words(_ f: Film) -> String {
        let left = Now.left(f.length - f.begun)
        if f.picture == "radio" { return "Episode 4, \(left)" }
        return left.prefix(1).uppercased() + left.dropFirst()
    }

    private static func find(_ words: String) -> Int? {
        let w = words.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return w.isEmpty ? nil : films.firstIndex { $0.name.lowercased().contains(w) }
    }

    /// Where the film is now, in ms.
    private var place: Int64 {
        guard case .play(let i) = page else { return 0 }
        return min(Self.films[i].length, paused ? at : at + Int64((HomeModel.clock - since) * 1000))
    }

    // MARK: - What it does

    private func play(_ i: Int) {
        page = .play(i)
        move(to: Self.films[i].begun)
        paused = false
    }

    private func move(to ms: Int64) {
        guard case .play(let i) = page else { return }
        at = max(0, min(Self.films[i].length, ms))
        since = HomeModel.clock
    }

    func seek(_ ms: Int64) { move(to: ms) }

    /// What each made-up film is: its year, its kind, its marks out of ten and what happens in it. The radio's is a show.
    nonisolated private static let about = [
        ("2023", "Drama", "7.9", "Two sisters inherit an orchard that has never been picked, and one summer to find out why their grandmother wanted it left alone."),
        ("2021", "Mystery", "8.1", "A night host on a small coast radio station starts getting calls from a boat that went down before he was born."),
        ("2024", "Drama", "7.8", "Every autumn a village lets nine lanterns go over the lake. This year only eight come down, and Mara rows out to find the last one."),
        ("2021", "Adventure", "7.4", "The winter’s last boat leaves with a crew of three, forty letters, and a passenger who isn’t on the list."),
        ("2020", "Sci-fi", "7.1", "On the one street of a town that circles Saturn, a mail carrier finds a letter addressed to tomorrow."),
        ("2019", "Family", "7.6", "A boy folds a boat a day for a year. On the first day of spring the harbor is full of them, and one has a light on."),
        ("2022", "Documentary", "7.7", "A mapmaker walks a valley where it has rained for ninety days, and draws where the water wants to go."),
        ("2018", "Comedy", "7.2", "Three friends mail each other the vacation they never took. Then somebody writes back.")
    ]
    nonisolated private static let seasons = [["First Light", "The Wrong Frequency", "Salt on the Dial", "The Second Voice", "Letters from the Buoy", "Slack Water"],
                                              ["Signal Fire", "The Weather Desk", "Ninety Fathoms", "Low Tide"]]
    nonisolated private static let show = 1

    nonisolated private static func item(_ i: Int) -> Finds.Item {
        .init(id: "t:\(films[i].picture)\(i == show ? ":series" : ":movie")", title: films[i].name, line: about[i].0, art: films[i].picture)
    }

    /// Its own search: the made-up films by their names, their kinds and what happens in them.
    nonisolated static func find(_ words: String, _ part: String) -> Finds {
        guard part == "titles" else { return Finds() }
        let w = words.lowercased(), all = films.indices.filter { "\(films[$0].name) \(about[$0].1) \(about[$0].3)".lowercased().contains(w) }
        return Finds(rows: [Finds.Row(name: "Movies", kind: .poster, items: all.filter { $0 != show }.map(item)), Finds.Row(name: "Shows", kind: .poster, items: all.filter { $0 == show }.map(item))]
            .filter { !$0.items.isEmpty })
    }

    /// A made-up film's page, or the show's.
    nonisolated static func title(_ id: String, season: Int) throws -> TitleInfo {
        let name = id.split(separator: ":").dropFirst().first.map(String.init) ?? id
        guard let i = films.firstIndex(where: { $0.picture == name }) else { throw LinkError.refused(status: 404, why: "gone") }
        let f = films[i], left = Now.left(f.length - f.begun)
        func other(_ x: Finds.Item) -> [String: Any] { ["id": x.id, "title": x.title, "line": x.line, "art": x.art ?? ""] }
        var o: [String: Any] = ["id": item(i).id, "title": f.name, "about": about[i].3, "rating": about[i].2, "art": f.picture,
                                "facts": [about[i].0, i == show ? "\(seasons.count) seasons" : "\(f.minutes / 60) h \(f.minutes % 60) min", about[i].1],
                                "like": (1..<films.count).map { other(item((i + $0) % films.count)) }]
        if i != show {
            if let d = f.done {
                o["done"] = d
                o["left"] = left
            }
        } else {
            let s = seasons.indices.contains(season - 1) ? season : 1
            o["seasons"] = Array(1...seasons.count)
            o["season"] = s
            o["up"] = ["season": 1, "episode": 4]
            o["episodes"] = seasons[s - 1].enumerated().map { k, t -> [String: Any] in
                let e = k + 1, on = s == 1 && e == 4
                var x: [String: Any] = ["episode": e, "title": t, "line": on ? left : "\(44 + (e * 5 + s) % 9) min", "art": films[(e + s * 3) % films.count].picture, "seen": s == 1 && e < 4]
                if on { x["done"] = f.done }
                return x
            }
        }
        guard let t = TitleInfo(o) else { throw LinkError.odd("not a title") }
        return t
    }

    /// Something from its shelf, its search or a title's page.
    func go(_ id: String) {
        let w = id.split(separator: ":").map(String.init), name = w.count > 1 ? w[1] : id
        guard let i = Self.films.firstIndex(where: { $0.picture == name }) else { return }
        on = true
        play(i)
        remote?.demoChanged()
    }

    /// Shows what was sent to it, if there's something new (the Share sheet leaves it in what's kept).
    func look() {
        guard let s = Store.shared.read().demo, s.at > seen else { return }
        seen = s.at
        on = true
        if let i = Self.films.firstIndex(where: { $0.name == s.name }) {
            play(i)
        } else if s.link {
            page = .link(s.name)
        } else {
            typed = s.name.trimmingCharacters(in: CharacterSet(charactersIn: "“”"))
            page = .search
        }
        remote?.demoChanged()
    }

    /// Typed on the iPhone.
    func type(_ s: String) {
        if page != .search { page = .search }
        typed = s
        remote?.demoChanged()
    }

    func press(_ key: Int, _ how: Atv.Press) {
        repeating?.cancel()
        if how != .end { act(key) }
        if how == .start, (Key.up...Key.right).contains(key) { // held: it goes on and on
            repeating = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 260_000_000)
                    if !Task.isCancelled { self?.act(key) }
                }
            }
        }
    }

    private func act(_ key: Int) {
        defer { remote?.demoChanged() }
        if key == Key.power {
            if on, !paused {
                at = place
                paused = true // it waits while the TV's off
            }
            on.toggle()
            return
        }
        guard on else { return }
        switch key {
        case Key.volumeUp, Key.volumeDown:
            muted = false
            volume = min(100, max(0, volume + (key == Key.volumeUp ? 1 : -1)))
        case Key.mute:
            muted.toggle()
        case Key.home:
            page = .home
        case Key.settings:
            if page == .settings { page = before } else {
                hold()
                before = page
                page = .settings
            }
        case Key.back:
            switch page {
            case .play(let i): page = .pick(i)
            case .settings: page = before
            default: page = .home
            }
        default:
            move(key)
        }
    }

    /// The film waits where it is.
    private func hold() {
        guard case .play = page, !paused else { return }
        at = place
        paused = true
    }

    private func move(_ key: Int) {
        switch page {
        case .home:
            if (Key.up...Key.ok).contains(key) { page = .pick(0) }
        case .pick(let i):
            switch key {
            case Key.left: page = .pick(max(-1, i - 1))
            case Key.right: page = .pick(min(Self.films.count - 1, i + 1))
            case Key.ok, Key.playPause:
                if i >= 0 { play(i) } else { remote?.openTyping("", "Search") }
            default: break
            }
        case .search:
            if key == Key.enter || key == Key.ok, let i = Self.find(typed) { play(i) }
        case .play:
            switch key {
            case Key.ok, Key.playPause:
                if paused { since = HomeModel.clock } else { at = place }
                paused.toggle()
            case Key.left, Key.rewind: move(to: place - 15_000)
            case Key.right, Key.forward: move(to: place + 15_000)
            default: break
            }
        case .settings, .link:
            break
        }
    }
}
