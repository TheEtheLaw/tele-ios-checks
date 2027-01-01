import Foundation

/// What changed between what the TV's text field holds and what's in the typing box: how many times Delete takes letters
/// off the end, then what to add. The TV adds what it's sent at its cursor (the end, as the iPhone types), so only this
/// goes, never the whole word again.
struct TypeDiff: Equatable {
    let deletes: Int
    let insert: String

    init(from had: String, to want: String) {
        let a = Array(had), b = Array(want)
        var same = 0
        while same < a.count, same < b.count, a[same] == b[same], a[same].unicodeScalars.elementsEqual(b[same].unicodeScalars) { same += 1 }
        deletes = a[same...].reduce(0) { $0 + TypeDiff.presses($1) }
        insert = String(b[same...])
    }

    var isNothing: Bool { deletes == 0 && insert.isEmpty }

    /// What's left of a text after this many Deletes; nil: it hasn't that many.
    static func without(_ s: String, _ deletes: Int) -> String? {
        var left = Array(s), n = deletes
        while n > 0 {
            guard let c = left.popLast() else { return nil }
            n -= presses(c)
            if n < 0 { // part of a letter made of several marks
                left.append(Character(String(String.UnicodeScalarView(c.unicodeScalars.dropLast(presses(c) + n)))))
                n = 0
            }
        }
        return String(left)
    }

    /// How many Deletes take one letter off on Android: an emoji goes whole, however it's made up; any other letter goes one
    /// mark at a time (a Persian letter with a vowel sign takes two).
    private static func presses(_ c: Character) -> Int {
        let s = c.unicodeScalars
        guard s.count > 1 else { return 1 }
        let emoji = s.contains { $0.value == 0x200d || $0.value == 0xfe0f || $0.value == 0x20e3 || (0x1f1e6...0x1f1ff).contains($0.value)
            || (0x1f3fb...0x1f3ff).contains($0.value) || ($0.properties.isEmojiPresentation) }
        return emoji ? 1 : s.count
    }
}

/// What the iPhone's keyboard makes of plain marks as they're typed (curly quotes, a long dash, one-letter dots), as they
/// were typed: a TV's search and passwords want those.
enum Straight {
    static func text(_ s: String) -> String {
        var o = ""
        for c in s {
            switch c {
            case "\u{2018}", "\u{2019}": o += "'"
            case "\u{201C}", "\u{201D}": o += "\""
            case "\u{2013}": o += "-"
            case "\u{2014}": o += "--"
            case "\u{2026}": o += "..."
            default: o.append(c)
            }
        }
        return o
    }
}
