import SwiftUI
import UIKit

/// What a key does when it's held.
enum Hold {
    /// Nothing more: it's sent when the finger lifts, unless it slid off.
    case none
    /// A long press on the TV (OK, for a menu): sent when the finger lifts, or as a long press once it's held.
    case long
    /// It's sent when touched, and held it goes on and on, as on a real remote (the arrows).
    case repeats
}

/// One key of the remote: `label` drawn pressed or not, over `shape` (where a touch counts).
struct RemoteKey<S: Shape, Label: View>: View {
    let code: Int
    let name: String
    var hold = Hold.none
    let shape: S
    /// VoiceOver finds it by its name here; if not, by a place of its own (`Spoken`), for a key that's drawn as a part of something.
    var spoken = true
    let press: (Int, Atv.Press) -> Void
    @ViewBuilder let label: (Bool) -> Label

    @State private var touched = false
    @State private var held = false
    @State private var holding: Task<Void, Never>?

    var body: some View {
        label(touched)
            .contentShape(shape)
            .modifier(Touching(start: { _ in down() }, end: up))
            .animation(.easeOut(duration: touched ? 0.05 : 0.2), value: touched)
            .accessibilityHidden(true)
            .overlay { if spoken { Spoken(name: name) { press(code, .short) } } }
    }

    private func down() {
        touched = true
        Feel.press()
        held = false
        if hold == .repeats { press(code, .short) }
        guard hold != .none else { return }
        holding = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            held = true
            Feel.hold()
            press(code, .start)
        }
    }

    /// The finger lifted (where: `g`), or iOS took the touch away (nil).
    private func up(_ g: DragGesture.Value?) {
        holding?.cancel()
        if held {
            press(code, .end)
        } else if let g, hold != .repeats, max(abs(g.translation.width), abs(g.translation.height)) <= 60 {
            press(code, .short)
        }
        held = false
        touched = false
    }
}

/// A finger on something, told the same way on every iOS: its start once, each move, and one end, with nil if iOS took the touch
/// away. A gesture's own end and its state's come in one order on iOS 26 and may come in the other on 27, and a quick tap can be
/// over before a view heard of its start: nothing here counts on either.
private struct Touching: ViewModifier {
    let start: (DragGesture.Value) -> Void
    var move: (DragGesture.Value) -> Void = { _ in }
    let end: (DragGesture.Value?) -> Void

    @GestureState private var on = false
    /// Between a start and its end; which touch it is, counted.
    @State private var live = false
    @State private var turn = 0

    func body(content: Content) -> some View {
        content
            .gesture(DragGesture(minimumDistance: 0).updating($on) { _, on, _ in on = true }
                .onChanged { v in
                    begin(v)
                    move(v)
                }
                .onEnded { v in
                    begin(v)
                    live = false
                    end(v)
                })
            .onChange(of: on) { _, on in
                guard !on, live else { return }
                // Its own end may be about to be said; if it isn't, there is none.
                let mine = turn
                DispatchQueue.main.async {
                    guard live, turn == mine else { return }
                    live = false
                    end(nil)
                }
            }
    }

    private func begin(_ v: DragGesture.Value) {
        guard !live else { return }
        live = true
        turn += 1
        start(v)
    }
}

/// A place for VoiceOver (and the tests) over a part of something that's drawn as a whole.
private struct Spoken: View {
    let name: String
    let press: () -> Void

    var body: some View {
        Color.clear
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { press() }
            .allowsHitTesting(false)
    }
}

/// The remote's face as drawn: its size, the ring's, OK's, the gap between two keys, a key's small corners and its large one, and
/// how far the corners keep from the ring.
enum Face {
    static let shape = CGSize(width: 354, height: 300)
    static let ring: CGFloat = 238, ok: CGFloat = 104, gap: CGFloat = 9, small: CGFloat = 13, large: CGFloat = 34, around: CGFloat = 10
}

/// The remote's keys as one face: the arrows around OK in the middle, and a key in each corner, cut around the ring: Back, Home,
/// Quick settings and Type. An arrow held goes on and on; OK held is a long press.
struct Plate: View {
    let press: (Int, Atv.Press) -> Void
    let type: () -> Void

    var body: some View {
        GeometryReader { g in
            let u = g.size.height / Face.shape.height, d = Face.ring * u
            ZStack {
                corner(false, false, Glyph.back) { press(Key.back, .short) }
                corner(true, false, Glyph.home) { press(Key.home, .short) }
                corner(false, true, Glyph.menu) { press(Key.settings, .short) }
                corner(true, true, Glyph.keyboard) { type() }
                Ring(size: d, press: press).frame(width: d, height: d)
            }
        }
    }

    private func corner(_ right: Bool, _ low: Bool, _ icon: String, _ act: @escaping () -> Void) -> some View {
        CornerKey(right: right, low: low, icon: icon, name: right ? low ? "Type" : "Home" : low ? "Quick settings" : "Back", act: act)
    }
}

/// One of the corners. It fills the whole face, but only its own part of it is drawn and pressed.
private struct CornerKey: View {
    let right, low: Bool
    let icon, name: String
    let act: () -> Void

    var body: some View {
        GeometryReader { g in
            let u = g.size.height / Face.shape.height, shape = Corner(right: right, low: low), x = right ? g.size.width - 36 : 36, y = low ? g.size.height - 36 : 36
            RemoteKey(code: 0, name: name, shape: shape, spoken: false, press: { _, how in if how == .short { act() } }) { pressed in
                ZStack {
                    Corner(right: right, low: low, wider: 1).fill(Look.line)
                    shape.fill(pressed ? Look.on : Look.card)
                    Glyph(icon, 23).foregroundStyle(pressed ? Look.onText : Look.text)
                        .position(x: x, y: y)
                }
            }
            Spoken(name: name) { act() }
                .frame(width: 56 * u, height: 56 * u)
                .position(x: x, y: y)
        }
    }
}

/// A corner of the face, cut round for the ring: drawn with a line around it, for its small corners.
private struct Corner: Shape {
    let right, low: Bool
    var wider: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, u = h / Face.shape.height
        let r = Face.small * u, g = Face.gap * u, q = (Face.large - Face.small) * u, cx = w / 2, cy = h / 2
        let a = Face.ring * u / 2 + Face.around * u + r, x1 = cx - g / 2 - r, y1 = cy - g / 2 - r // the ring's cut
        let cut = (a * a - (g / 2 + r) * (g / 2 + r)).squareRoot(), top = max(r + 1, cy - cut), left = max(r + 1, cx - cut)
        let p = Svg.path(String(format: "M%.2f %.2fA%.2f %.2f 0 0 1 %.2f %.2fH%.2fV%.2fA%.2f %.2f 0 0 0 %.2f %.2fH%.2fZ", r, r + q, q, q, r + q, r, x1, top, a, a, left, y1, r))
        return p.union(p.strokedPath(StrokeStyle(lineWidth: 2 * (r + wider), lineCap: .round, lineJoin: .round)))
            .applying(CGAffineTransform(a: right ? -1 : 1, b: 0, c: 0, d: low ? -1 : 1, tx: rect.minX + (right ? w : 0), ty: rect.minY + (low ? h : 0)))
    }
}

/// The arrows around OK.
private struct Ring: View {
    let size: CGFloat
    let press: (Int, Atv.Press) -> Void

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Look.hi, Look.card], startPoint: .top, endPoint: .bottom)).overlay(Circle().strokeBorder(Look.line, lineWidth: 1))
            arrow(Key.up, Glyph.up, -90, 0, -1)
            arrow(Key.right, Glyph.right, 0, 1, 0)
            arrow(Key.down, Glyph.down, 90, 0, 1)
            arrow(Key.left, Glyph.left, 180, -1, 0)
            RemoteKey(code: Key.ok, name: "OK", hold: .long, shape: Circle(), press: press) { pressed in
                Circle().fill(Look.lake).overlay(Circle().fill(Look.ink).opacity(pressed ? 0.18 : 0))
                    .overlay(Text("OK").font(.system(size: 19 * min(1, size / 238 + 0.1), weight: .bold)).tracking(0.4).foregroundStyle(Look.ink))
                    .scaleEffect(pressed ? 0.965 : 1)
            }
            .frame(width: size * Face.ok / Face.ring, height: size * Face.ok / Face.ring)
            spoken(Key.up, "Up", 0, -1)
            spoken(Key.right, "Right", 1, 0)
            spoken(Key.down, "Down", 0, 1)
            spoken(Key.left, "Left", -1, 0)
        }
    }

    /// How far from the middle the arrows are.
    private var out: CGFloat { size / 2 - (20 * size / 238 + 12) }

    private func arrow(_ code: Int, _ icon: String, _ degrees: Double, _ x: CGFloat, _ y: CGFloat) -> some View {
        let quarter = Quarter(middle: .degrees(degrees), hole: 0.45)
        return RemoteKey(code: code, name: icon, hold: .repeats, shape: quarter, spoken: false, press: press) { pressed in
            ZStack {
                quarter.fill(Look.on).opacity(pressed ? 1 : 0)
                Glyph(icon, 24, 2.2).foregroundStyle(pressed ? Look.onText : Look.sub).offset(x: x * out, y: y * out)
            }
        }
        .frame(width: size, height: size)
    }

    private func spoken(_ code: Int, _ name: String, _ x: CGFloat, _ y: CGFloat) -> some View {
        Spoken(name: name) { press(code, .short) }.frame(width: size * 0.24, height: size * 0.24).offset(x: x * out, y: y * out)
    }
}

/// A quarter of a ring, its middle at an angle (0 is right, 90 down).
struct Quarter: Shape {
    let middle: Angle
    /// How far out it starts, of the whole.
    let hole: CGFloat

    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), out = min(r.width, r.height) / 2
        var p = Path()
        p.addArc(center: c, radius: out - 1, startAngle: middle - .degrees(45), endAngle: middle + .degrees(45), clockwise: false)
        p.addArc(center: c, radius: out * hole, startAngle: middle + .degrees(45), endAngle: middle - .degrees(45), clockwise: true)
        p.closeSubpath()
        return p
    }
}

/// The TV's volume: a bar filled as far as it's up, minus and plus at its ends (held, they go on), the speaker in the middle to mute,
/// and the bar itself to drag. A TV that doesn't say its volume has the keys alone.
struct VolumeBar: View {
    let volume: RemoteModel.Volume
    /// It was dragged to here, and is on its way.
    let wanted: Int?
    let press: (Int) -> Void
    let drag: (Int, Bool) -> Void

    /// What the finger is on.
    private enum On { case nothing, minus, middle, plus, bar }

    @State private var on = On.nothing
    /// Where the finger came down, and where it is, of the whole.
    @State private var from: CGFloat = 0
    @State private var last: CGFloat = 0
    @State private var again: Task<Void, Never>?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, at = wanted ?? volume.level, part = volume.max > 0 ? min(1, CGFloat(at) / CGFloat(volume.max)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Look.card)
                if volume.max > 0 {
                    Rectangle().fill(volume.muted ? Look.fill : Look.on).frame(width: w * part).clipShape(Fixed(shape: Capsule(), size: g.size))
                        .animation(on == .bar ? nil : .easeOut(duration: 0.16), value: at)
                    if at > 0, !volume.muted {
                        Capsule().fill(Look.lake).frame(width: 4, height: 20).offset(x: max(16, w * part - 9))
                            .animation(on == .bar ? nil : .easeOut(duration: 0.16), value: at)
                    }
                }
                Capsule().strokeBorder(Look.line, lineWidth: 1)
                Glyph(Glyph.minus, on == .minus ? 20 : 23, 2.2).position(x: 36, y: g.size.height / 2)
                Glyph(Glyph.plus, on == .plus ? 20 : 23, 2.2).position(x: w - 36, y: g.size.height / 2)
                HStack(spacing: 8) {
                    Glyph(volume.muted ? Glyph.mute : Glyph.volume, 21)
                    if volume.muted || volume.max > 0 {
                        Text(volume.muted ? "Muted" : "\(volume.percent(at))").font(.system(size: 16, weight: .semibold)).monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .foregroundStyle(Look.text)
            .contentShape(Capsule())
            .modifier(Touching(start: { down($0.startLocation.x, w) }, move: { move($0.location.x, w) }, end: up))
            .accessibilityHidden(true)
            Spoken(name: "Volume down") { press(Key.volumeDown) }.frame(width: 72)
            Spoken(name: "Mute") { press(Key.mute) }.accessibilityValue(volume.max > 0 ? "Volume \(volume.percent(volume.level))%\(volume.muted ? ", muted" : "")" : "")
                .frame(width: max(1, w - 144)).offset(x: 72)
            Spoken(name: "Volume up") { press(Key.volumeUp) }.frame(width: 72).offset(x: w - 72)
        }
        .frame(height: 56)
    }

    private func down(_ x: CGFloat, _ w: CGFloat) {
        from = x
        on = x < 72 ? .minus : x > w - 72 ? .plus : .middle
        Feel.press()
        guard on != .middle else { return }
        let key = on == .minus ? Key.volumeDown : Key.volumeUp
        press(key)
        again = Task {
            try? await Task.sleep(nanoseconds: 420_000_000)
            while !Task.isCancelled {
                press(key)
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
    }

    private func move(_ x: CGFloat, _ w: CGFloat) {
        if on != .bar, volume.max > 0, abs(x - from) > 12 {
            again?.cancel()
            on = .bar
        }
        if on == .bar { drag(step(x, w), false) }
        last = x / max(1, w)
    }

    private func step(_ x: CGFloat, _ w: CGFloat) -> Int { max(0, min(volume.max, Int((CGFloat(volume.max) * x / max(1, w)).rounded()))) }

    /// The finger lifted, or iOS took the touch away (nil).
    private func up(_ g: DragGesture.Value?) {
        again?.cancel()
        if on == .bar { drag(step(last, 1), true) }
        if on == .middle, g != nil { press(Key.mute) }
        on = .nothing
    }

    /// A shape of a size of its own, for cutting something smaller.
    private struct Fixed<S: Shape>: Shape {
        let shape: S
        let size: CGSize

        func path(in r: CGRect) -> Path { shape.path(in: CGRect(origin: r.origin, size: size)) }
    }
}

/// How far the film is, with a knob to move it (on a TV that can).
struct Track: View {
    let at, length: Int64
    let movable: Bool
    /// Where the finger has it (ms; nil: it isn't on), and where it let go.
    @Binding var dragged: Int64?
    let moved: (Int64) -> Void

    @GestureState private var touched = false

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, y = g.size.height / 2, r: CGFloat = dragged != nil ? 9 : 7
            let x = length > 0 ? w * min(1, max(0, CGFloat(dragged ?? at) / CGFloat(length))) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Look.track).frame(height: 5)
                Capsule().fill(Look.lake).frame(width: max(x, 5), height: 5)
                if movable {
                    Circle().fill(Look.lake).frame(width: 2 * r, height: 2 * r).padding(3).background(Circle().fill(Look.ground))
                        .position(x: min(w - r, max(r, x)), y: y)
                }
            }
            .frame(width: w, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($touched) { _, on, _ in on = true }
                .onChanged { v in
                    if dragged == nil { Feel.press() }
                    dragged = place(v.location.x, w)
                }
                .onEnded { v in
                    dragged = nil
                    moved(place(v.location.x, w))
                }, including: movable && length > 0 ? .all : .none)
            .onChange(of: touched) { _, on in if !on { dragged = nil } } // iOS took the touch away
        }
        .frame(height: 30)
        .accessibilityElement()
        .accessibilityLabel("Where it is")
        .accessibilityValue(length > 0 ? "\(Int((100 * Double(at) / Double(length)).rounded()))%" : "")
        .accessibilityIdentifier("track")
        .accessibilityAdjustableAction { way in
            guard movable else { return }
            moved(max(0, min(length, at + (way == .increment ? 30_000 : -30_000))))
        }
    }

    private func place(_ x: CGFloat, _ w: CGFloat) -> Int64 { Int64((Double(length) * Double(max(0, min(w, x)) / max(1, w))).rounded()) }
}
