import SwiftUI

/// A drawing's path as SVG writes it ("M12 4l6 6", with arcs), as SwiftUI's own: Tele's icons and its rooftop are kept this
/// way, the same words as in its Android app.
enum Svg {
    static func path(_ d: String) -> Path {
        var p = Path(), r = Reader(Array(d.utf8))
        var x = 0.0, y = 0.0, x0 = 0.0, y0 = 0.0, cx = 0.0, cy = 0.0 // where it is, where this piece began, the last curve's handle
        var cmd = UInt8(0), last = UInt8(0)
        func at(_ a: Double, _ b: Double) -> CGPoint { CGPoint(x: a, y: b) }
        while let ch = r.next {
            if isLetter(ch) {
                cmd = ch
                r.i += 1
            } else if cmd == UInt8(ascii: "M") {
                cmd = UInt8(ascii: "L")
            } else if cmd == UInt8(ascii: "m") {
                cmd = UInt8(ascii: "l")
            }
            let relative = cmd >= 97, upper = relative ? cmd - 32 : cmd
            let ox = relative ? x : 0, oy = relative ? y : 0
            switch Character(UnicodeScalar(upper)) {
            case "M":
                x = ox + r.number()
                y = oy + r.number()
                (x0, y0) = (x, y)
                p.move(to: at(x, y))
            case "L":
                x = ox + r.number()
                y = oy + r.number()
                p.addLine(to: at(x, y))
            case "H":
                x = ox + r.number()
                p.addLine(to: at(x, y))
            case "V":
                y = oy + r.number()
                p.addLine(to: at(x, y))
            case "C", "S":
                var ax = x, ay = y
                if upper == UInt8(ascii: "C") {
                    ax = ox + r.number()
                    ay = oy + r.number()
                } else if last == UInt8(ascii: "C") || last == UInt8(ascii: "S") {
                    ax = 2 * x - cx
                    ay = 2 * y - cy
                }
                cx = ox + r.number()
                cy = oy + r.number()
                x = ox + r.number()
                y = oy + r.number()
                p.addCurve(to: at(x, y), control1: at(ax, ay), control2: at(cx, cy))
            case "A":
                let rx = r.number(), ry = r.number()
                _ = r.number() // how far it's turned: none of these are
                let large = r.flag(), sweep = r.flag(), ex = ox + r.number(), ey = oy + r.number()
                arc(&p, x, y, rx, ry, large, sweep, ex, ey)
                (x, y) = (ex, ey)
            case "Z":
                p.closeSubpath()
                (x, y) = (x0, y0)
            default:
                return p // not a path
            }
            last = upper
        }
        return p
    }

    private static func isLetter(_ c: UInt8) -> Bool { c >= 65 && c <= 90 || c >= 97 && c <= 122 }

    private struct Reader {
        let s: [UInt8]
        var i = 0

        init(_ s: [UInt8]) { self.s = s }

        /// The next character that isn't a space or a comma; nil: the end.
        var next: UInt8? {
            mutating get {
                while i < s.count, s[i] == 32 || s[i] == 44 || s[i] == 10 { i += 1 }
                return i < s.count ? s[i] : nil
            }
        }

        mutating func number() -> Double {
            _ = next
            let from = i
            if i < s.count, s[i] == 45 || s[i] == 43 { i += 1 }
            var dot = false
            while i < s.count {
                if s[i] == 46, !dot { dot = true } else if s[i] < 48 || s[i] > 57 { break }
                i += 1
            }
            return Double(String(decoding: s[from..<i], as: UTF8.self)) ?? 0
        }

        /// An arc's flags are single digits, and may stand together ("0 01-1").
        mutating func flag() -> Bool {
            guard let c = next else { return false }
            i += 1
            return c == 49
        }
    }

    /// An arc from (x, y) to (ex, ey) on an ellipse, as SVG means it, in curves of at most a quarter.
    private static func arc(_ p: inout Path, _ x: Double, _ y: Double, _ rx0: Double, _ ry0: Double, _ large: Bool, _ sweep: Bool, _ ex: Double, _ ey: Double) {
        guard rx0 != 0, ry0 != 0, x != ex || y != ey else { return p.addLine(to: CGPoint(x: ex, y: ey)) }
        var rx = abs(rx0), ry = abs(ry0)
        let mx = (x - ex) / 2, my = (y - ey) / 2, big = mx * mx / (rx * rx) + my * my / (ry * ry)
        if big > 1 {
            rx *= big.squareRoot()
            ry *= big.squareRoot()
        }
        let under = rx * rx * my * my + ry * ry * mx * mx
        let k = (large == sweep ? -1.0 : 1.0) * max(0, (rx * rx * ry * ry - under) / under).squareRoot()
        let qx = k * rx * my / ry, qy = -k * ry * mx / rx, cx = qx + (x + ex) / 2, cy = qy + (y + ey) / 2
        var a = atan2((my - qy) / ry, (mx - qx) / rx)
        var turn = atan2((-my - qy) / ry, (-mx - qx) / rx) - a
        if sweep && turn < 0 { turn += 2 * .pi }
        if !sweep && turn > 0 { turn -= 2 * .pi }
        let n = max(1, Int((abs(turn) / (.pi / 2) - 1e-6).rounded(.up))), step = turn / Double(n), h = 4 / 3 * tan(step / 4)
        for _ in 0..<n {
            let c1 = cos(a), s1 = sin(a), c2 = cos(a + step), s2 = sin(a + step)
            p.addCurve(to: CGPoint(x: cx + rx * c2, y: cy + ry * s2), control1: CGPoint(x: cx + rx * (c1 - h * s1), y: cy + ry * (s1 + h * c1)),
                       control2: CGPoint(x: cx + rx * (c2 + h * s2), y: cy + ry * (s2 - h * c2)))
            a += step
        }
    }
}

/// A path drawn on a grid (24 a side, for the icons), fitted to the place it gets.
struct Drawn: Shape {
    let path: Path
    var grid: CGFloat = 24

    func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) / grid
        return path.applying(CGAffineTransform(translationX: r.midX - grid / 2 * k, y: r.midY - grid / 2 * k).scaledBy(x: k, y: k))
    }
}

/// Tele's icons: lines two units wide with round ends on a 24-unit grid, and a few filled ones (what plays).
struct Glyph: View {
    nonisolated static let up = "up", down = "down", left = "left", right = "right", back = "back", home = "home", menu = "menu", power = "power", keyboard = "keyboard"
    nonisolated static let search = "search", check = "check", plus = "plus", minus = "minus", x = "x", tv = "tv", remote = "remote", grid = "grid"
    nonisolated static let volume = "vol", mute = "mute", play = "play", pause = "pause", rewind = "rew", forward = "fwd", alert = "alert", bird = "bird", edit = "edit", star = "star", send = "send", show = "show"

    private let name: String
    private let size, line: CGFloat

    init(_ name: String, _ size: CGFloat, _ line: CGFloat = 2) {
        self.name = name
        self.size = size
        self.line = line
    }

    var body: some View {
        ZStack {
            if let f = Self.filled[name] { Drawn(path: f).fill(style: FillStyle(eoFill: name == Self.bird)) }
            if let l = Self.lines[name] { Drawn(path: l).stroke(style: StrokeStyle(lineWidth: line * size / 24, lineCap: .round, lineJoin: .round)) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static let speaker = "M3 9.9v4.2c0 .5.4.9.9.9h2.4l3.9 3.4c.6.5 1.4.1 1.4-.7V6.3c0-.8-.8-1.2-1.4-.7L6.3 9H3.9c-.5 0-.9.4-.9.9Z"

    private static let lines: [String: Path] = [
        up: "M6 15l6-6 6 6", down: "M6 9l6 6 6-6", left: "M15 6l-6 6 6 6", right: "M9 6l6 6-6 6",
        back: "M20 12H4.5M11 5.5 4.5 12l6.5 6.5",
        home: "M3.5 11.2 12 4l8.5 7.2M5.8 9.6V19a1 1 0 0 0 1 1h10.4a1 1 0 0 0 1-1V9.6",
        menu: "M4 8h8.5M17.5 8H20M4 16h2.5M11.5 16H20M12.5 8a2.5 2.5 0 1 0 5 0a2.5 2.5 0 1 0 -5 0M6.5 16a2.5 2.5 0 1 0 5 0a2.5 2.5 0 1 0 -5 0",
        power: "M12 3.5v8.2M6.9 6.9a7.4 7.4 0 1 0 10.2 0",
        keyboard: "M5.2 6h13.6a2.6 2.6 0 0 1 2.6 2.6v6.8a2.6 2.6 0 0 1-2.6 2.6H5.2a2.6 2.6 0 0 1-2.6-2.6V8.6A2.6 2.6 0 0 1 5.2 6Z"
            + "M6.4 9.9h.01M9.2 9.9h.01M12 9.9h.01M14.8 9.9h.01M17.6 9.9h.01M8.4 14.2h7.2",
        search: "M4.4 10.6a6.2 6.2 0 1 0 12.4 0a6.2 6.2 0 1 0 -12.4 0M15.3 15.3l5 5",
        check: "M5 12.6l4.6 4.6L19 7.4", plus: "M12 5v14M5 12h14", minus: "M5 12h14", x: "M7 7l10 10M17 7 7 17", alert: "M12 5.5v8M12 18.4v.01",
        tv: "M5.6 5h12.8a2.6 2.6 0 0 1 2.6 2.6v7.2a2.6 2.6 0 0 1-2.6 2.6H5.6A2.6 2.6 0 0 1 3 14.8V7.6A2.6 2.6 0 0 1 5.6 5ZM8.6 20.6h6.8",
        remote: "M11.2 2.8h1.6a4 4 0 0 1 4 4v10.4a4 4 0 0 1-4 4h-1.6a4 4 0 0 1-4-4V6.8a4 4 0 0 1 4-4ZM10 8a2 2 0 1 0 4 0a2 2 0 1 0 -4 0M12 14.2v2.6",
        grid: "M5.6 4h3a2 2 0 0 1 2 2v5.4a2 2 0 0 1-2 2h-3a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2ZM15.4 4h3a2 2 0 0 1 2 2v1.4a2 2 0 0 1-2 2h-3a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2Z"
            + "M5.4 16.4h3.4a1.8 1.8 0 0 1 0 3.6H5.4a1.8 1.8 0 0 1 0-3.6ZM15.4 12.4h3a2 2 0 0 1 2 2V18a2 2 0 0 1-2 2h-3a2 2 0 0 1-2-2v-3.6a2 2 0 0 1 2-2Z",
        send: "M12 19V5M6 11l6-6 6 6",
        show: "M8 17.4H5.6A2.6 2.6 0 0 1 3 14.8V7.6A2.6 2.6 0 0 1 5.6 5h12.8A2.6 2.6 0 0 1 21 7.6v7.2a2.6 2.6 0 0 1-2.6 2.6H16M12 20.5v-9M8.6 14.4 12 11l3.4 3.4",
        edit: "M4.4 19.6l1-4.4L16 4.6a2 2 0 0 1 2.8 0l.6.6a2 2 0 0 1 0 2.8L8.8 18.6ZM14 6.6l3.4 3.4",
        volume: "M15 9.2a4 4 0 0 1 0 5.6M17.8 6.6a7.7 7.7 0 0 1 0 10.8", mute: "M15.6 9.4l5.2 5.2M20.8 9.4l-5.2 5.2"
    ].mapValues(Svg.path)

    private static let filled: [String: Path] = [
        volume: speaker, mute: speaker,
        star: "M12 2.8l2.8 5.9 6.4.8-4.7 4.5 1.2 6.4L12 17.3l-5.7 3.1 1.2-6.4L2.8 9.5l6.4-.8Z",
        // The bird of the antenna (a hole where its eye is).
        bird: "M8.54 15.46C6.6 12.43 8.54 8.33 12.43 7.03C13.51 4.66 16.54 3.79 18.7 5.3C19.78 6.06 20.21 7.03 20.21 7.9L22.8 8.98L19.99 9.84C19.99 13.73 16.97 16.97 12.65 16.97C11.35 16.97 10.06 16.75 8.98 16.32L1.2 20.21C2.06 17.83 4.87 16.1 8.54 15.46Z"
            + "M17.4 7.46a.95 .95 0 1 0 1.9 0a.95 .95 0 1 0 -1.9 0Z",
        play: "M7 5.6c0-.9 1-1.5 1.8-1l10.1 6.3c.8.5.8 1.6 0 2.1L8.8 19.3c-.8.5-1.8-.1-1.8-1Z",
        pause: "M7.3 4.6h1.7a1.3 1.3 0 0 1 1.3 1.3v12.2a1.3 1.3 0 0 1-1.3 1.3H7.3A1.3 1.3 0 0 1 6 18.1V5.9a1.3 1.3 0 0 1 1.3-1.3Z"
            + "M15 4.6h1.7A1.3 1.3 0 0 1 18 5.9v12.2a1.3 1.3 0 0 1-1.3 1.3H15a1.3 1.3 0 0 1-1.3-1.3V5.9A1.3 1.3 0 0 1 15 4.6Z",
        rewind: "M11.4 7.1v9.8c0 .8-.9 1.2-1.5.8L3 12.8a1 1 0 0 1 0-1.6l6.9-4.9c.6-.4 1.5 0 1.5.8Z"
            + "M21.4 7.1v9.8c0 .8-.9 1.2-1.5.8L13 12.8a1 1 0 0 1 0-1.6l6.9-4.9c.6-.4 1.5 0 1.5.8Z",
        forward: "M12.6 7.1v9.8c0 .8.9 1.2 1.5.8l6.9-4.9a1 1 0 0 0 0-1.6l-6.9-4.9c-.6-.4-1.5 0-1.5.8Z"
            + "M2.6 7.1v9.8c0 .8.9 1.2 1.5.8l6.9-4.9a1 1 0 0 0 0-1.6L4.1 6.3c-.6-.4-1.5 0-1.5.8Z"
    ].mapValues(Svg.path)
}
