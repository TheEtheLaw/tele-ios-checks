import SwiftUI

/// A film's or a show's page on this iPhone: what it is, Play on the TV (from where he stopped), a show's seasons and episodes, and more
/// like it. The TV's own screen stays as it is until something is played.
struct TitleView: View {
    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var remote: RemoteModel
    @EnvironmentObject private var finding: Finding
    @ObservedObject var title: TitleModel
    @State private var all = false
    @State private var scrolled = false

    private var tv: Tv? { remote.tv }

    var body: some View {
        ScrollView {
            ZStack(alignment: .top) {
                picture.frame(height: 352)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title.page?.title ?? title.item.title).font(Look.serif(34)).tracking(-0.5).foregroundStyle(Look.text).lineLimit(3).minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).accessibilityIdentifier("title name")
                        .padding(.horizontal, 22)
                    facts.padding(.horizontal, 22).padding(.top, 6)
                    if let p = title.page, !p.about.isEmpty {
                        Text(p.about).font(.callout).foregroundStyle(Look.text).lineLimit(all ? nil : 4).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 22).padding(.top, 13).onTapGesture { all.toggle() }
                    } else if title.page == nil, let w = title.why {
                        Text(w).font(.callout).foregroundStyle(Look.bad).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 22).padding(.top, 13)
                    }
                    buttons.padding(.horizontal, 18).padding(.top, 20)
                    seasons
                    episodes
                    like
                }
                .padding(.top, 244)
            }
            .padding(.bottom, home.foot + 18)
            .frame(maxWidth: 520).frame(maxWidth: .infinity)
            .onGeometryChange(for: Bool.self) { $0.frame(in: .named("title")).minY < -200 } action: { scrolled = $0 }
        }
        .coordinateSpace(name: "title")
        .scrollIndicators(.hidden)
        .overlay(alignment: .top) { // scrolled, the clock stays readable
            Look.ground.opacity(scrolled ? 0.94 : 0).frame(height: home.edges.top).allowsHitTesting(false).animation(.easeOut(duration: 0.18), value: scrolled)
        }
        .overlay(alignment: .topLeading) {
            RoundButton(icon: Glyph.back, name: "Back", fill: Look.chip, color: Look.chipText) { finding.close() }
                .padding(.leading, 18).padding(.top, home.edges.top + 12)
        }
        .onChange(of: scrolled, initial: true) { _, s in home.darkTop = !s }
        .animation(.easeOut(duration: 0.25), value: title.page)
        .animation(.easeOut(duration: 0.2), value: title.busy)
    }

    /// Its picture (the poster it was picked by until that's in), melting into the page.
    private var picture: some View {
        ZStack(alignment: .top) {
            TvPicture(tv: title.from, number: title.page?.art ?? title.item.art).id(title.page?.art ?? title.item.art ?? "").transition(.opacity)
            LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 96)
            LinearGradient(stops: [.init(color: Look.ground.opacity(0), location: 0.38), .init(color: Look.ground.opacity(0.42), location: 0.6), .init(color: Look.ground.opacity(0.88), location: 0.8),
                                   .init(color: Look.ground, location: 0.97)], startPoint: .top, endPoint: .bottom)
        }
        .accessibilityHidden(true)
    }

    private var facts: some View {
        HStack(spacing: 11) {
            Text(title.page?.facts.joined(separator: ", ") ?? title.item.line).lineLimit(1).minimumScaleFactor(0.8)
            if let r = title.page?.rating, !r.isEmpty {
                HStack(spacing: 4) {
                    Glyph(Glyph.star, 15).foregroundStyle(Color(hex: 0xC98A3A))
                    Text(r).fontWeight(.medium)
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("Rated \(r)")
            }
        }
        .font(.subheadline).foregroundStyle(Look.sub)
    }

    /// What the big button does: on with it, from the start, or a show's episode he's up to.
    private var play: String {
        let on = tv.map { " on \($0.name)" } ?? ""
        if tv?.sendOnly == true { return "Open\(on)" }
        guard let p = title.page else { return "Play\(on)" }
        if p.isShow, let u = p.up { return "\(u.fresh ? "Play" : "Continue") season \(u.season), episode \(u.episode)" }
        if p.done != nil { return p.left.isEmpty ? "Continue\(on)" : "Continue, \(p.left)" }
        return "Play\(on)"
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button {
                Feel.press()
                let u = title.page?.isShow == true ? title.page?.up : nil
                home.play(TitleInfo.play(title.id, season: u?.season, episode: u?.episode), title.page?.title ?? title.item.title)
            } label: {
                HStack(spacing: 10) {
                    Glyph(Glyph.play, 21)
                    Text(play).lineLimit(1).minimumScaleFactor(0.8)
                }
                .font(.body.weight(.semibold)).foregroundStyle(Look.ink).padding(.horizontal, 18).frame(maxWidth: .infinity).frame(height: 58)
                .background(Capsule().fill(Look.lake)).contentShape(Capsule())
            }
            .buttonStyle(Shrink())
            .accessibilityIdentifier("play it")
            HStack(spacing: 10) {
                Button {
                    Feel.press()
                    home.asks = .playOn
                } label: {
                    HStack(spacing: 8) {
                        Glyph(Glyph.tv, 19)
                        Text(tv?.name ?? "").lineLimit(1)
                        Glyph(Glyph.down, 16, 2.2).foregroundStyle(Look.sub)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(Pill(height: 46, wide: true))
                .accessibilityLabel("Play on \(tv?.name ?? ""). Pick another TV")
                .accessibilityIdentifier("play on")
                if tv?.sendOnly != true {
                    Button("Open its page") { home.open(title.id, title.page?.title ?? title.item.title) }.buttonStyle(Pill(height: 46, wide: true))
                        .accessibilityLabel("Open its page on \(tv?.name ?? "the TV")")
                }
            }
        }
    }

    @ViewBuilder private var seasons: some View {
        if let p = title.page, p.seasons.count > 1 {
            ScrollViewReader { s in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(p.seasons, id: \.self) { n in
                            Chip(name: "Season \(n)", on: n == title.season) { title.load(season: n) }.id(n)
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .scrollIndicators(.hidden)
                .onAppear { s.scrollTo(title.season, anchor: .center) }
            }
            .padding(.top, 20)
        }
    }

    private var episodes: some View {
        LazyVStack(spacing: 4) {
            ForEach(title.episodes) { e in
                let next = title.page?.up.map { $0.season == title.season && $0.episode == e.number } ?? false
                let name = e.title == "Episode \(e.number)" ? e.title : "\(e.number). \(e.title)"
                Button {
                    Feel.press()
                    home.play(TitleInfo.play(title.id, season: title.season, episode: e.number), title.page?.title ?? title.item.title)
                } label: {
                    HStack(spacing: 0) {
                        PictureCard(title: "", done: e.done, radius: 13, pad: 8, shaded: false) { TvPicture(tv: title.from, number: e.art) }
                            .frame(width: 112, height: 64).opacity(e.seen && !next ? 0.6 : 1)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Look.text).lineLimit(2).multilineTextAlignment(.leading)
                            Text(e.seen && e.done == nil ? (e.line.isEmpty ? "Seen" : "\(e.line), seen") : e.line).font(.footnote).foregroundStyle(Look.sub).lineLimit(1)
                        }
                        .padding(.leading, 13).padding(.trailing, 10)
                        Spacer(minLength: 0)
                        if !e.later {
                            Glyph(Glyph.play, 18).foregroundStyle(next ? Look.ink : Look.lake).frame(width: 40, height: 40).background(Circle().fill(next ? Look.lake : Look.fill))
                        }
                    }
                    .frame(minHeight: 78).contentShape(Rectangle())
                }
                .buttonStyle(Shrink())
                .disabled(e.later)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(e.later ? "Episode" : "Play episode") \(e.number)\(e.title == "Episode \(e.number)" ? "" : ", \(e.title)")\(e.line.isEmpty ? "" : ", \(e.line)")\(e.seen && e.done == nil ? ", seen" : "")")
                .accessibilityAddTraits(.isButton)
            }
            if title.page != nil, let w = title.why { Text(w).font(.subheadline).foregroundStyle(Look.bad).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8) }
        }
        .opacity(title.busy ? 0.4 : 1)
        .padding(.horizontal, 18).padding(.top, title.episodes.isEmpty ? 0 : 8)
    }

    @ViewBuilder private var like: some View {
        if let l = title.page?.like, !l.isEmpty {
            FoundRow(row: .init(name: "More like this", kind: .poster, items: l), tv: title.from) { finding.open($0, from: title.from) }
        }
    }
}

/// One of a few to pick from, side by side.
struct Chip: View {
    let name: String
    let on: Bool
    let pick: () -> Void

    var body: some View {
        Button {
            Feel.press()
            pick()
        } label: {
            Text(name).font(.subheadline.weight(on ? .bold : .medium)).foregroundStyle(on ? Look.onText : Look.text).lineLimit(1).fixedSize()
                .padding(.horizontal, 15).frame(height: 36).background(Capsule().fill(on ? Look.on : Look.fill)).contentShape(Capsule())
        }
        .buttonStyle(Shrink())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A row of what was found: films and shows by their posters, videos, or channels one under the other.
struct FoundRow: View {
    let row: Finds.Row
    let tv: Tv
    /// Of a list of channels, this many.
    var most = 40
    /// Videos one under the other, their words beside them (Tube picked: that's all there is).
    var down = false
    /// He's near the last of them, and there are more (`Finds.Row.next`).
    var more: () -> Void = {}
    let pick: (Finds.Item) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(row.name).font(.headline.weight(.bold)).foregroundStyle(Look.text).padding(.leading, 20).accessibilityAddTraits(.isHeader)
            if row.kind == .channel {
                VStack(spacing: 2) { ForEach(row.items.prefix(most)) { channel($0) } }.padding(.horizontal, 18).padding(.top, -4)
            } else if down {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(row.items) { i in line(i).onAppear { near(i) } }
                    if row.next > 0 { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Look.tile).frame(width: 152, height: 86).accessibilityHidden(true) }
                }
                .padding(.horizontal, 18)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(row.items) { i in card(i).onAppear { near(i) } }
                        if row.next > 0 { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Look.tile).frame(width: 200, height: 112).accessibilityHidden(true) }
                    }
                    .padding(.horizontal, 18)
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(.top, 20)
    }

    /// The next ones are asked for well before he's at the last of these.
    private func near(_ i: Finds.Item) {
        if row.next > 0, row.items.suffix(12).contains(where: { $0.id == i.id }) { more() }
    }

    /// A video's picture, with its length (or Live) in the corner; let go again once it's out of sight, so a long list stays light.
    private func picture(_ i: Finds.Item, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> some View {
        PictureCard(title: "", done: i.done, radius: radius, pad: 10, shaded: false) { TvPicture(tv: tv, number: i.art, brief: row.kind == .video) }
            .frame(width: w, height: h)
            .overlay(alignment: .bottomTrailing) {
                if i.live || !i.length.isEmpty {
                    Text(i.live ? "Live" : i.length).font(.caption.weight(.semibold)).foregroundStyle(Look.onPicture).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(hex: i.live ? 0xA6442E : 0x0A0E0C).opacity(i.live ? 0.94 : 0.78)))
                        .padding(7).padding(.bottom, i.done == nil ? 0 : 13)
                }
            }
    }

    private func line(_ i: Finds.Item) -> some View {
        let under = !i.by.isEmpty && i.line.hasPrefix(i.by + ", ") ? [i.by, String(i.line.dropFirst(i.by.count + 2))] : [i.line]
        return Button {
            Feel.press()
            pick(i)
        } label: {
            HStack(alignment: .top, spacing: 13) {
                picture(i, 152, 86, 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(i.title).font(.subheadline.weight(.semibold)).foregroundStyle(Look.text).lineLimit(3).multilineTextAlignment(.leading).padding(.bottom, 2)
                    ForEach(under.filter { !$0.isEmpty }, id: \.self) { Text($0).font(.footnote).foregroundStyle(Look.sub).lineLimit(under.count > 1 ? 1 : 2).multilineTextAlignment(.leading) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Shrink())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(i.line.isEmpty ? i.title : "\(i.title), \(i.line)")
        .accessibilityAddTraits(.isButton)
    }

    private func card(_ i: Finds.Item) -> some View {
        let video = row.kind == .video, w: CGFloat = video ? 200 : 108, h: CGFloat = video ? 112 : 162
        return Button {
            Feel.press()
            pick(i)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                picture(i, w, h, 16)
                Text(i.title).font(.footnote.weight(.semibold)).foregroundStyle(Look.text).lineLimit(video ? 2 : 1).multilineTextAlignment(.leading).padding(.top, 8)
                if !i.line.isEmpty { Text(i.line).font(.footnote).foregroundStyle(Look.sub).lineLimit(1) }
            }
            .frame(width: w, alignment: .leading)
        }
        .buttonStyle(Shrink())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(i.line.isEmpty ? i.title : "\(i.title), \(i.line)")
        .accessibilityAddTraits(.isButton)
    }

    private func channel(_ i: Finds.Item) -> some View {
        let line = [i.line, i.left].filter { !$0.isEmpty }.joined(separator: ", ")
        return Button {
            Feel.press()
            pick(i)
        } label: {
            HStack(spacing: 13) {
                ZStack {
                    Look.screen
                    Text(i.title).font(.caption2.weight(.medium)).foregroundStyle(Look.onPicture).multilineTextAlignment(.center).lineLimit(2).padding(.horizontal, 5)
                    if i.art != nil { TvPicture(tv: tv, number: i.art, quiet: true) }
                }
                .frame(width: 74, height: 46).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(i.title).font(.subheadline.weight(.semibold)).foregroundStyle(Look.text)
                    if !line.isEmpty { Text(line).font(.footnote).foregroundStyle(Look.sub) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Glyph(Glyph.play, 18).foregroundStyle(Look.lake).frame(width: 40, height: 40).background(Circle().fill(Look.fill))
            }
            .frame(minHeight: 58).contentShape(Rectangle())
        }
        .buttonStyle(Shrink())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.isEmpty ? i.title : "\(i.title), \(line)")
        .accessibilityAddTraits(.isButton)
    }
}

/// Another of his TVs to play on, and be the remote of.
struct PlayOnPanel: View {
    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var remote: RemoteModel

    var body: some View {
        Panel(title: "Play on", close: { home.asks = nil }) {
            VStack(spacing: 8) {
                ForEach(home.tvs) { t in
                    let me = t.id == remote.tv?.id
                    Button {
                        Feel.press()
                        home.asks = nil
                        if !me { home.use(t) }
                    } label: {
                        HStack(spacing: 14) {
                            Glyph(Glyph.tv, 22).foregroundStyle(me ? Look.onText : Look.lake)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(t.name).font(.body.weight(.semibold)).foregroundStyle(me ? Look.onText : Look.text)
                                Text(line(t)).font(.footnote).foregroundStyle(me ? Look.onText : Look.sub)
                            }
                            .lineLimit(1)
                            Spacer(minLength: 0)
                            if me { Glyph(Glyph.check, 20, 2.6).foregroundStyle(Look.onText) }
                        }
                        .padding(.horizontal, 18).frame(height: 66)
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(me ? Look.on : Look.card)
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(me ? Color.clear : Look.line, lineWidth: 1)))
                    }
                    .buttonStyle(Shrink())
                    .accessibilityAddTraits(me ? .isSelected : [])
                }
            }
        }
    }

    private func line(_ t: Tv) -> String {
        let n = home.now(t)
        if home.answers[t.id] == false { return "Can’t reach it here" }
        if t.sendOnly { return "Opens titles and videos" }
        if n.asleep { return "Asleep: it wakes up for it" }
        return n.on && n.what != "page" ? "Playing \(n.title)" : "On"
    }
}
