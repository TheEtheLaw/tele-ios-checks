import Foundation

/// Whose place on the street is which (the pictures: `StreetArt`): each TV has one of its own, by what it is, or as he picked it.
/// The Android app's Street has the same words and the same order.
enum Places {
    static let names = ["House", "Movie theater", "Tent", "Birdhouse", "Modern house", "Lighthouse"]
    static let count = names.count
    static let house = 0, cinema = 1, tent = 2, birdhouse = 3, modern = 4, lighthouse = 5

    private static let words: [(Int, [String])] = [
        (tent, ["portable", "nebula", "capsule", "mogo", "yard", "backyard", "garden", "patio", "camp", "camper"]),
        (cinema, ["projector", "xgimi", "horizon", "theater", "theatre", "cinema", "epson", "benq", "optoma", "beamer"]),
        (birdhouse, ["stick", "chromecast", "google tv", "streamer", "dongle", "onn", "bird"]),
        (modern, ["samsung", "frame", "lg", "sony", "bravia", "tcl", "hisense", "philips", "panasonic", "vizio", "television"]),
        (lighthouse, ["lighthouse", "beach", "coast"]),
        (house, ["shield", "box", "living", "house"])
    ]

    /// The place that goes with a TV, by what it says it is and by its name (nil: nothing tells).
    static func guess(kind: String, name: String, sendOnly: Bool) -> Int? {
        var s = " "
        for c in "\(kind) \(name)".lowercased().unicodeScalars {
            if c >= "a" && c <= "z" || c >= "0" && c <= "9" { s.unicodeScalars.append(c) } else if !s.hasSuffix(" ") { s += " " }
        }
        if !s.hasSuffix(" ") { s += " " }
        for (place, all) in words {
            if all.contains(where: { s.contains(" \($0) ") }) { return place }
            if place == modern, sendOnly { return place }
        }
        return nil
    }

    /// A place for each: the one he picked, else the one that goes with it, else one that's free, so that no two look alike while
    /// there's a free one.
    static func of(_ tvs: [Tv]) -> [String: Int] {
        let all = tvs.sorted { $0.id < $1.id }
        var out = [String: Int](), taken = Set<Int>()
        for t in all { if let p = t.place, p >= 0, p < count { out[t.id] = p; taken.insert(p) } }
        for t in all where out[t.id] == nil {
            if let p = guess(kind: t.kind ?? "", name: t.name, sendOnly: t.sendOnly), taken.insert(p).inserted { out[t.id] = p }
        }
        for t in all where out[t.id] == nil {
            let p = free(taken) ?? (t.id.utf8.reduce(0) { $0 + Int($1) }) % count
            out[t.id] = p
            taken.insert(p)
        }
        return out
    }

    /// For TVs that aren't his yet: what goes with each if that's free, else any that is.
    static func next(_ his: [String: Int], _ found: [(id: String, name: String)]) -> [String: Int] {
        var out = [String: Int](), taken = Set(his.values)
        for f in found {
            var p = guess(kind: "", name: f.name, sendOnly: false)
            if p == nil || taken.contains(p!) { p = free(taken) }
            let q = p ?? (f.id.utf8.reduce(0) { $0 + Int($1) }) % count
            out[f.id] = q
            taken.insert(q)
        }
        return out
    }

    private static func free(_ taken: Set<Int>) -> Int? { [house, modern, cinema, tent, birdhouse, lighthouse].first { !taken.contains($0) } }
}
