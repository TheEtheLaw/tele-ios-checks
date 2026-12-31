import SwiftUI

/// His TVs as pictures: the one in use large on top with what's on it, the others by whether they're on, asleep or out of reach (the
/// rooftop at that hour), new ones on this Wi-Fi to pair, and a place to add one. Edit: a cross on each, to forget it.
struct TvsView: View {
    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var remote: RemoteModel
    @EnvironmentObject private var finder: Finder
    @Environment(\.colorScheme) private var scheme
    @State private var editing = false

    var body: some View {
        ScrollPage(title: home.tvs.count == 1 ? "Your TV" : "Your TVs") {
            Button(editing ? "Done" : "Edit") { editing.toggle() }.buttonStyle(Pill())
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                if let t = home.tvs.first(where: { $0.id == remote.tv?.id }) { card(t, big: true) }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(home.tvs.filter { $0.id != remote.tv?.id }) { card($0, big: false) }
                    ForEach(home.others) { f in
                        Button {
                            Feel.press()
                            home.pair(f)
                        } label: {
                            PictureCard(title: f.name, line: "Tap to pair", radius: 22, pad: 15, name: 20) { roof(.warm, false, big: false) }
                                .overlay(alignment: .topTrailing) { Mark(icon: Glyph.plus) }
                                .frame(height: 148)
                        }
                        .buttonStyle(Shrink())
                        .accessibilityLabel("Pair \(f.name)")
                    }
                    add
                }
                foot.padding(.top, 14)
            }
            .padding(.horizontal, 18).padding(.top, 18)
        }
        .animation(.easeOut(duration: 0.2), value: editing)
        .animation(.easeOut(duration: 0.25), value: home.tvs)
        .animation(.easeOut(duration: 0.25), value: finder.found)
    }

    // MARK: - One TV

    private func card(_ t: Tv, big: Bool) -> some View {
        let now = home.now(t), away = home.answers[t.id] == false
        return Button {
            Feel.press()
            if editing {
                home.asks = .forget(t)
            } else {
                home.use(t)
                home.go(to: .remote)
            }
        } label: {
            PictureCard(title: t.name, line: words(t, now, away), radius: big ? 26 : 22, pad: big ? 20 : 15, name: big ? 27 : 20, small: big ? .subheadline.weight(.medium) : .footnote.weight(.medium)) {
                if now.on, let art = now.art, !away {
                    TvPicture(tv: t, number: art, sign: now.sign)
                } else {
                    roof(away || now.asleep ? .night : t.sendOnly ? .warm : Sky.now(scheme) == .night ? .evening : .now(scheme), away || now.asleep, big: big)
                }
            }
            .overlay(alignment: .topTrailing) {
                if editing { Mark(icon: Glyph.x, fill: Look.bad, color: Look.ground) } else if big { Mark(icon: Glyph.check) }
            }
            .frame(height: big ? 206 : 148)
        }
        .buttonStyle(Shrink())
        .accessibilityLabel(editing ? "Forget \(t.name)" : "\(t.name), \(words(t, now, away))")
        .accessibilityAddTraits(big && !editing ? .isSelected : [])
    }

    private func roof(_ sky: Sky, _ asleep: Bool, big: Bool) -> some View {
        Rooftop(sky: sky, asleep: asleep, across: big ? 0.62 : 0.5, ridge: 0.62, size: 0.115 * 336 / 148)
    }

    private func words(_ t: Tv, _ now: Now, _ away: Bool) -> String {
        if away { return "Can’t reach it here" }
        if now.asleep { return "Asleep" }
        if now.on, now.what != "page" { return (now.live ? "On " : now.paused ? "Paused at " : "Playing ") + now.title }
        if t.sendOnly { return "Searches and links" }
        return home.answers[t.id] == nil ? "Looking for it" : "On"
    }

    private var add: some View {
        Button {
            Feel.press()
            home.add(true)
        } label: {
            VStack(spacing: 11) {
                Glyph(Glyph.plus, 23, 2.2).foregroundStyle(Look.lake).frame(width: 46, height: 46).background(Circle().fill(Look.fill))
                Text("Add a TV").font(.subheadline.weight(.semibold)).foregroundStyle(Look.text)
            }
            .frame(maxWidth: .infinity).frame(height: 148)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Look.card).overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Look.line, lineWidth: 1)))
        }
        .buttonStyle(Shrink())
        .accessibilityLabel("Add a TV")
    }

    private var foot: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("In any app, tap Share, then Tele, and it opens on the TV.").font(.footnote).foregroundStyle(Look.sub).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            Links()
        }
    }
}

/// Help and privacy, on Qwerno's site.
struct Links: View {
    var body: some View {
        HStack(spacing: 0) {
            Link("Help", destination: URL(string: "https://qwerno.com/support")!).padding(.horizontal, 4).padding(.trailing, 14).frame(minHeight: 44)
            Link("Privacy", destination: URL(string: "https://qwerno.com/privacy")!).padding(.trailing, 18).frame(minHeight: 44)
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").fontWeight(.regular).foregroundStyle(Look.label)
            Spacer(minLength: 0)
        }
        .font(.footnote.weight(.semibold)).foregroundStyle(Look.lake)
    }
}
