import SwiftUI

/// His TVs as pictures: the one in use large on top, the others by whether they're on, asleep or out of reach; each is drawn as the
/// device it is, with what's on it on its screen (`DevicePicture`), or as a place of its own on a `Street`. New ones on this Wi-Fi to
/// pair, and a plot to add one. Edit: a pencil on each, for another picture, and a cross, to forget it.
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
            let places = Places.of(home.tvs), small = home.tvs.filter { $0.id != remote.tv?.id }, others = home.others
            let next = Places.next(places, others.map { ($0.id, $0.name) })
            VStack(alignment: .leading, spacing: 12) {
                if let t = home.tvs.first(where: { $0.id == remote.tv?.id }) {
                    card(t, places[t.id] ?? 0, 0)
                    showing(t)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(Array(small.enumerated()), id: \.element.id) { i, t in card(t, places[t.id] ?? 0, 1 + i) }
                    ForEach(Array(others.enumerated()), id: \.element.id) { i, f in
                        Button {
                            Feel.press()
                            home.pair(f)
                        } label: {
                            let place = next[f.id] ?? 0
                            PictureCard(title: f.name, line: "Tap to pair", radius: 22, pad: 15, name: 20, street: true, device: Places.isDevice(place)) {
                                if Places.isDevice(place) {
                                    DevicePicture(place: place, light: .now(scheme))
                                } else {
                                    Street(place: place, light: .now(scheme), lit: false, at: 1 + small.count + i) // its lights come on once it's his
                                }
                            }
                            .overlay(alignment: .topTrailing) { Mark(icon: Glyph.plus) }
                            .frame(height: 148)
                        }
                        .buttonStyle(Shrink())
                        .accessibilityLabel("Pair \(f.name)")
                    }
                    add(1 + small.count + others.count)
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

    /// `at`: the how-manieth it is (0: the one in use, the large one).
    private func card(_ t: Tv, _ place: Int, _ at: Int) -> some View {
        let now = home.now(t), away = home.answers[t.id] == false, big = at == 0
        let film = now.on && now.art != nil && !away, dim = away || now.asleep
        let device = Places.isDevice(place), full = film && !device && !editing // a device shows it on its own screen; while he edits, its place shows
        return Button {
            Feel.press()
            if editing {
                home.asks = .look(t, place)
            } else {
                home.use(t)
                home.go(to: .remote)
            }
        } label: {
            PictureCard(title: t.name, line: words(t, now, away), radius: big ? 26 : 22, pad: big ? 20 : 15, name: big ? 27 : 20, small: big ? .subheadline.weight(.medium) : .footnote.weight(.medium), street: !full, device: device) {
                if device {
                    DevicePicture(place: place, light: dim || home.answers[t.id] == nil ? .night : .now(scheme), tv: t, art: film ? now.art : nil, sign: now.sign, bird: big)
                } else if full, let art = now.art {
                    TvPicture(tv: t, number: art, sign: now.sign)
                } else {
                    Street(place: place, light: dim ? .night : .now(scheme), lit: !dim && home.answers[t.id] != nil, bird: big, at: at)
                }
            }
            .overlay(alignment: .topTrailing) {
                if !editing, big, full { Mark(icon: Glyph.bird, size: 20) } // on the street it sits on the TV's own place
            }
            .overlay(alignment: .topLeading) {
                if editing { Mark(icon: Glyph.edit, fill: Color(hex: 0x0E1512).opacity(0.55), color: Look.onPicture, size: 17, line: 2.1) }
            }
            .frame(height: big ? 206 : 148)
        }
        .buttonStyle(Shrink())
        .accessibilityLabel(editing ? "Change \(t.name)" : "\(t.name), \(words(t, now, away))")
        .accessibilityAddTraits(big && !editing ? .isSelected : [])
        .overlay(alignment: .topTrailing) {
            if editing {
                Button {
                    Feel.press()
                    home.asks = .forget(t)
                } label: { Mark(icon: Glyph.x, fill: Look.bad, color: Look.ground).contentShape(Rectangle()) }
                    .buttonStyle(Shrink())
                    .accessibilityLabel("Forget \(t.name)")
            }
        }
    }

    private func words(_ t: Tv, _ now: Now, _ away: Bool) -> String {
        if away { return "Can’t reach it here" }
        if now.asleep { return "Asleep" }
        if now.on, now.what != "page" { return (now.live ? "On " : now.paused ? "Paused at " : "Playing ") + now.title }
        if t.sendOnly { return "Searches and links" }
        return home.answers[t.id] == nil ? "Looking for it" : "On"
    }

    /// "Show my screen", under the TV it goes to.
    private func showing(_ t: Tv) -> some View {
        let on = home.shows(on: t)
        return ShowButton(tv: t) {
            HStack(spacing: 10) {
                Glyph(Glyph.show, 20).foregroundStyle(on ? Look.ink : Look.lake)
                Text(on ? "Stop showing my screen" : "Show my screen").font(.callout.weight(.semibold)).foregroundStyle(on ? Look.ink : Look.text).lineLimit(1)
            }
            .padding(.horizontal, 17).frame(maxWidth: .infinity, minHeight: 52)
            .background(Capsule().fill(on ? Look.lake : Look.fill))
            .contentShape(Capsule())
        }
    }

    /// A plot with room for one more.
    private func add(_ at: Int) -> some View {
        Button {
            Feel.press()
            home.add(true)
        } label: {
            PictureCard(title: "Add a TV", radius: 22, pad: 15, name: 20, street: true) { Street(place: nil, light: .now(scheme), at: at) }.frame(height: 148)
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
