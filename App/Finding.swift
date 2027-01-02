import SwiftUI

/// Search on this iPhone: what a TV of his finds as he types, by kind, and the titles' pages he opened from it. The TV looks it all
/// up; its screen stays as it is until something is played.
@MainActor
final class Finding: ObservableObject {
    enum Kind: Int, CaseIterable, Identifiable {
        case all, movies, shows, tube, live

        var id: Int { rawValue }
        var name: String { ["All", "Movies", "Shows", "Tube", "Live TV"][rawValue] }
        /// The parts of the TV's search it shows ("+": that part is all that's searched).
        var parts: [String] { [["titles", "live", "tube"], ["titles"], ["titles"], ["tube+"], ["live+"]][rawValue] }
    }

    /// What a part of the search came back with, and which TV said so (nil: none of his can look things up for a phone).
    struct Got: Equatable {
        let tv: Tv
        var finds: Finds?
        let away: Bool
    }

    @Published var typed = "" { didSet { if typed != oldValue { changed() } } }
    /// Going over to Tube (or to All, which has it) with the words there already is a search, as pressing Search is: one, not one a letter.
    @Published var kind = Kind.all {
        didSet {
            guard kind != oldValue else { return }
            if kind == .tube || kind == .all { searched = trimmed }
            ask()
        }
    }
    /// The words looked for (""; none yet), and what each part found. `old`: what's shown is still the last words'.
    @Published private(set) var words = ""
    @Published private(set) var got = [String: Got]()
    @Published private(set) var old = false
    /// Counts the parts that came in (not what comes after them in a row).
    @Published private(set) var came = 0
    /// The titles' pages open, the last on top.
    @Published private(set) var titles = [TitleModel]()

    weak var home: HomeModel?
    /// The words he pressed Search for: only those are looked for on Tube (YouTube counts how often it's asked).
    @Published private(set) var searched = ""
    private var cant = Set<String>(), asked = Set<String>(), nexting = Set<String>()
    private var wait: Task<Void, Never>?

    var trimmed: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isLink: Bool { Finds.isLink(trimmed) }
    /// A TV of his may be able to look things up (a Samsung TV can't; one with an older Tele said it can't). If none can, what he types
    /// is sent as it is, by Enter too.
    var able: Bool { (home?.tvs ?? []).contains { !$0.sendOnly && !cant.contains($0.id) } }
    /// Everything asked for came back.
    var done: Bool { !words.isEmpty && !old && kind.parts.allSatisfy { got[$0] != nil || waits($0) } }

    /// Tube, for words he hasn't pressed Search for yet.
    func waits(_ part: String) -> Bool { part.hasPrefix("tube") && words != searched }

    private func changed() {
        wait?.cancel()
        if !trimmed.isEmpty { home?.answer = nil } // it was to the last words
        guard !trimmed.isEmpty, !isLink else {
            words = ""
            got = [:]
            old = false
            asked = []
            return
        }
        wait = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            if !Task.isCancelled { self?.look() }
        }
    }

    /// Looks for what's typed now. `now`: he pressed Search, so Tube is looked through too.
    func look(now: Bool = false) {
        wait?.cancel()
        let s = trimmed
        guard !s.isEmpty, !isLink else { return }
        if s != words {
            words = s
            old = true
            asked = []
            ask()
        }
        if now { searchTube() }
    }

    /// Search pressed (on the keyboard, or where Tube's rows go): Tube is looked through for these words too.
    func searchTube() {
        guard !words.isEmpty, words != searched else { return }
        searched = words
        ask()
    }

    /// Another TV is the one in use: looked for there.
    func again() {
        guard !words.isEmpty else { return }
        words = ""
        look()
    }

    /// A TV may have a newer app by now.
    func fresh() { cant = [] }

    private func ask() {
        guard !words.isEmpty, able else { return }
        for p in kind.parts where !waits(p) { ask(p) }
    }

    private func ask(_ part: String) {
        let w = words
        guard !w.isEmpty, w == trimmed, let use = home?.remote.tv, asked.insert(part).inserted else { return }
        let only = part.hasSuffix("+"), bare = part.replacingOccurrences(of: "+", with: "")
        Task {
            let g = await find(use, w, bare, only)
            guard w == words else { return }
            if old {
                old = false
                got = [:]
            }
            got[part] = g
            came += 1
        }
    }

    /// What comes after those a part has: Tube's videos go on for as long as the TV has more. Asked for as he nears the last of them; one
    /// that doesn't come, again a few times.
    func more(_ part: String, tries: Int = 0) {
        let w = words
        guard let g = got[part], let row = g.finds?.rows.first, row.next > 0, !old, nexting.insert(part).inserted else { return }
        let only = part.hasSuffix("+"), bare = part.replacingOccurrences(of: "+", with: "")
        Task {
            let f = try? await TvLink.call.find(g.tv.address, as: TvLink.signer(g.tv), w, in: bare, only: only, from: row.next)
            nexting.remove(part)
            guard w == words, !old, var now = got[part]?.finds, let r = now.rows.first, r.next == row.next else { return }
            guard let n = f?.rows.first else {
                if tries < 4 {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    if w == words { more(part, tries: tries + 1) }
                }
                return
            }
            let had = Set(r.items.map(\.id))
            now.rows[0].items += n.items.filter { !had.contains($0.id) }
            now.rows[0].next = n.next
            got[part]?.finds = now
        }
    }

    /// The TV in use looks, or, when it can't, another of his that can (its channels only from the one in use: they play there).
    private func find(_ use: Tv, _ words: String, _ part: String, _ only: Bool) async -> Got {
        if use.isDemo { return Got(tv: use, finds: DemoTv.find(words, part), away: false) }
        var lost: Tv?
        let others = part == "live" ? [] : (home?.tvs ?? []).filter { $0.id != use.id && !$0.isDemo && home?.answers[$0.id] != false }
        for t in [use] + others where !t.sendOnly && !cant.contains(t.id) {
            do {
                return Got(tv: t, finds: try await TvLink.call.find(t.address, as: TvLink.signer(t), words, in: part, only: only), away: false)
            } catch LinkError.refused(let status, _) {
                if status == 404 { cant.insert(t.id) }
            } catch { lost = lost ?? t }
        }
        return Got(tv: lost ?? use, finds: nil, away: lost != nil)
    }

    // MARK: - A title's page

    func open(_ i: Finds.Item, from tv: Tv) {
        let t = TitleModel(i, from: tv)
        titles.append(t)
        t.load()
    }

    func close() { if !titles.isEmpty { titles.removeLast() } }

    func closeAll() { titles = [] }
}

/// A title's page as it comes in.
@MainActor
final class TitleModel: ObservableObject {
    let item: Finds.Item
    let from: Tv
    @Published private(set) var page: TitleInfo?
    @Published private(set) var episodes = [TitleInfo.Episode]()
    @Published private(set) var season = 0
    /// Another season's episodes are on their way.
    @Published private(set) var busy = false
    @Published private(set) var why: String?

    init(_ item: Finds.Item, from: Tv) {
        self.item = item
        self.from = from
    }

    /// Its own id once the TV said ("tt..."), else the one it was picked by.
    var id: String { page?.id ?? item.id }

    func load(season s: Int = 0) {
        if s > 0 {
            guard s != season else { return }
            season = s
            busy = true
        }
        Task {
            do {
                let p: TitleInfo
                if from.isDemo { p = try DemoTv.title(item.id, season: s) } else { p = try await TvLink.call.title(from.address, as: TvLink.signer(from), item.id, season: s) }
                guard s == 0 || s == season else { return } // he went on to another
                if page == nil { page = p }
                season = p.season
                episodes = p.episodes
                why = nil
            } catch LinkError.refused {
                why = "Its page couldn’t be loaded."
            } catch { why = Words.why(error, from.name) }
            busy = false
        }
    }
}
