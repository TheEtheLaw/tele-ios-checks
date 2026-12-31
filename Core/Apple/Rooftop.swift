import SwiftUI

/// Tele's rooftop: the TV antenna on the ridge with the bird on it, over the roofs of a town. By day, in the evening and at
/// night; with a TV that's asleep the bird sleeps too, under the moon. Drawn (never a picture), so it fills any place; the
/// Android app draws the same one.
struct Sky: Equatable {
    /// The sky's colors and where they are, top to ridge.
    let sky: [(UInt32, CGFloat)]
    /// The roofs far off (two), the roof's sunny side and its shaded one.
    let far1, far2, sun1, sun2, shade1, shade2: UInt32
    /// The antenna, the bird, its wing, and how much light there is behind them.
    let pole, bird, wing: UInt32
    let glow: Double
    /// Its top is dark, so what's written there is light.
    let dark: Bool
    let name: String

    static func == (a: Sky, b: Sky) -> Bool { a.name == b.name }

    static let day = Sky(sky: [(0x7FB3BC, 0), (0xBFD8D0, 0.55), (0xF1ECD6, 1)], far1: 0xA9C4B4, far2: 0x92B3A5, sun1: 0xDB946C, sun2: 0xBE6A4A,
                         shade1: 0x7E3E29, shade2: 0x99523A, pole: 0xFFFDF6, bird: 0x2B2A22, wing: 0xC26B45, glow: 0.6, dark: false, name: "day")
    static let evening = Sky(sky: [(0x24505C, 0), (0x6F9B9A, 0.5), (0xDCD9BE, 0.82), (0xF0E2C0, 1)], far1: 0x87A79C, far2: 0x6F9089, sun1: 0xD08760, sun2: 0xAE5C3F,
                             shade1: 0x6E3522, shade2: 0x8A4830, pole: 0xFBF6E8, bird: 0x26251E, wing: 0xC26B45, glow: 0.55, dark: true, name: "evening")
    static let warm = Sky(sky: [(0xA9573E, 0), (0xD99A6C, 0.5), (0xF2DFB6, 1)], far1: 0xC98A66, far2: 0xA96A4C, sun1: 0x4F8491, sun2: 0x3A6B78,
                          shade1: 0x1E434E, shade2: 0x2A5763, pole: 0xFFFDF6, bird: 0x26251E, wing: 0xC26B45, glow: 0.5, dark: true, name: "warm")
    static let night = Sky(sky: [(0x0C1B21, 0), (0x1D3E48, 0.55), (0x3F6A70, 1)], far1: 0x1B3A43, far2: 0x142C34, sun1: 0x6F3D2A, sun2: 0x5A2E1F,
                           shade1: 0x2F1810, shade2: 0x3C2015, pole: 0xD9D4C2, bird: 0x0A0D0B, wing: 0x8C4A32, glow: 0.12, dark: true, name: "night")

    private static var hour: Int { Calendar.current.component(.hour, from: Date()) }

    /// The one for this hour: the day until five, the evening until nine, then the night until five. On the dark page the day
    /// is the evening too (a noon sky doesn't melt into it well), and on the light one so is the night.
    static func now(_ scheme: ColorScheme) -> Sky {
        let h = hour, dark = scheme == .dark
        if h >= 5, h < 17 { return dark ? evening : day }
        return h >= 17 && h < 21 || !dark ? evening : night
    }

    static var greeting: String {
        let h = hour
        return h >= 5 && h < 12 ? "Good morning" : h >= 12 && h < 17 ? "Good afternoon" : "Good evening"
    }
}

/// The rooftop, filling its place. `across`: where the antenna stands (0 to 1); `ridge`: how far down the roof's ridge is (0 to
/// 1); `size`: the antenna's, in a place 336 high.
struct Rooftop: View {
    let sky: Sky
    var asleep = false
    let across, ridge, size: CGFloat
    /// The bird looks right (1) or left (-1).
    var face: CGFloat = 1
    /// Goes up with each hop, `high` as high as it goes.
    var hops = 0
    var high: CGFloat = 62

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, x = w * across, y = h * ridge
            let k = min(size * h / 336, (1 - across) * w / 365) // the whole antenna, even on a tall one
            ZStack(alignment: .topLeading) {
                Canvas { c, s in Self.draw(&c, s, sky, x, y, k) }
                Bird(sky: sky, asleep: asleep)
                    .frame(width: 280 * k, height: 280 * k)
                    .scaleEffect(x: face, y: 1)
                    .modifier(Hop(hops: hops, high: high * 1.02 * k))
                    .position(x: x + 126 * k, y: y - 518 * k)
            }
        }
        .accessibilityHidden(true)
    }

    private static let stars: [(CGFloat, CGFloat, CGFloat, Double)] = [
        (0.08, 0.16, 1.5, 0.9), (0.17, 0.32, 1.1, 0.6), (0.30, 0.12, 1.3, 0.8), (0.41, 0.27, 1, 0.55), (0.52, 0.09, 1.4, 0.8),
        (0.74, 0.07, 1.1, 0.6), (0.88, 0.20, 1.5, 0.85), (0.94, 0.36, 1, 0.5), (0.05, 0.46, 1.1, 0.5), (0.12, 0.52, 1, 0.45)
    ]
    private static let rods: [(CGFloat, CGFloat)] = [(196, 128), (318, 112), (440, 96), (584, 82), (706, 68), (828, 54)]

    private static func draw(_ c: inout GraphicsContext, _ s: CGSize, _ sky: Sky, _ x: CGFloat, _ y: CGFloat, _ k: CGFloat) {
        let w = s.width, h = s.height, all = Path(CGRect(origin: .zero, size: s))
        func line(_ colors: [(UInt32, CGFloat)], _ from: CGPoint, _ to: CGPoint) -> GraphicsContext.Shading {
            .linearGradient(Gradient(stops: colors.map { Gradient.Stop(color: Color(hex: $0.0), location: $0.1) }), startPoint: from, endPoint: to)
        }
        c.fill(all, with: line(sky.sky, .zero, CGPoint(x: 0, y: y + h * 0.12)))
        if sky == .night {
            for (sx, sy, r, a) in stars { c.fill(dot(sx * w, sy * h, r), with: .color(Color(hex: 0xF3EBD3).opacity(a))) }
            c.fill(dot(w * 0.27, h * 0.44, w * 0.058), with: .color(Color(hex: 0xF3EBD3)))
            c.fill(dot(w * 0.296, h * 0.425, w * 0.05), with: .color(Color(hex: 0x1B3942)))
        }
        let light = Color(hex: 0xFFF1CC)
        c.fill(all, with: .radialGradient(Gradient(colors: [light.opacity(sky.glow), light.opacity(0)]), center: CGPoint(x: x, y: y), startRadius: 0, endRadius: w * 0.75))
        // The roofs far off.
        let b = y / h
        c.fill(far(w, h, y + h * 0.02, [(0.02, b - 0.03), (0.12, b - 0.10), (0.22, b - 0.02), (0.24, b - 0.02), (0.33, b - 0.075), (0.42, b), (0.80, b), (0.87, b - 0.05), (0.94, b)]),
               with: .color(Color(hex: sky.far1)))
        c.fill(far(w, h, y + h * 0.09, [(0.06, b + 0.03), (0.17, b - 0.035), (0.29, b + 0.05), (0.84, b + 0.05), (0.93, b - 0.02), (1.02, b + 0.04)]), with: .color(Color(hex: sky.far2)))
        // The antenna: a T, the TV's own sign from before remotes.
        var a = c
        a.translateBy(x: x - 512 * k, y: y - 762 * k)
        a.scaleBy(x: k, y: k)
        let pole = GraphicsContext.Shading.color(Color(hex: sky.pole)), bar: CGFloat = 322
        a.stroke(Path { $0.addLines([CGPoint(x: 512, y: 800), CGPoint(x: 512, y: bar)]) }, with: pole, style: StrokeStyle(lineWidth: 34, lineCap: .round))
        for (rx, r) in rods { a.stroke(Path { $0.addLines([CGPoint(x: rx, y: bar - r), CGPoint(x: rx, y: bar + r)]) }, with: pole, style: StrokeStyle(lineWidth: 24, lineCap: .round)) }
        a.fill(Path(CGRect(x: 196, y: bar - 17, width: 632, height: 34)), with: pole)
        // The roof: its sunny side to the left of the ridge, its shaded one to the right.
        let slope: CGFloat = 0.447
        let sunny = Path { p in p.addLines([CGPoint(x: -20, y: h + 20), CGPoint(x: -20, y: y + (x + 20) * slope), CGPoint(x: x, y: y), CGPoint(x: x, y: h + 20)]) }
        c.fill(sunny, with: line([(sky.sun1, 0), (sky.sun2, 1)], CGPoint(x: x - w * 0.55, y: 0), CGPoint(x: x, y: 0)))
        let shaded = Path { p in p.addLines([CGPoint(x: w + 20, y: h + 20), CGPoint(x: w + 20, y: y + (w + 20 - x) * slope), CGPoint(x: x, y: y), CGPoint(x: x, y: h + 20)]) }
        c.fill(shaded, with: line([(sky.shade1, 0), (sky.shade2, 1)], CGPoint(x: x, y: 0), CGPoint(x: x + w * 0.55, y: 0)))
    }

    private static func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }

    private static func far(_ w: CGFloat, _ h: CGFloat, _ y: CGFloat, _ points: [(CGFloat, CGFloat)]) -> Path {
        Path { p in
            p.addLines([CGPoint(x: -10, y: h + 20), CGPoint(x: -10, y: y)] + points.map { CGPoint(x: $0.0 * w, y: $0.1 * h) }
                + [CGPoint(x: w + 10, y: y), CGPoint(x: w + 10, y: h + 20)])
        }
    }
}

/// The bird, looking right, its feet on the antenna's bar.
struct Bird: View {
    let sky: Sky
    let asleep: Bool

    private static let awake = Svg.path("M-44 44C-62 16 -44 -22 -8 -34C2 -56 30 -64 50 -50C60 -43 64 -34 64 -26L88 -16L62 -8C62 28 34 58 -6 58C-18 58 -30 56 -40 52L-112 88C-104 66 -78 50 -44 44Z")
    private static let awakeWing = Svg.path("M-44 40C-46 8 -16 -10 18 -2C10 34 -14 50 -44 40Z")
    private static let sleeping = Svg.path("M-46 46C-66 14 -46 -26 -4 -34C14 -46 44 -40 54 -20L70 -8L54 0C56 34 30 60 -6 60C-20 60 -32 57 -42 53L-112 88C-104 66 -80 52 -46 46Z")
    private static let sleepingWing = Svg.path("M-44 42C-46 8 -14 -10 24 0C14 36 -14 52 -44 42Z")
    private static let lid = Svg.path("M28 -20C32 -15 40 -15 44 -20")

    var body: some View {
        Canvas { c, s in
            c.translateBy(x: s.width / 2, y: s.height / 2)
            c.scaleBy(x: s.width / 280 * 1.02, y: s.width / 280 * 1.02)
            Self.draw(c, bird: sky.bird, wing: sky.wing, asleep: asleep)
        }
    }

    /// Its middle at (0, 0), 200 units long.
    static func draw(_ c: GraphicsContext, bird: UInt32, wing: UInt32, asleep: Bool) {
        let dark = GraphicsContext.Shading.color(Color(hex: bird))
        for x in [-14.0, 10] { c.stroke(Path { $0.addLines([CGPoint(x: x, y: 50), CGPoint(x: x, y: 66)]) }, with: dark, style: StrokeStyle(lineWidth: 7, lineCap: .round)) }
        c.fill(asleep ? sleeping : awake, with: dark)
        c.fill(asleep ? sleepingWing : awakeWing, with: .color(Color(hex: wing)))
        if asleep {
            c.stroke(lid, with: .color(Color(hex: 0xD9D4C2)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        } else {
            c.fill(Path(ellipseIn: CGRect(x: 35.5, y: -36.5, width: 13, height: 13)), with: .color(Color(hex: 0xFBF7E8)))
        }
    }
}

/// The bird's hop, each time `hops` goes up.
private struct Hop: ViewModifier {
    let hops: Int
    let high: CGFloat
    @Environment(\.accessibilityReduceMotion) private var calm

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(0), trigger: hops) { v, y in
            v.offset(y: -y)
        } keyframes: { _ in
            KeyframeTrack(\.self) {
                CubicKeyframe(calm ? 0 : high, duration: 0.15)
                CubicKeyframe(0, duration: 0.19)
            }
        }
    }
}

/// The rooftop on a small card, for the Share sheet: the bird hops while something's on its way; then a mark says how it went.
struct Emblem: View {
    enum Mood {
        case still, busy, done, trouble
    }

    var mood = Mood.still
    @Environment(\.colorScheme) private var scheme
    @State private var hops = 0

    var body: some View {
        Rooftop(sky: .now(scheme), across: 0.5, ridge: 0.74, size: 0.27, hops: hops, high: 70)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Look.line, lineWidth: 1))
            .overlay(alignment: .bottomTrailing) {
                if mood == .done || mood == .trouble {
                    Glyph(mood == .done ? Glyph.check : Glyph.alert, 22, 2.8)
                        .foregroundStyle(mood == .done ? Look.ink : Look.ground)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(mood == .done ? Look.lake : Look.bad))
                        .overlay(Circle().strokeBorder(Look.ground, lineWidth: 3))
                        .offset(x: 12, y: 12)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.4, bounce: 0.35), value: mood)
            .accessibilityHidden(true)
            .task(id: mood) {
                while mood == .busy, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 620_000_000)
                    if !Task.isCancelled { hops += 1 }
                }
                if mood == .done { hops += 1 }
            }
    }
}
