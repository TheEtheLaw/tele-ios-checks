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
            Shelf.Item(id: f.picture, title: f.name, line: f.done == nil ? "" : words(f), done: f.done, art: f.picture)
        }
        return Shelf(rows: [.init(name: "Keep watching", wide: true, items: all.filter { $0.done != nil }), .init(name: "Tonight", wide: false, items: all.filter { $0.done == nil })])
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

    /// Something from its shelf.
    func go(_ id: String) {
        guard let i = Self.films.firstIndex(where: { $0.picture == id }) else { return }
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
