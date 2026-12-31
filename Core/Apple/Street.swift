import SwiftUI

/// One street for his TVs: each is a place of its own (`Places`), under one sky, on hills that go on from card to card: the house with
/// the antenna, a movie theater, a tent with a sheet to show on, a birdhouse, a modern house with a dish, a lighthouse. A TV that's on
/// has its lights on; asleep, it's night there. The bird sits on the one in use. The drawings: `StreetArt`; the Android app has the same.
struct Street: View, Equatable {
    enum Light: Int {
        case day, evening, night

        var name: String { ["day", "evening", "night"][rawValue] }

        /// The light it's in now: the day until five, then the evening (on the dark page always: a noon sky is too bright there).
        static func now(_ scheme: ColorScheme) -> Light { Sky.now(scheme) == .day ? .day : .evening }
    }

    /// Which place (nil: an empty plot, where a TV can be added).
    let place: Int?
    let light: Light
    /// Its lights are on.
    var lit = true
    var bird = false
    /// The how-manieth card along the street it is (0: the wide one).
    var at = 0

    var body: some View {
        Canvas { c, s in Self.draw(&c, s, self) }
            .accessibilityHidden(true)
    }

    private struct Piece {
        let when: Character
        let color: Int
        let solid: Double
        let width: CGFloat
        let path: Path
    }

    private static let pieces = StreetArt.places.map { read($0) }, plot = read(StreetArt.plot)

    private static func read(_ all: [String]) -> [Piece] {
        all.map { line in
            let w = line.split(separator: " ", maxSplits: 3).map(String.init)
            return Piece(when: w[0].first!, color: StreetArt.colors.firstIndex(of: String(w[0].dropFirst())) ?? 0, solid: Double(w[1]) ?? 1,
                         width: CGFloat(Double(w[2]) ?? 0), path: Svg.path(w[3]))
        }
    }

    private static let stars: [(CGFloat, CGFloat, CGFloat, Double)] = [(0.08, 0.14, 1.3, 0.9), (0.33, 0.10, 1.1, 0.7), (0.44, 0.30, 0.9, 0.5), (0.90, 0.12, 1.3, 0.85),
        (0.95, 0.36, 0.9, 0.5), (0.06, 0.44, 1, 0.5), (0.52, 0.07, 1, 0.6), (0.80, 0.30, 0.9, 0.5)]

    private static func draw(_ c: inout GraphicsContext, _ size: CGSize, _ s: Street) {
        let w = size.width, h = size.height, all = Path(CGRect(origin: .zero, size: size))
        guard w > 0, h > 0 else { return }
        let wide = w > h * 1.45, sky = StreetArt.skies[s.light.rawValue], stops = StreetArt.stops[s.light.rawValue]
        let spot = StreetArt.spots[s.place ?? Places.house], high: CGFloat = wide ? 206 : 148
        let x = w * (s.place == nil ? 0.68 : wide ? spot[2] : spot[1]), y = h - h * (wide ? 60 / 206 : 57 / 148)
        let k = (s.place == nil ? 1 : spot[0]) * h / high * (wide ? s.place == nil ? 1.2 : 1.54 : min(1, w / h * 148 / 171))
        let along = s.at == 0 ? 0 : 117 + CGFloat(s.at) * (w + 12), knoll = 34 * (wide ? 1.54 : 1) * h / high
        func color(_ i: Int, _ solid: Double = 1) -> GraphicsContext.Shading { .color(Color(hex: sky[i]).opacity(solid)) }
        c.fill(all, with: .linearGradient(Gradient(stops: stops.indices.map { Gradient.Stop(color: Color(hex: sky[$0]), location: stops[$0]) }),
                                          startPoint: .zero, endPoint: CGPoint(x: 0, y: y)))
        if s.light == .night {
            let pale = Color(hex: 0xF3EBD3)
            for (sx, sy, r, a) in stars { c.fill(dot(sx * w, sy * h, r), with: .color(pale.opacity(a))) }
            let r = min(w, h) * 0.075, mx = max(0.15 * w, r + 14), my = 0.22 * h
            c.fill(dot(mx, my, r).subtracting(dot(mx + r * 0.5, my - r * 0.28, r * 0.86)), with: .color(pale))
        }
        let warm = Color(hex: 0xFFF1CC)
        c.fill(all, with: .radialGradient(Gradient(colors: [warm.opacity(StreetArt.glow[s.light.rawValue]), warm.opacity(0)]), center: CGPoint(x: x, y: y), startRadius: 0, endRadius: w * 0.6))
        c.fill(land(w, h, y - h * 0.10, 1, along), with: color(4))
        c.fill(land(w, h, y - h * 0.035, 2, along), with: color(5))
        c.fill(land(w, h, y + 2, 3, along, level: x, knoll), with: color(6))
        var p = c
        p.translateBy(x: x, y: y + 3)
        p.scaleBy(x: k, y: k)
        if let i = s.place {
            put(p, pieces[i], s.lit, sky)
            if s.bird {
                p.translateBy(x: spot[3], y: spot[4])
                p.scaleBy(x: spot[5], y: spot[5])
                Bird.draw(p, bird: sky[24], wing: sky[25], asleep: s.light == .night)
            }
        }
        c.fill(land(w, h, y + h * 0.17, 3, along + 57, 1.2), with: color(7))
        if s.place == nil { put(p, plot, true, sky) }
    }

    private static func put(_ c: GraphicsContext, _ all: [Piece], _ lit: Bool, _ sky: [UInt32]) {
        for i in all where i.when == "=" || (i.when == "+") == lit {
            let with = GraphicsContext.Shading.color(Color(hex: sky[i.color]).opacity(i.solid))
            if i.width == 0 {
                c.fill(i.path, with: with)
            } else { // under 0: dots, one each six
                c.stroke(i.path, with: with, style: StrokeStyle(lineWidth: abs(i.width) + (i.width < 0 ? 0.6 : 0), lineCap: .round, lineJoin: .round, dash: i.width < 0 ? [0.01, 6] : []))
            }
        }
    }

    /// A line of hills: the same one on every card, each showing its own stretch; level around `level`, where a place stands.
    private static func land(_ w: CGFloat, _ h: CGFloat, _ y: CGFloat, _ line: Int, _ along: CGFloat, _ s: CGFloat = 1, level: CGFloat = 0, _ knoll: CGFloat = 0) -> Path {
        Path { p in
            p.move(to: CGPoint(x: 0, y: h))
            for i in stride(from: CGFloat(0), to: w + 3, by: 3) {
                let t = along + i
                var v: CGFloat
                switch line {
                case 1: v = 10 * sin(t / 61 + 0.6) + 6 * sin(t / 27 + 2)
                case 2: v = 9 * sin(t / 83 + 2.4) + 4 * sin(t / 33 + 0.3)
                default: v = 7 * sin(t / 119 + 4.2) + 3 * sin(t / 47 + 1.1)
                }
                if knoll > 0 { v *= 1 - exp(-(i - level) / knoll * (i - level) / knoll) }
                p.addLine(to: CGPoint(x: i, y: y + v * s))
            }
            p.addLine(to: CGPoint(x: w + 3, y: h))
            p.closeSubpath()
        }
    }

    private static func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
}
