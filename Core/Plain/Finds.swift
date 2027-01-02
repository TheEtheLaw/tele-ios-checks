import Foundation

/// What a TV's own search finds for this iPhone (its app from 4.69 on): rows of films, shows, videos and channels.
struct Finds: Equatable, Sendable {
    enum Kind: String, Sendable { case poster, video, channel }

    struct Item: Equatable, Identifiable, Sendable {
        /// The TV's own word for it ("t:tmm603:movie", "v:...", "l:...").
        let id: String
        let title, line: String
        let art: String?
        /// A video's length ("14:02"); how much is left of what's on a channel.
        var length = "", left = ""
        /// A video's channel, when `line` begins with it: the line in two, where there's room.
        var by = ""
        var live = false
        var done: Int?

        var isShow: Bool { id.hasSuffix(":series") }
        var isMovie: Bool { id.hasSuffix(":movie") }
    }

    struct Row: Equatable, Identifiable, Sendable {
        let name: String
        let kind: Kind
        var items: [Item]
        /// How many there are with these, when the TV has more after them (a TV's app from 4.85 on; 0: these are all).
        var next = 0
        var id: String { "\(kind.rawValue) \(name)" }
    }

    var rows = [Row]()
    /// Where it looks didn't answer the TV.
    var down = false

    init(rows: [Row] = []) { self.rows = rows }

    init(_ r: [String: Any]) {
        down = r["down"] as? Bool ?? false
        for x in r["rows"] as? [[String: Any]] ?? [] {
            guard let k = Kind(rawValue: x["kind"] as? String ?? "") else { continue }
            let items = (x["items"] as? [[String: Any]] ?? []).compactMap(Self.item)
            if !items.isEmpty { rows.append(Row(name: x["name"] as? String ?? "", kind: k, items: items, next: (x["next"] as? NSNumber)?.intValue ?? 0)) }
        }
    }

    static func item(_ i: [String: Any]) -> Item? {
        guard let id = i["id"] as? String, !id.isEmpty, let title = i["title"] as? String, !title.isEmpty else { return nil }
        return Item(id: id, title: title, line: i["line"] as? String ?? "", art: Self.text(i["art"]), length: i["length"] as? String ?? "", left: i["left"] as? String ?? "",
                    by: i["by"] as? String ?? "", live: i["live"] as? Bool ?? false, done: (i["done"] as? NSNumber)?.intValue)
    }

    static func text(_ x: Any?) -> String? { (x as? String).flatMap { $0.isEmpty ? nil : $0 } }

    /// Words that are a link: they go to the TV as they are, and aren't looked for.
    static func isLink(_ s: String) -> Bool {
        s.range(of: #"^(?:(?:https?://|www\.)\S+.*|[a-z0-9-]+(?:\.[a-z0-9-]+)+/\S*)$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// A film's or a show's page, as the TV knows it.
struct TitleInfo: Equatable, Sendable {
    struct Episode: Equatable, Identifiable, Sendable {
        let number: Int
        let title, line: String
        let art: String?
        let done: Int?
        let seen: Bool
        /// Not out yet.
        let later: Bool
        var id: Int { number }
    }

    /// Where he's up to in a show; `fresh`: he hasn't begun it.
    struct Up: Equatable, Sendable {
        let season, episode: Int
        let fresh: Bool
    }

    let id, title, about, rating: String
    let facts: [String]
    let art: String?
    let done: Int?
    let left: String
    let seasons: [Int]
    let season: Int
    let episodes: [Episode]
    let up: Up?
    let like: [Finds.Item]

    var isShow: Bool { id.hasSuffix(":series") }

    init?(_ r: [String: Any]) {
        guard let id = Finds.text(r["id"]), let title = Finds.text(r["title"]) else { return nil }
        func int(_ x: Any?) -> Int? { (x as? NSNumber)?.intValue }
        self.id = id
        self.title = title
        about = r["about"] as? String ?? ""
        rating = r["rating"] as? String ?? ""
        facts = r["facts"] as? [String] ?? []
        art = Finds.text(r["art"])
        done = int(r["done"])
        left = r["left"] as? String ?? ""
        seasons = (r["seasons"] as? [Any] ?? []).compactMap { int($0) }
        season = int(r["season"]) ?? 0
        episodes = (r["episodes"] as? [[String: Any]] ?? []).compactMap { e in
            int(e["episode"]).map {
                Episode(number: $0, title: Finds.text(e["title"]) ?? "Episode \($0)", line: e["line"] as? String ?? "", art: Finds.text(e["art"]), done: int(e["done"]),
                        seen: e["seen"] as? Bool ?? false, later: e["later"] as? Bool ?? false)
            }
        }
        up = (r["up"] as? [String: Any]).flatMap { u in
            guard let s = int(u["season"]), let e = int(u["episode"]) else { return nil }
            return Up(season: s, episode: e, fresh: u["fresh"] as? Bool ?? false)
        }
        like = (r["like"] as? [[String: Any]] ?? []).compactMap(Finds.item)
    }

    /// What the TV is asked to play: this title, or an episode of it ("p:tt0903747:series:2:3").
    static func play(_ id: String, season: Int? = nil, episode: Int? = nil) -> String {
        let bare = id.drop { $0 != ":" }
        return "p\(bare)" + (season.map { ":\($0)" } ?? "") + (episode.map { ":\($0)" } ?? "")
    }

    /// The link that says the same to a TV that only takes links (a Samsung TV): IMDb's page of the title, or the video's.
    static func link(_ play: String) -> String? {
        let w = play.split(separator: ":").map(String.init)
        guard w.count > 1 else { return nil }
        if w[0] == "v" { return "https://www.youtube.com/watch?v=\(w[1])" }
        return w[0] == "p" && w[1].hasPrefix("tt") ? "https://www.imdb.com/title/\(w[1])/" : nil
    }
}
