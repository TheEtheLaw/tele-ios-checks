import SwiftUI

/// Pairing a TV: the code it shows, typed here; a small TV fills in as he goes, and it's sent with the last one.
struct PairView: View {
    @EnvironmentObject private var home: HomeModel
    @ObservedObject var pairing: Pairing

    var body: some View {
        GeometryReader { g in
            let high = g.size.height - home.edges.top - home.edges.bottom, tight = high < 680
            VStack(spacing: 0) {
                CodeTv(typed: pairing.typed, busy: pairing.busy || pairing.step == .asking, hint: pairing.step == .asking ? nil : pairing.demoCode, size: tight ? 0.62 : 1)
                    .modifier(Shake(times: CGFloat(pairing.wrong))).animation(.linear(duration: 0.35), value: pairing.wrong)
                    .padding(.top, tight ? 24 : 40)
                Text(title).font(Look.serif(29.5)).tracking(-0.4).foregroundStyle(Look.text).lineLimit(2).minimumScaleFactor(0.8).padding(.top, tight ? 10 : 14).accessibilityAddTraits(.isHeader)
                Text(line).font(.callout).foregroundStyle(pairing.trouble == nil ? Look.sub : Look.bad).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44, alignment: .top).padding(.top, 6)
                    .accessibilityIdentifier("pairing line")
                Spacer(minLength: 8)
                if pairing.over {
                    Button("Try again") { pairing.start() }.buttonStyle(Pill(main: true, height: 52, wide: true)).frame(maxWidth: 300)
                    Spacer(minLength: 8)
                } else {
                    let letters = pairing.step == .remote
                    Keypad(letters: letters, key: key(letters, tight, high, g.size.width), type: { pairing.type($0) }, delete: { pairing.delete() })
                        .disabled(pairing.busy || pairing.step == .asking).opacity(pairing.busy || pairing.step == .asking ? 0.45 : 1)
                }
                Spacer(minLength: 8)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.top, home.edges.top).padding(.bottom, home.edges.bottom)
            .frame(maxWidth: 480)
            .frame(width: g.size.width, height: g.size.height)
            .overlay(alignment: .topTrailing) {
                RoundButton(icon: Glyph.x, name: "Close") { pairing.cancel() }.padding(.trailing, 18).padding(.top, home.edges.top + 8)
            }
        }
        .background(Look.ground)
        .animation(.easeInOut(duration: 0.2), value: pairing.step)
        .animation(.easeInOut(duration: 0.2), value: pairing.over)
    }

    /// How large the keys are: a little smaller on a short iPhone, and for the longer keypad.
    private func key(_ letters: Bool, _ tight: Bool, _ high: CGFloat, _ wide: CGFloat) -> CGFloat {
        let left = high - (tight ? 262 : 340) - (letters ? 48 : 0), columns: CGFloat = letters ? 4 : 3
        return max(44, min(letters ? 66 : 74, left / 4 - Keypad.down(letters, tight), (wide - 48) / columns - Keypad.across(letters)))
    }

    private var title: String {
        if pairing.over { return "Not paired" }
        switch pairing.step {
        case .asking: return "Asking \(pairing.name) for a code…"
        case .link: return "Type the code on your TV"
        case .remote: return "One more code"
        }
    }

    private var line: String {
        if let t = pairing.trouble { return t }
        switch pairing.step {
        case .asking: return "It comes up on its screen."
        case .link: return pairing.demoCode.map { "The demo TV is showing \($0)." } ?? "\(pairing.name) is showing six numbers."
        case .remote:
            return pairing.demoCode.map { "Now it’s showing \($0), for its remote. Just this once." }
                ?? "\(pairing.name) is showing six letters and numbers for its remote. Just this once."
        }
    }
}

/// The TV, with the code so far on it. `hint`: the demo TV's own code, faint until it's typed.
struct CodeTv: View {
    let typed: String
    let busy: Bool
    var hint: String?
    var size: CGFloat = 1

    var body: some View {
        let c = typed.map(String.init), h = (hint ?? "").map(String.init)
        VStack(spacing: 11 * size) {
            HStack(spacing: 0) {
                ForEach(0..<Pairing.length, id: \.self) { i in
                    ZStack {
                        if i < c.count {
                            Text(c[i]).foregroundStyle(Look.onPicture.opacity(busy ? 0.55 : 1))
                        } else if i < h.count {
                            Text(h[i]).foregroundStyle(Look.onPicture.opacity(0.3))
                        } else {
                            Capsule().fill(Look.onPicture.opacity(0.42)).frame(width: 22 * size, height: 3 * size)
                        }
                    }
                    .font(.custom("Newsreader-SemiBold", fixedSize: 34 * size))
                    .frame(width: 34 * size)
                }
            }
            .frame(width: 240 * size, height: 140 * size)
            .background(RoundedRectangle(cornerRadius: 24 * size, style: .continuous).fill(Look.screen))
            .padding(6 * size)
            .background(RoundedRectangle(cornerRadius: 30 * size, style: .continuous).fill(Look.card))
            .padding(1)
            .background(RoundedRectangle(cornerRadius: 31 * size, style: .continuous).fill(Look.line))
            Capsule().fill(Look.line).frame(width: 84 * size, height: 7 * size)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The code")
        .accessibilityValue(c.isEmpty ? "Empty" : c.joined(separator: " "))
        .accessibilityIdentifier("code")
    }
}

/// The keys for a code: digits, and for the TV's remote the letters A to F too.
struct Keypad: View {
    let letters: Bool
    let key: CGFloat
    let type: (Character) -> Void
    let delete: () -> Void

    static func across(_ letters: Bool) -> CGFloat { letters ? 16 : 27 }
    static func down(_ letters: Bool, _ tight: Bool) -> CGFloat { letters || tight ? 9 : 16 }

    var body: some View {
        let rows: [[Character]] = (letters ? ["1234", "5678", "90AB", "CDEF"] : ["123", "456", "789"]).map { Array($0) }
        VStack(spacing: Self.down(letters, key < 70)) {
            ForEach(rows, id: \.self) { r in
                HStack(spacing: Self.across(letters)) { ForEach(r, id: \.self) { one($0) } }
            }
            HStack(spacing: Self.across(letters)) {
                if letters {
                    ForEach(0..<3, id: \.self) { _ in Color.clear.frame(width: key, height: 48) }
                } else {
                    Color.clear.frame(width: key, height: key)
                    one("0")
                }
                Button { delete() } label: {
                    Glyph(Glyph.back, 25).foregroundStyle(Look.text).frame(width: key, height: letters ? 48 : key).contentShape(Rectangle())
                }
                .buttonStyle(Shrink()).accessibilityLabel("Delete")
            }
        }
    }

    private func one(_ c: Character) -> some View {
        Button { type(c) } label: { Text(String(c)).font(.system(size: letters ? 24 : 27, weight: .medium)) }
            .buttonStyle(Press(size: key))
    }

    private struct Press: ButtonStyle {
        let size: CGFloat

        func makeBody(configuration c: Configuration) -> some View {
            c.label.foregroundStyle(c.isPressed ? Look.onText : Look.text)
                .frame(width: size, height: size)
                .background(Circle().fill(c.isPressed ? Look.on : Look.card).overlay(Circle().strokeBorder(Look.line, lineWidth: 1)))
                .contentShape(Circle())
                .animation(.easeOut(duration: c.isPressed ? 0.04 : 0.2), value: c.isPressed)
                .onChange(of: c.isPressed) { _, on in if on { Feel.press() } }
        }
    }
}

/// A wrong code: the TV shakes its head.
struct Shake: GeometryEffect {
    var times: CGFloat
    var animatableData: CGFloat {
        get { times }
        set { times = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 9 * sin(times * .pi * 6), y: 0))
    }
}
