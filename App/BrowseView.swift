import SwiftUI
import UIKit

/// What to watch: a box for a search or a link, that opens on the TV; then what the TV has for him: what he can go on with, and tonight's
/// picks. A tap opens it there.
struct BrowseView: View {
    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var remote: RemoteModel
    @State private var text = ""
    @FocusState private var focused: Bool

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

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
            }
            shelf
        }
        .animation(.easeOut(duration: 0.2), value: home.answer)
    }

    private var field: some View {
        HStack(spacing: 12) {
            Glyph(Glyph.search, 21, 2.2).foregroundStyle(Look.lake)
            TextField("", text: $text, prompt: Text("Search, or paste a link").foregroundStyle(Look.label))
                .focused($focused)
                .font(.body).foregroundStyle(Look.text)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .onSubmit(send)
                .accessibilityIdentifier("search")
            if text.isEmpty {
                Paste { s in
                    text = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    send()
                }
                .frame(width: 76, height: 40)
            } else {
                Button("Send", action: send).buttonStyle(Pill(main: true)).disabled(home.sending || words.isEmpty)
            }
        }
        .padding(.leading, 19).padding(.trailing, 8).frame(height: 56)
        .background(Capsule().fill(Look.card).overlay(Capsule().strokeBorder(Look.line, lineWidth: 1)))
        .contentShape(Capsule())
        .onTapGesture { focused = true }
    }

    private func send() {
        guard !words.isEmpty else { return }
        focused = false
        Task { if await home.send(words) { text = "" } }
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
                            PictureCard(title: i.title, line: r.wide ? i.line : "", done: r.wide ? i.done : nil, radius: r.wide ? 20 : 18, pad: r.wide ? 14 : 12, name: r.wide ? 19 : 18.5, lines: r.wide ? 2 : 4) {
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
                Text(nothing).font(.subheadline).foregroundStyle(Look.sub).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 22).padding(.top, 24)
            }
        } else {
            row("Keep watching") { ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Look.tile).frame(width: 252, height: 150) } }
            row("Tonight") { ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Look.tile).frame(width: 134, height: 202) } }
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

    private var nothing: String {
        let name = remote.tv?.name ?? "the TV"
        if home.shelfAway { return "Couldn’t reach \(name). Is it on, and is this iPhone on its Wi-Fi?" }
        if remote.tv?.sendOnly == true { return "Search here, or share something from another app with Tele: it opens on \(name)." }
        return "\(name) has nothing to show here yet. Once it has the newest Tele, what you’re watching and tonight’s picks come here."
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
            _ = p.loadObject(ofClass: NSString.self) { s, _ in
                guard let s = s as? String, !s.isEmpty else { return }
                DispatchQueue.main.async { [weak self] in self?.got(s) }
            }
        }
    }
}
