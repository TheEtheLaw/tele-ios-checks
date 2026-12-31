import SwiftUI

/// The TVs on this Wi-Fi that run Tele, to pair with: the whole screen the first time, and from "Add a TV" later on.
struct FindView: View {
    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var finder: Finder
    @Environment(\.colorScheme) private var scheme

    private var first: Bool { home.tvs.isEmpty }

    var body: some View {
        GeometryReader { g in
            let roof = first ? min(430, g.size.height * 0.51) : 300
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: roof - 44)
                    Text(first ? "Pick your TV" : "Add a TV").font(Look.serif(38)).tracking(-0.5).foregroundStyle(Look.text).accessibilityAddTraits(.isHeader)
                    Text(first ? "Your iPhone becomes its remote." : "One on this Wi-Fi that runs Tele.").font(.callout).foregroundStyle(Look.sub).padding(.top, 5)
                    list.padding(.top, 30)
                    if !finder.denied {
                        Button("Add a TV by its address") { home.asks = .address }.buttonStyle(Plain()).padding(.top, 8)
                    }
                    Spacer(minLength: 16)
                    if first {
                        Button("No TV here? Try the demo") { home.tryDemo() }.buttonStyle(Pill(height: 56, wide: true))
                        Links().padding(.top, 4)
                    }
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18).padding(.bottom, home.edges.bottom + 10)
                .frame(maxWidth: 480, minHeight: g.size.height)
                .frame(maxWidth: .infinity)
                .background(alignment: .top) {
                    Hero(tv: nil, sky: .now(scheme), across: 0.5, ridge: 330 / 430, size: 0.38 * 336 / 430, fade: 0.5).frame(height: roof)
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .background(Look.ground)
            .overlay(alignment: .topTrailing) {
                if !first {
                    RoundButton(icon: Glyph.x, name: "Close", fill: Look.chip, color: Look.chipText) { home.add(false) }.padding(.trailing, 18).padding(.top, home.edges.top + 8)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: finder.found)
        .animation(.easeOut(duration: 0.2), value: finder.slow)
    }

    private var list: some View {
        let new = home.others
        return VStack(spacing: 0) {
            ForEach(new) { f in
                if f.id != new.first?.id { Look.div.frame(height: 1) }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.name).font(.headline).foregroundStyle(Look.text).lineLimit(1)
                        Text("On this Wi-Fi").font(.footnote).foregroundStyle(Look.sub)
                    }
                    Spacer(minLength: 8)
                    Button("Pair") { home.pair(f) }.buttonStyle(Pill(main: true)).accessibilityLabel("Pair \(f.name)")
                }
                .padding(.leading, 20).padding(.trailing, 13).frame(minHeight: 70)
            }
            if finder.denied {
                VStack(spacing: 14) {
                    Text("Tele isn’t allowed on your local network, so it can’t find your TVs. Turn on Local Network in Settings.")
                        .font(.callout).foregroundStyle(Look.sub).fixedSize(horizontal: false, vertical: true)
                    Button("Open Settings") {
                        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                    }
                    .buttonStyle(Pill(main: true))
                }
                .padding(22)
            } else if new.isEmpty {
                Text(words).font(.callout).foregroundStyle(Look.sub).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 22).padding(.vertical, 23)
            }
        }
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Look.card).overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Look.line, lineWidth: 1)))
    }

    private var words: String {
        if !finder.slow { return "Looking for TVs on this Wi-Fi…" }
        return first ? "No TVs yet. Is this iPhone on the TV’s Wi-Fi? On the TV, Settings, then Phone shows its address."
            : "No other TVs here. On the TV, Settings, then Phone shows its address."
    }
}
