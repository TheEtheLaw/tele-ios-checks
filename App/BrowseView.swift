import SwiftUI
import UIKit

/// What to watch: a box for a search or a link; then what the TV has for him: what he can go on with, and its picks for him. As he types,
/// what the TV's own search finds shows here, on this iPhone alone: a title opens its page here (`TitleView`), a video or a channel plays
/// on the TV. The words or the link itself can always be sent to the TV, the first line under the box.
struct BrowseView: View {
    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var remote: RemoteModel
    @EnvironmentObject private var finding: Finding
    @FocusState private var focused: Bool

    private var tvName: String { remote.tv?.name ?? "the TV" }

    var body: some View {
        ScrollPage(title: "What to watch") { EmptyView() } content: {
            field.padding(.horizontal, 18).padding(.top, 16)
            if let a = home.answer {
                VStack(alignment: .leading, spacing: 1) {
                    if !a.name.isEmpty { Text(a.name).font(.headline).foregroundStyle(Look.text) }
                    Text(a.said).font(.subheadline).foregroundStyle(a.bad ? Look.bad : Look.sub)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 22).padding(.top, 14)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("answer")
                .transition(.opacity)
                if let link = a.show, let t = remote.tv { byScreen(t, link) }
            }
            if finding.trimmed.isEmpty { shelf } else { looking }
        }
        .animation(.easeOut(duration: 0.2), value: home.answer)
        .animation(.easeOut(duration: 0.18), value: finding.came)
    }

    private var field: some View {
        HStack(spacing: 12) {
            Glyph(Glyph.search, 21, 2.2).foregroundStyle(Look.lake)
            TextField("", text: $finding.typed, prompt: Text("Search, or paste a link").foregroundStyle(Look.label))
                .focused($focused)
                .font(.body).foregroundStyle(Look.text)
                .autocorrectionDisabled()
                .submitLabel(looks ? .search : .send)
                .onSubmit { if looks { finding.look(now: true) } else { send() } }
                .accessibilityIdentifier("search")
            if finding.typed.isEmpty {
                Paste { s in
                    finding.typed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !looks { send() }
                }
                .frame(width: 76, height: 40)
            } else {
                RoundButton(icon: Glyph.x, name: "Clear", size: 40, iconSize: 18, color: Look.sub) {
                    finding.typed = ""
                    focused = true
                }
            }
        }
        .padding(.leading, 19).padding(.trailing, 8).frame(height: 56)
        .background(Capsule().fill(Look.card).overlay(Capsule().strokeBorder(Look.line, lineWidth: 1)))
        .contentShape(Capsule())
        .onTapGesture { focused = true }
    }

    /// What this iPhone can do for a link the TV can't get by itself: its own screen on the TV, and the link open here.
    private func byScreen(_ t: Tv, _ link: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ShowButton(tv: t, link: link) {
                HStack(spacing: 10) {
                    Glyph(Glyph.show, 20)
                    Text(ShowButton<EmptyView>.showIt).font(.callout.weight(.semibold)).lineLimit(1)
                }
                .foregroundStyle(Look.ink).padding(.horizontal, 19).frame(minHeight: 50)
                .background(Capsule().fill(Look.lake))
                .contentShape(Capsule())
            }
            if !home.shows(on: t) {
                Text("Tap Start Broadcast, then anywhere outside Apple’s sheet. The link opens here, and \(t.name) shows it.")
                    .font(.footnote).foregroundStyle(Look.sub).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 18).padding(.top, 12)
        .transition(.opacity)
    }

    /// The words or the link itself, to the TV.
    private func send() {
        let words = finding.trimmed
        guard !words.isEmpty else { return }
        focused = false
        Task {
            if await home.send(words), finding.trimmed == words { finding.typed = "" }
        }
    }

    // MARK: - Looking for something

    /// What's typed is looked for here; if not, Enter sends it: it's a link, or none of his TVs can look things up.
    private var looks: Bool { !finding.isLink && finding.able }

    private var sends: String { finding.isLink ? "Send this link to \(tvName)" : "Send “\(finding.trimmed)” to \(tvName)" }

    @ViewBuilder private var looking: some View {
        Button {
            Feel.press()
            send()
        } label: {
            HStack(spacing: 12) {
                Glyph(Glyph.send, 19, 2.2).foregroundStyle(Look.lake).frame(width: 36, height: 36).background(Circle().fill(Look.fill))
                Text(sends).font(.subheadline.weight(.medium)).foregroundStyle(Look.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.leading, 10).padding(.trailing, 14).frame(height: 54)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Look.card).overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Look.line, lineWidth: 1)))
        }
        .buttonStyle(Shrink())
        .disabled(home.sending)
        .accessibilityIdentifier("send it")
        .padding(.horizontal, 18).padding(.top, 12)
        if looks {
            ScrollView(.horizontal) {
                HStack(spacing: 8) { ForEach(Finding.Kind.allCases) { k in Chip(name: k.name, on: k == finding.kind) { finding.kind = k } } }.padding(.horizontal, 18)
            }
            .scrollIndicators(.hidden)
            .padding(.top, 14)
            if nothing {
                note(lost.map { "Couldn’t reach \($0). Is it on, and is this iPhone on its Wi-Fi?" } ?? (finding.waits("tube") ? "No movies, shows or channels by that name." : "Nothing by that name."))
            }
            VStack(alignment: .leading, spacing: 0) { ForEach(finding.kind.parts, id: \.self) { part($0) } }
                .opacity(finding.old ? 0.4 : 1)
        } else if !finding.isLink, remote.tv?.sendOnly == false {
            note("\(tvName) can’t look things up for a phone yet: it needs the newest Tele. The line above sends your words to it.")
        }
    }

    @ViewBuilder private func part(_ p: String) -> some View {
        if let g = finding.got[p] {
            ForEach((g.finds?.rows ?? []).filter { shows($0) }) { r in
                FoundRow(row: r, tv: g.tv, most: finding.kind == .all ? 4 : 40, down: p == "tube+", more: { finding.more(p) }) { i in
                    focused = false
                    if r.kind == .poster { finding.open(i, from: g.tv) } else { home.play(i.id, i.title) }
                }
            }
        } else if finding.waits(p) {
            if !nothing || lost == nil { tubeLine } // (out of reach, Tube is no nearer)
        } else if p == "titles" {
            waiting(finding.kind == .shows ? "Shows" : "Movies", 108, 162, 4)
        } else if p.hasPrefix("tube") {
            waiting("Tube", 200, 112, 3)
        }
    }

    /// Where Tube's rows go, before he presses Search: a button that does.
    @ViewBuilder private var tubeLine: some View {
        if !finding.words.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Tube").font(.headline.weight(.bold)).foregroundStyle(Look.text).padding(.leading, 20).accessibilityAddTraits(.isHeader)
                Button("Search Tube for “\(finding.words)”") {
                    focused = false
                    finding.searchTube()
                }
                .buttonStyle(Pill()).lineLimit(1).truncationMode(.middle).padding(.horizontal, 18)
            }
            .padding(.top, 20)
        }
    }

    /// Movies and Shows show their own rows of what was found by name; "funny movies" finds rows named so.
    private func shows(_ r: Finds.Row) -> Bool {
        switch finding.kind {
        case .movies: return r.items.first?.isMovie == true
        case .shows: return r.items.first?.isShow == true
        default: return true
        }
    }

    private func waiting(_ name: String, _ w: CGFloat, _ h: CGFloat, _ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name).font(.headline.weight(.bold)).foregroundStyle(Look.text).padding(.leading, 20)
            HStack(spacing: 12) { ForEach(0..<n, id: \.self) { _ in RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Look.tile).frame(width: w, height: h) } }
                .padding(.leading, 18).frame(maxWidth: .infinity, alignment: .leading).clipped()
        }
        .padding(.top, 20)
        .accessibilityHidden(true)
    }

    /// What was asked for came back, and there's nothing in it (Tube may still wait for Search).
    private var nothing: Bool {
        guard finding.done, finding.kind != .tube || !finding.waits("tube") else { return false }
        return finding.kind.parts.allSatisfy { p in !(finding.got[p]?.finds?.rows ?? []).contains { shows($0) } }
    }

    /// The TV that couldn't be reached, when none could.
    private var lost: String? { finding.got.values.contains { $0.finds != nil } ? nil : finding.got.values.first { $0.away }?.tv.name }

    private func note(_ words: String) -> some View {
        Text(words).font(.subheadline).foregroundStyle(Look.sub).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 22).padding(.top, 24)
    }

    // MARK: - The TV's shelf

    @ViewBuilder private var shelf: some View {
        if let s = home.shelf {
            ForEach(s.rows) { r in
                row(r.name) {
                    ForEach(r.items) { i in
                        Button {
                            Feel.press()
                            home.open(i)
                        } label: {
                            PictureCard(title: i.title, line: r.wide ? i.line : i.why, done: r.wide ? i.done : nil, radius: r.wide ? 20 : 18, pad: r.wide ? 14 : 12, name: r.wide ? 19 : 18.5, lines: r.wide ? 2 : 4, under: r.wide ? 1 : 3) {
                                TvPicture(tv: remote.tv, number: i.art)
                            }
                            .frame(width: r.wide ? 252 : 134, height: r.wide ? 150 : 202)
                        }
                        .buttonStyle(Shrink())
                        .accessibilityHint("Opens it on \(remote.tv?.name ?? "the TV")")
                    }
                }
            }
            if s.rows.isEmpty {
                Text(empty).font(.subheadline).foregroundStyle(Look.sub).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 22).padding(.top, 24)
            }
        } else {
            row("Continue watching") { ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Look.tile).frame(width: 252, height: 150) } }
            row("For you") { ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Look.tile).frame(width: 134, height: 202) } }
        }
    }

    private func row<Items: View>(_ name: String, @ViewBuilder _ items: () -> Items) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name).font(.headline.weight(.bold)).foregroundStyle(Look.text).padding(.leading, 20).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) { items() }.padding(.horizontal, 18)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.top, 26)
    }

    private var empty: String {
        let name = tvName
        if home.shelfAway { return "Couldn’t reach \(name). Is it on, and is this iPhone on its Wi-Fi?" }
        if remote.tv?.sendOnly == true { return "Search here, or share something from another app with Tele: it opens on \(name)." }
        return "\(name) has nothing to show here yet. Once it has the newest Tele, what you’re watching and its picks for you come here."
    }
}

/// iOS's own Paste button: it needs no question before it reads what was copied.
struct Paste: UIViewRepresentable {
    let got: (String) -> Void

    func makeCoordinator() -> Target { Target() }

    func makeUIView(context: Context) -> UIPasteControl {
        let c = UIPasteControl.Configuration()
        c.displayMode = .labelOnly
        c.cornerStyle = .capsule
        c.baseForegroundColor = UIColor(Look.text)
        c.baseBackgroundColor = UIColor(Look.fill)
        let p = UIPasteControl(configuration: c)
        p.target = context.coordinator
        return p
    }

    func updateUIView(_ p: UIPasteControl, context: Context) { context.coordinator.got = got }

    func sizeThatFits(_ size: ProposedViewSize, uiView: UIPasteControl, context: Context) -> CGSize? {
        CGSize(width: size.width ?? 76, height: size.height ?? 40)
    }

    final class Target: UIResponder {
        var got: (String) -> Void = { _ in }

        override init() {
            super.init()
            pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        }

        override func paste(itemProviders: [NSItemProvider]) {
            guard let p = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
            _ = p.loadObject(ofClass: NSString.self) { [weak self] s, _ in
                guard let s = s as? String, !s.isEmpty else { return }
                DispatchQueue.main.async { [weak self] in self?.got(s) }
            }
        }
    }
}
