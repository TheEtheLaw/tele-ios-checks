import Foundation

/// Which picture each TV has: the device it is (`DevicePicture`), a place of its own on the street (`Street`), or as he picked it.
/// The Android app's Street has the same words and the same order.
enum Places {
    static let names = ["House", "Movie theater", "Tent", "Birdhouse", "Modern house", "Lighthouse", "Streaming box", "Projector", "Portable projector", "Streaming stick", "TV"]
    static let house = 0, cinema = 1, tent = 2, birdhouse = 3, modern = 4, lighthouse = 5
    /// The street's places are the first ones; the devices come after them, in the order of the places that go with them.
    static let count = 6, box = count
    /// To pick from: the devices first.
    static let order = Array(box..<names.count) + Array(0..<count)

    static func isDevice(_ place: Int) -> Bool { place >= box && place < names.count }

    /// The picture of the device itself that goes with a place of the street; the same place when there's none.
    private static func device(_ place: Int) -> Int { place <= modern ? box + place : place }

    /// What a TV says it is, in the order of the places that go with it.
    private static let kinds = ["box", "projector", "portable", "stick", "tv"]

    private static let words: [(Int, [String])] = [
        (tent, ["portable", "nebula", "capsule", "mogo", "yard", "backyard", "garden", "patio", "camp", "camper"]),
        (cinema, ["projector", "xgimi", "horizon", "theater", "theatre", "cinema", "epson", "benq", "optoma", "beamer"]),
        (birdhouse, ["stick", "chromecast", "google tv", "streamer", "dongle", "onn", "bird"]),
        (modern, ["samsung", "demo", "frame", "lg", "sony", "bravia", "tcl", "hisense", "philips", "panasonic", "vizio", "television"]),
        (lighthouse, ["lighthouse", "beach", "coast"]),
        (house, ["shield", "box", "living", "house"])
    ]

    /// The street's place that goes with a TV, by what it says it is and by its name (nil: nothing tells).
    static func guess(kind: String, name: String, sendOnly: Bool) -> Int? {
        if let k = kinds.firstIndex(of: kind) { return k }
        var s = " "
        for c in name.lowercased().unicodeScalars {
            if c >= "a" && c <= "z" || c >= "0" && c <= "9" { s.unicodeScalars.append(c) } else if !s.hasSuffix(" ") { s += " " }
        }
        if !s.hasSuffix(" ") { s += " " }
        for (place, all) in words {
            if all.contains(where: { s.contains(" \($0) ") }) { return place }
            if place == modern, sendOnly { return place }
        }
        return nil
    }

    /// A picture for each: the one he picked, else the device it is, else the street's place that goes with it, else one that's free
    /// there, so that no two look alike while there's a free one.
    static func of(_ tvs: [Tv]) -> [String: Int] {
        let all = tvs.sorted { $0.id < $1.id }
        var out = [String: Int](), taken = Set<Int>()
        for t in all { if let p = t.place, names.indices.contains(p) { out[t.id] = p; taken.insert(p) } }
        for street in [false, true] {
            for t in all where out[t.id] == nil {
                guard let g = guess(kind: t.kind ?? "", name: t.name, sendOnly: t.sendOnly) else { continue }
                let p = street ? g : device(g)
                if taken.insert(p).inserted { out[t.id] = p }
            }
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
            let g = guess(kind: "", name: f.name, sendOnly: false)
            let q = g.flatMap { [device($0), $0].first { !taken.contains($0) } } ?? free(taken) ?? (f.id.utf8.reduce(0) { $0 + Int($1) }) % count
            out[f.id] = q
            taken.insert(q)
        }
        return out
    }

    private static func free(_ taken: Set<Int>) -> Int? { [house, modern, cinema, tent, birdhouse, lighthouse].first { !taken.contains($0) } }
}
