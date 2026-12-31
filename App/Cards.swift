import SwiftUI

/// A picture with its name on it: a film to go on with, one of tonight's, or a TV (with what's on it, or the rooftop). How far he is
/// in it is a line at the foot.
struct PictureCard<Picture: View>: View {
    let title: String
    var line = ""
    /// How far he is in it, in percent (nil: no line).
    var done: Int?
    var radius: CGFloat = 20, pad: CGFloat = 14, name: CGFloat = 19, lines = 2
    var small = Font.footnote.weight(.medium)
    @ViewBuilder let picture: Picture

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            picture
            LinearGradient(stops: [.init(color: Color(hex: 0x080C0A).opacity(0), location: 0.34), .init(color: Color(hex: 0x080C0A).opacity(0.8), location: 1)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Look.serif(name)).tracking(-0.2).foregroundStyle(Look.onPicture).lineLimit(lines).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                if !line.isEmpty { Text(line).font(small).foregroundStyle(Look.onPicture.opacity(0.84)).lineLimit(1) }
                if let done {
                    GeometryReader { g in
                        Capsule().fill(Look.onPicture.opacity(0.28))
                            .overlay(alignment: .leading) { Capsule().fill(Look.bright).frame(width: g.size.width * CGFloat(min(100, max(0, done))) / 100) }
                    }
                    .frame(height: 4).padding(.top, 6)
                }
            }
            .padding(pad)
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.isEmpty ? title : "\(title), \(line)")
    }
}

/// An icon in a round spot, in a card's top corner.
struct Mark: View {
    let icon: String
    var fill = Look.lake, color = Look.ink

    var body: some View {
        Glyph(icon, 18, 2.8).foregroundStyle(color).frame(width: 30, height: 30).background(Circle().fill(fill)).padding(14)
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
