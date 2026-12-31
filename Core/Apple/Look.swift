import SwiftUI
import UIKit

/// Tele's look: stone by day and soil at night (it follows the iPhone's light or dark), lake for what's to press, names in
/// Newsreader and the rest in the iPhone's own letters. The Android app's Ui has the same colors and measures.
enum Look {
    /// The page, a card on it, a lit surface, a card's edge, a line between rows, a quiet button.
    static let ground = pair(0xF1F1E8, 0x11120D), card = pair(0xFDFDFA, 0x1D1F18), hi = pair(0xFFFFFF, 0x24271F)
    static let line = pair(0xE2E2D7, 0x2C2F27), div = pair(0xE8E8DE, 0x292B24), fill = pair(0xE7E7DB, 0x282B23)
    /// Words, quieter words, labels.
    static let text = pair(0x21241B, 0xEFEDE3), sub = pair(0x565A4E, 0xB3B4A7), label = pair(0x6B6F61, 0x8C8E81)
    /// The accent and what's written on it; something chosen and what's written on it.
    static let lake = pair(0x2E606E, 0x9CC7D3), ink = pair(0xFDFDFA, 0x10181A), on = pair(0xD3E4E9, 0x2B434A), onText = pair(0x1E4651, 0xCDE5EB)
    /// The bar under a film's name, a picture's place before it's there, a round button over a picture, a veil over the page.
    static let track = pair(0x21241B, 0xE9E8DF, 0.14, 0.2), tile = pair(0xDFE9EB, 0x17282D)
    static let chip = pair(0xFDFDFA, 0x11120D, 0.8, 0.55), chipText = pair(0x21241B, 0xF3F1E7), chipEdge = pair(0xFFFFFF, 0xFFFFFF, 0.9, 0.08)
    static let shade = pair(0x21241B, 0x000000, 0.4, 0.55), bad = pair(0xA6442E, 0xF0A48E)
    /// Behind words on a picture.
    static let halo = pair(0xF1F1E8, 0x11120D, 0.85, 0.55)
    /// Words on a picture, and a line on one.
    static let onPicture = Color(hex: 0xF7F3E6), bright = Color(hex: 0x9CC7D3)
    /// A TV's own screen, where a code or a channel's sign stands.
    static let screen = LinearGradient(colors: [Color(hex: 0x2F6472), Color(hex: 0x14313A)], startPoint: UnitPoint(x: 0.1, y: 0), endPoint: UnitPoint(x: 0.75, y: 1))

    private static func pair(_ day: UInt32, _ night: UInt32, _ dayA: CGFloat = 1, _ nightA: CGFloat = 1) -> Color {
        let d = UIColor(Color(hex: day)).withAlphaComponent(dayA), n = UIColor(Color(hex: night)).withAlphaComponent(nightA)
        return Color(UIColor { $0.userInterfaceStyle == .dark ? n : d })
    }

    /// Names: a film's, a TV's, a page's.
    static func serif(_ size: CGFloat) -> Font { .custom("Newsreader-SemiBold", size: size, relativeTo: .title) }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// A pill to press: the main one in lake, or a quiet one.
struct Pill: ButtonStyle {
    var main = false
    var height: CGFloat = 40
    /// As wide as it can be.
    var wide = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(height >= 48 ? .callout.weight(.semibold) : .subheadline.weight(.semibold))
            .foregroundStyle(main ? Look.ink : Look.text)
            .lineLimit(1)
            .padding(.horizontal, 17)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: height)
            .background(Capsule().fill(main ? Look.lake : Look.fill))
            .contentShape(Capsule())
            .opacity(enabled ? (c.isPressed ? 0.72 : 1) : 0.45)
            .scaleEffect(c.isPressed ? 0.975 : 1)
            .animation(.easeOut(duration: 0.14), value: c.isPressed)
    }
}

/// Words to press, with nothing around them.
struct Plain: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.subheadline.weight(.semibold)).foregroundStyle(Look.lake)
            .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
            .opacity(c.isPressed ? 0.55 : 1)
    }
}

/// A round button with an icon.
struct RoundButton: View {
    let icon: String
    let name: String
    var size: CGFloat = 44
    var iconSize: CGFloat = 20
    var fill = Look.fill
    var color = Look.text
    let act: () -> Void

    var body: some View {
        Button {
            Feel.press()
            act()
        } label: {
            Glyph(icon, iconSize, 2.2).foregroundStyle(color).frame(width: size, height: size).background(Circle().fill(fill)).contentShape(Circle())
        }
        .buttonStyle(Shrink())
        .accessibilityLabel(name)
    }
}

/// What's pressed gives way a little.
struct Shrink: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? 0.965 : 1).opacity(c.isPressed ? 0.85 : 1).animation(.easeOut(duration: 0.14), value: c.isPressed)
    }
}

/// The small tap felt with each press.
enum Feel {
    private static let light = UIImpactFeedbackGenerator(style: .light), firm = UIImpactFeedbackGenerator(style: .medium)

    static func press() { light.impactOccurred() }
    static func hold() { firm.impactOccurred() }
}
