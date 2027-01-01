import SwiftUI

/// A picture with its name on it: a film to go on with, one of the TV's picks, or a TV (with what's on it, or its place on the street). How
/// far he is in it is a line at the foot.
struct PictureCard<Picture: View>: View {
    let title: String
    var line = ""
    /// How far he is in it, in percent (nil: no line).
    var done: Int?
    /// `lines`: the most its name takes; `under`: the line under it (a tall card's says why it's picked, in up to three).
    var radius: CGFloat = 20, pad: CGFloat = 14, name: CGFloat = 19, lines = 2, under = 1
    var small = Font.footnote.weight(.medium)
    /// A place on the street: it's drawn with room for one line of its name, so the name keeps to one and it's shaded less.
    var street = false
    /// A device's own picture: like the street, shaded a little more (its wood and grass are lighter).
    var device = false
    /// Darker at its foot, for the words there.
    var shaded = true
    @ViewBuilder let picture: Picture

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            picture
            if shaded && under < 2 { shade }
            VStack(alignment: .leading, spacing: 2) {
                if !title.isEmpty { Text(title).font(Look.serif(name)).tracking(-0.2).foregroundStyle(Look.onPicture).lineLimit(street ? 1 : lines).minimumScaleFactor(street ? 0.6 : 0.8).multilineTextAlignment(.leading) }
                if !line.isEmpty { Text(line).font(small).foregroundStyle(Look.onPicture.opacity(0.84)).lineLimit(under).multilineTextAlignment(.leading) }
                if let done {
                    GeometryReader { g in
                        Capsule().fill(Look.onPicture.opacity(0.28))
                            .overlay(alignment: .leading) { Capsule().fill(Look.bright).frame(width: g.size.width * CGFloat(min(100, max(0, done))) / 100) }
                    }
                    .frame(height: 4).padding(.top, 6)
                }
            }
            .padding(pad)
            .frame(maxWidth: under > 1 ? .infinity : nil, alignment: .leading)
            .background { if under > 1 { foot } }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.isEmpty ? title : "\(title), \(line)")
    }

    /// A tall card's words go up as far as they need: it's shaded from a little over them, so they're read on a bright poster too.
    private var foot: some View {
        let ink = Color(hex: 0x080C0A), over: CGFloat = 60
        return VStack(spacing: 0) {
            LinearGradient(colors: [ink.opacity(0), ink.opacity(0.5)], startPoint: .top, endPoint: .bottom).frame(height: over)
            LinearGradient(colors: [ink.opacity(0.5), ink.opacity(0.84)], startPoint: .top, endPoint: .bottom)
        }
        .padding(.top, -over)
    }

    private var shade: some View {
        let ink = Color(hex: 0x080C0A)
        return LinearGradient(stops: device ? [.init(color: ink.opacity(0), location: 0.46), .init(color: ink.opacity(0.48), location: 0.795), .init(color: ink.opacity(0.76), location: 1)]
            : street ? [.init(color: ink.opacity(0), location: 0.52), .init(color: ink.opacity(0.38), location: 0.856), .init(color: ink.opacity(0.62), location: 1)]
            : [.init(color: ink.opacity(0), location: 0.34), .init(color: ink.opacity(0.8), location: 1)], startPoint: .top, endPoint: .bottom)
    }
}

/// An icon in a round spot, in a card's top corner.
struct Mark: View {
    let icon: String
    var fill = Look.lake, color = Look.ink
    var size: CGFloat = 18, line: CGFloat = 2.8

    var body: some View {
        Glyph(icon, size, line).foregroundStyle(color).frame(width: 30, height: 30).background(Circle().fill(fill)).padding(14)
    }
}

/// A page that scrolls under the tabs, a phone's width at most: its title, and a button across from it.
struct ScrollPage<Side: View, Content: View>: View {
    @EnvironmentObject private var home: HomeModel
    let title: String
    @ViewBuilder let side: Side
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    Text(title).font(Look.serif(35)).tracking(-0.5).foregroundStyle(Look.text).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    side
                }
                .frame(minHeight: 44)
                .padding(.leading, 22).padding(.trailing, 18).padding(.top, 14)
                content
            }
            .padding(.top, home.edges.top).padding(.bottom, home.foot + 18)
            .frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .overlay(alignment: .top) { Look.ground.opacity(0.94).frame(height: home.edges.top).allowsHitTesting(false) } // the clock stays readable
    }
}
