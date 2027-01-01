import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Share, then Tele, in any app: a sheet that sends the link or the words to the TV, says what the TV did, and goes
/// by itself.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(Look.ground)
        model.over = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        let h = UIHostingController(rootView: ShareSheet(model: model))
        h.view.frame = view.bounds
        h.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(h)
        view.addSubview(h.view)
        h.didMove(toParent: self)
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        Task { model.start(await Shared.read(items)) }
    }
}

/// What was shared: a link, words, or both, with a title when the app gave one.
struct Shared {
    var text = ""
    var subject: String?

    var isEmpty: Bool { (text + (subject ?? "")).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// A line of it, for the sheet.
    var line: String { subject.flatMap { $0.isEmpty ? nil : $0 } ?? text }

    static func read(_ items: [NSExtensionItem]) async -> Shared {
        var links = [String](), words = [String](), title: String?
        for i in items {
            title = title ?? i.attributedTitle?.string
            for a in i.attachments ?? [] {
                if a.hasItemConformingToTypeIdentifier(UTType.url.identifier), !a.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    if let s = await string(a, .url) { links.append(s) }
                } else if a.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let s = await string(a, .plainText) { words.append(s) }
                }
            }
            // Safari gives the page's title this way; apps that share words give them here too.
            if let s = i.attributedContentText?.string, !s.isEmpty, !words.contains(s), !links.contains(s) {
                if links.isEmpty && words.isEmpty { words.append(s) } else { title = title ?? s }
            }
        }
        let said = words.joined(separator: "\n")
        var s = Shared()
        s.text = ([said] + links.filter { !said.contains($0) }).filter { !$0.isEmpty }.joined(separator: "\n")
        s.subject = title
        return s
    }

    private static func string(_ a: NSItemProvider, _ type: UTType) async -> String? {
        await withCheckedContinuation { k in
            a.loadItem(forTypeIdentifier: type.identifier, options: nil) { v, _ in
                switch v {
                case let u as URL: k.resume(returning: u.absoluteString)
                case let s as String: k.resume(returning: s)
                case let d as Data: k.resume(returning: String(data: d, encoding: .utf8))
                case let s as NSAttributedString: k.resume(returning: s.string)
                default: k.resume(returning: nil)
                }
            }
        }
    }
}

@MainActor
final class ShareModel: ObservableObject {
    enum Step: Equatable {
        case reading
        /// More than one TV: which one.
        case choosing([Tv])
        case sending(Tv)
        /// The TV's answer, or what went wrong (`again`: it's worth trying once more).
        case said(title: String, line: String, ok: Bool, again: Tv?)
    }

    @Published private(set) var step = Step.reading
    @Published private(set) var what = Shared()
    var over: () -> Void = {}
    private var job: Task<Void, Never>?

    func start(_ s: Shared) {
        what = s
        let tvs = Store.shared.read().inOrder
        if s.isEmpty {
            step = .said(title: "Nothing to send", line: "That share had no words or link in it.", ok: false, again: nil)
        } else if tvs.isEmpty {
            step = .said(title: "Pair a TV first", line: "Open Tele on this iPhone and pick your TV. Then share this again.", ok: false, again: nil)
        } else if tvs.count == 1 {
            send(tvs[0])
        } else {
            step = .choosing(tvs)
        }
    }

    func send(_ tv: Tv) {
        step = .sending(tv)
        job = Task {
            do {
                let d = try await TvLink.send(tv, text: what.text, subject: what.subject, share: true)
                let a = Words.answer(d, tv.name)
                // (Only the app can start this iPhone's screen: the link waits on the TV for it.)
                step = .said(title: a.title, line: d.kept ? a.line + " Open Tele to show it from this iPhone." : a.line, ok: a.ok, again: nil)
                UINotificationFeedbackGenerator().notificationOccurred(d.ok ? .success : .warning)
                guard d.ok else { return }
                try? await Task.sleep(nanoseconds: 2_600_000_000)
                close()
            } catch {
                var again: Tv? = tv
                if case LinkError.refused(_, "unpaired") = error { again = nil }
                step = .said(title: "Not sent", line: Words.why(error, tv.name), ok: false, again: again)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    func close() {
        job?.cancel()
        over()
        over = {}
    }
}

struct ShareSheet: View {
    @ObservedObject var model: ShareModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                RoundButton(icon: Glyph.x, name: "Close") { model.close() }
            }
            Spacer(minLength: 12)
            Emblem(mood: mood).frame(width: 230, height: 150)
            VStack(spacing: 6) {
                Text(title).font(Look.serif(29.5)).tracking(-0.4).foregroundStyle(Look.text).lineLimit(3).minimumScaleFactor(0.8)
                if !line.isEmpty { Text(line).font(.callout).foregroundStyle(bad ? Look.bad : Look.sub).lineLimit(4) }
            }
            .multilineTextAlignment(.center)
            .padding(.top, 30)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("share words")
            buttons.frame(maxWidth: 340).padding(.top, 26)
            Spacer(minLength: 12)
            Spacer(minLength: 0) // a little above the middle
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Look.ground.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .animation(.easeOut(duration: 0.2), value: model.step)
    }

    private var title: String {
        switch model.step {
        case .reading: return "One moment…"
        case .choosing: return "Send to which TV?"
        case .sending(let t): return "Sending to \(t.name)…"
        case .said(let title, _, _, _): return title
        }
    }

    private var line: String {
        switch model.step {
        case .reading: return ""
        case .choosing, .sending: return model.what.line
        case .said(_, let line, _, _): return line
        }
    }

    private var bad: Bool {
        if case .said(_, _, false, _) = model.step { return true }
        return false
    }

    private var mood: Emblem.Mood {
        switch model.step {
        case .reading, .sending: return .busy
        case .choosing: return .still
        case .said(_, _, let ok, _): return ok ? .done : .trouble
        }
    }

    @ViewBuilder private var buttons: some View {
        switch model.step {
        case .choosing(let tvs):
            VStack(spacing: 10) {
                ForEach(tvs) { t in
                    Button { model.send(t) } label: {
                        HStack(spacing: 13) {
                            Glyph(Glyph.tv, 22).foregroundStyle(Look.lake)
                            Text(t.name)
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(Pill(height: 52, wide: true))
                    .accessibilityLabel(t.name)
                }
            }
        case .said(_, _, false, let again?):
            Button("Try again") { model.send(again) }.buttonStyle(Pill(main: true, height: 52, wide: true))
        default:
            EmptyView()
        }
    }
}
