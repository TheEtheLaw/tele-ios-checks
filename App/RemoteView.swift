import SwiftUI

/// The remote's page: what's on the TV on top (its picture, its name, where it is, to be moved), the keys under it as one face, the
/// volume, and the TV's name and power in the corners. With nothing on, the rooftop and a greeting.
struct RemoteView: View {
    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var remote: RemoteModel
    @EnvironmentObject private var finder: Finder
    @Environment(\.colorScheme) private var scheme
    @State private var face: CGFloat = 1
    @State private var hops = 0
    @State private var high: CGFloat = 62
    /// Where the finger has the film (ms).
    @State private var dragged: Int64?

    /// How the page's height is shared out: on a short iPhone the keys and the picture are a little smaller.
    private struct Sizes {
        let column, plate, hero: CGFloat

        init(_ s: CGSize, top: CGFloat, foot: CGFloat, keys: Bool) {
            column = min(s.width, 480)
            let over = s.height - foot - 12 - 56 - 12 // the plate's foot
            plate = min((column - 36) * Face.shape.height / Face.shape.width, max(190, over - top - 228))
            hero = max(1, (keys ? over - plate : s.height - foot - 12) - 32)
        }
    }

    /// What the top says: what's on, or how the TV is, and what to do about it.
    private struct Saying {
        var title: String
        /// nil: the film's own, by the clock.
        var line: String?
        var ask: String?
        var bad = false
    }

    var body: some View {
        GeometryReader { g in
            let now = home.now(remote.tv), says = saying(now), keys = remote.state != .sendOnly
            let z = Sizes(g.size, top: home.edges.top, foot: home.foot, keys: keys), film = says.line == nil
            ZStack(alignment: .top) {
                Hero(tv: remote.tv, art: film ? now.art : nil, sign: now.sign, sky: asleep ? .night : keys ? .now(scheme) : .warm, asleep: asleep, face: face, hops: hops, high: high) { home.darkTop = $0 }
                    .frame(height: z.hero)
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: 1)) { _ in
                        VStack(alignment: .leading, spacing: 0) { top(says, now) }
                    }
                    if let ask = says.ask {
                        Button(ask) { help() }.buttonStyle(Pill(main: true, height: 48)).padding(.leading, 4).padding(.top, 14).padding(.bottom, 16)
                    } else {
                        Transport(now: film ? now : nil) { press($0, $1) }
                            .opacity(film || remote.state == .on && !Front.isHome(remote.front) ? 1 : 0.5)
                            .padding(.bottom, 12)
                    }
                    if keys {
                        Plate(press: { press($0, $1) }, type: { remote.openTyping() }).frame(height: z.plate).opacity(bright ? 1 : 0.55)
                        VolumeBar(volume: remote.volume, wanted: remote.wanted, press: { press($0, .short) }, drag: { remote.drag(to: $0, over: $1) }).opacity(bright ? 1 : 0.55).padding(.top, 12)
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, home.foot + 12)
                .frame(width: z.column)
                corners(room: g.size.height > 720).padding(.horizontal, 18).padding(.top, home.edges.top + (home.edges.top > 50 ? 6 : 10)).frame(width: z.column)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .top)
            .animation(.easeOut(duration: 0.2), value: remote.state)
        }
    }

    private var asleep: Bool { remote.state == .asleep }
    /// Whether the keys have a TV to go to; while it connects they look it already.
    private var bright: Bool { remote.state == .on || remote.state == .connecting }

    // MARK: - What's on

    private func saying(_ now: Now) -> Saying {
        let name = remote.tv?.name ?? ""
        if home.shows(on: remote.tv) {
            guard home.show.seen else { return Saying(title: "Showing your screen", line: "Waiting for \(name)…", ask: "Stop") }
            return Saying(title: "Your screen is on the TV", line: "Open anything on this iPhone and it shows there, with its sound. Turn this iPhone’s own volume down.", ask: "Stop")
        }
        switch remote.state {
        case .trouble(let why): return Saying(title: "Can’t reach it", line: why, bad: true)
        case .needsPairing: return Saying(title: "One more code", line: "The TV’s own remote wants one too, just this once.", ask: "Show the code")
        case .changed: return Saying(title: "Its remote changed", line: "A different remote answered at \(name)’s address. It may have been reset.", ask: "Pair it again")
        case .sendOnly: return Saying(title: name, line: "It takes searches and links from this iPhone, and keeps its keys to its own remote.", ask: "Search on it")
        case .asleep: return Saying(title: "Asleep", line: "Power wakes it up")
        case .on, .connecting: break
        }
        if now.on { return Saying(title: now.title) }
        let other = remote.state == .on && !Front.isHome(remote.front) // another app is up
        if other, let app = Front.name(remote.front) { return Saying(title: app, line: "Open on \(name)") }
        return Saying(title: Sky.greeting, line: remote.state == .connecting ? "Connecting…" : other || !now.known ? "Ready" : "Nothing’s playing")
    }

    /// The name, the line under it and where the film is, up from the keys.
    @ViewBuilder private func top(_ says: Saying, _ now: Now) -> some View {
        let at = dragged ?? now.at(HomeModel.clock), long = says.title.count > 21
        VStack(alignment: .leading, spacing: 3) {
            Text(says.title).font(Look.serif(long ? 27 : 33)).tracking(-0.4).foregroundStyle(Look.text).lineLimit(2).minimumScaleFactor(0.85)
                .shadow(color: Look.halo, radius: 12, y: 1).shadow(color: Look.halo, radius: 4)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("title")
            Text(says.line ?? now.words(at: at)).font(.subheadline).monospacedDigit().foregroundStyle(says.bad ? Look.bad : Look.sub).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .shadow(color: Look.halo, radius: 8).shadow(color: Look.halo, radius: 3)
                .accessibilityIdentifier("line")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        if says.line == nil, now.hasPlace {
            Track(at: at, length: now.length, movable: now.seek, dragged: $dragged) { home.seek($0) }.padding(.horizontal, 4).padding(.bottom, -1)
        } else {
            Color.clear.frame(height: 9)
        }
    }

    // MARK: - The corners

    /// `room`: there's some under them (on a short iPhone the film's name is right there).
    private func corners(room: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    Feel.press()
                    home.go(to: .tvs)
                } label: {
                    HStack(spacing: 8) {
                        Glyph(Glyph.tv, 20)
                        Text(remote.tv?.name ?? "").font(.callout.weight(.semibold)).lineLimit(1)
                        Glyph(Glyph.down, 17, 2.3).opacity(0.7)
                    }
                    .foregroundStyle(Look.chipText)
                    .padding(.leading, 15).padding(.trailing, 12).frame(height: 44)
                    .background(Capsule().fill(Look.chip).overlay(Capsule().strokeBorder(Look.chipEdge, lineWidth: 1)))
                    .contentShape(Capsule())
                }
                .buttonStyle(Shrink())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(remote.tv?.name ?? "")
                .accessibilityValue(words)
                .accessibilityHint("Shows your TVs")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("tv")
                Spacer(minLength: 0)
                if let t = remote.tv {
                    let on = home.shows(on: t)
                    ShowButton(tv: t) {
                        Glyph(Glyph.show, 21, 2.2).foregroundStyle(on ? Look.ink : Look.chipText).frame(width: 44, height: 44)
                            .background(Circle().fill(on ? Look.lake : Look.chip).overlay(Circle().strokeBorder(Look.chipEdge, lineWidth: on ? 0 : 1)))
                            .contentShape(Circle())
                    }
                }
                if remote.state != .sendOnly {
                    RoundButton(icon: Glyph.power, name: "Power", size: 44, iconSize: 21, fill: asleep ? Look.lake : Look.chip, color: asleep ? Look.ink : Look.chipText) { press(Key.power, .short) }
                        .overlay(Circle().strokeBorder(Look.chipEdge, lineWidth: asleep ? 0 : 1).allowsHitTesting(false))
                }
            }
            if room, let new = home.others.first(where: { !home.seen.contains($0.id) }) { // one he hasn't seen on the TVs' page
                Button("Pair \(new.name)") { home.pair(new) }.buttonStyle(Pill(height: 38))
            }
        }
    }

    /// How the TV is, for VoiceOver.
    private var words: String {
        switch remote.state {
        case .connecting: return "Connecting"
        case .on:
            let v = remote.volume
            return v.max > 0 ? v.muted ? "Connected, muted" : "Connected, volume \(v.percent(v.level))%" : "Connected"
        case .asleep: return "Asleep"
        case .trouble(let why): return why
        case .needsPairing, .changed: return "Its remote isn’t paired yet"
        case .sendOnly: return "Takes searches and links"
        }
    }

    // MARK: - Pressing

    private func press(_ key: Int, _ how: Atv.Press) {
        if how != .end { bird(key) }
        remote.press(key, how)
    }

    /// The bird hears the keys: it turns the way of an arrow, and hops on OK.
    private func bird(_ key: Int) {
        switch key {
        case Key.left, Key.right:
            withAnimation(.easeInOut(duration: 0.2)) { face = key == Key.left ? -1 : 1 }
        case Key.ok, Key.up:
            high = key == Key.ok ? 62 : 26
            hops += 1
        default: break
        }
    }

    /// What the state needs from him: the remote's code, or something to send.
    private func help() {
        guard let t = remote.tv else { return }
        if home.shows(on: t) { return home.stopShowing() }
        switch remote.state {
        case .needsPairing: home.pairRemote(t)
        case .changed: home.pairRemote(t, again: true)
        default: home.go(to: .browse)
        }
    }
}

/// Rewind, play or pause, forward. `now`: what's on, if the TV says (then it's a play or a pause).
private struct Transport: View {
    let now: Now?
    let press: (Int, Atv.Press) -> Void

    var body: some View {
        HStack(spacing: 26) {
            key(Glyph.rewind, "Rewind", 27, Key.rewind)
            key(now?.paused == false ? Glyph.pause : Glyph.play, now.map { $0.paused ? "Play" : "Pause" } ?? "Play or pause", 32, Key.playPause)
            key(Glyph.forward, "Forward", 27, Key.forward)
        }
        .frame(maxWidth: .infinity)
    }

    private func key(_ icon: String, _ name: String, _ size: CGFloat, _ code: Int) -> some View {
        Button {
            Feel.press()
            press(code, .short)
        } label: {
            Glyph(icon, size).foregroundStyle(Look.text).frame(width: 64, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(Shrink())
        .accessibilityLabel(name)
    }
}
