import Combine
import SwiftUI
import UIKit

/// Tele: this iPhone as the remote and keyboard of the TVs that run Tele, what to watch on them, and what's shared from other
/// apps sent to them (the Share sheet's part is Share/). One screen with three pages (`RootView`), in a window of its own so that
/// the clock and the battery on top can be dark or light by what's under them.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ app: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if DEBUG // the screen tests start with nothing kept
        if CommandLine.arguments.contains("-fresh") { Store.shared.clear() }
        #endif
        return true
    }

    func application(_ app: UIApplication, configurationForConnecting s: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: s.role)
        c.delegateClass = SceneDelegate.self
        return c
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let home = HomeModel()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: scene)
        w.rootViewController = Screen(home)
        w.backgroundColor = UIColor(Look.ground)
        w.tintColor = UIColor(Look.lake)
        window = w
        w.makeKeyAndVisible()
        home.edges = w.safeAreaInsets
    }

    func sceneDidBecomeActive(_ s: UIScene) { home.phase(.active) }
    func sceneWillResignActive(_ s: UIScene) { home.phase(.inactive) }
    func sceneDidEnterBackground(_ s: UIScene) { home.phase(.background) }
}

/// The app's one screen: it knows the edges the iPhone keeps for itself, and whether the clock over it is dark or light.
private final class Screen: UIHostingController<AnyView> {
    private let home: HomeModel
    private var watch: AnyCancellable?

    init(_ home: HomeModel) {
        self.home = home
        super.init(rootView: AnyView(RootView().environmentObject(home).environmentObject(home.remote).environmentObject(home.finder).environmentObject(home.finding)))
        view.backgroundColor = UIColor(Look.ground)
        watch = home.$lightClock.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.setNeedsStatusBarAppearanceUpdate() } // once it's changed
        }
    }

    @MainActor @available(*, unavailable) required dynamic init?(coder: NSCoder) { fatalError() }

    override var preferredStatusBarStyle: UIStatusBarStyle { home.lightClock ? .lightContent : .darkContent }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        edges()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        edges()
    }

    private func edges() {
        guard let e = view.window?.safeAreaInsets, e != home.edges else { return }
        home.edges = e
    }
}

/// The three pages with their tabs, and what comes over them: the TVs to pick from, a code to type, a panel at the foot.
struct RootView: View {
    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var remote: RemoteModel
    @EnvironmentObject private var finding: Finding
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            // One at a time, never one over another: what's under a page that scrolls would lose its touches.
            if let p = home.pairing {
                PairView(pairing: p).ignoresSafeArea().transition(.opacity)
            } else if home.picking {
                FindView().ignoresSafeArea().transition(.opacity)
            } else {
                pages.ignoresSafeArea().transition(.opacity)
            }
            panel
            toast
        }
        .background(Look.ground.ignoresSafeArea())
        .animation(.easeOut(duration: 0.2), value: home.picking)
        .animation(.easeOut(duration: 0.2), value: home.pairing?.id)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .tint(Look.lake)
        .onChange(of: lightClock, initial: true) { _, on in home.lightClock = on }
    }

    /// What's under the clock is dark.
    private var lightClock: Bool {
        if home.pairing != nil { return scheme == .dark }
        if home.picking { return Sky.now(scheme).dark }
        if home.page == .remote { return home.darkTop }
        return scheme == .dark || home.page == .browse && !finding.titles.isEmpty && home.darkTop
    }

    private var pages: some View {
        ZStack(alignment: .bottom) {
            switch home.page {
            case .remote: RemoteView().transition(.opacity)
            case .browse: // a title's page takes its place, never over it
                if let t = finding.titles.last { TitleView(title: t).id(ObjectIdentifier(t)).transition(.opacity) } else { BrowseView().transition(.opacity) }
            case .tvs: TvsView().transition(.opacity)
            }
            if home.page != .remote { // the pages that scroll fade out under the tabs
                LinearGradient(stops: [.init(color: Look.ground.opacity(0), location: 0), .init(color: Look.ground.opacity(0.85), location: 0.5), .init(color: Look.ground, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: home.foot + 26).allowsHitTesting(false)
            }
            Tabs(page: home.page) { home.go(to: $0) }
                .frame(maxWidth: 444).padding(.horizontal, 18).padding(.bottom, home.foot - 60)
        }
        .animation(.easeOut(duration: 0.18), value: home.page)
        .animation(.easeOut(duration: 0.2), value: finding.titles.count)
    }

    /// At the foot, over a veil: typing on the TV, an address, a question.
    @ViewBuilder private var panel: some View {
        ZStack(alignment: .bottom) {
            if remote.typing != nil || home.asks != nil {
                Look.shade.ignoresSafeArea().transition(.opacity)
                    .onTapGesture {
                        if remote.typing != nil { remote.closeTyping() } else { home.asks = nil }
                    }
                    .accessibilityHidden(true)
            }
            if remote.typing != nil {
                TypingPanel().transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let q = home.asks {
                Group {
                    switch q {
                    case .address: AddressPanel()
                    case .forget(let t): ForgetPanel(tv: t)
                    case .look(let t, let now): LookPanel(tv: t, now: now)
                    case .playOn: PlayOnPanel()
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.24), value: remote.typing != nil)
        .animation(.easeOut(duration: 0.24), value: home.asks)
    }

    /// Something said once, over the tabs.
    private var toast: some View {
        VStack {
            Spacer()
            if let s = home.said {
                Text(s).font(.subheadline.weight(.medium)).foregroundStyle(Look.ground).multilineTextAlignment(.center)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Look.text))
                    .padding(.horizontal, 18).padding(.bottom, home.pairing != nil || home.picking ? home.edges.bottom + 14 : home.foot + 14)
                    .transition(.opacity)
                    .accessibilityIdentifier("said")
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.18), value: home.said)
    }
}

/// The three pages at the foot, on one pill; what's chosen slides to its place.
struct Tabs: View {
    let page: HomeModel.Page
    let go: (HomeModel.Page) -> Void

    var body: some View {
        GeometryReader { g in
            let one = (g.size.width - 10) / 3
            ZStack(alignment: .leading) {
                Capsule().fill(Look.card).overlay(Capsule().strokeBorder(Look.line, lineWidth: 1))
                Capsule().fill(Look.on).frame(width: one, height: 50).offset(x: 5 + CGFloat(page.rawValue) * one)
                    .animation(.spring(duration: 0.32, bounce: 0.12), value: page)
                HStack(spacing: 0) {
                    ForEach(HomeModel.Page.allCases, id: \.self) { p in
                        Button {
                            Feel.press()
                            go(p)
                        } label: {
                            HStack(spacing: 8) {
                                Glyph(p.icon, 22)
                                Text(p.name).font(.system(size: 15, weight: p == page ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .foregroundStyle(p == page ? Look.onText : Look.sub)
                            .frame(width: one, height: 50).contentShape(Capsule())
                        }
                        .buttonStyle(Shrink())
                        .accessibilityLabel(p.name)
                        .accessibilityAddTraits(p == page ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 5)
            }
        }
        .frame(height: 60)
        .accessibilityElement(children: .contain)
    }
}

/// A panel from the foot of the page: its title, a cross, and what it's for.
struct Panel<Content: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                Text(title).font(Look.serif(25)).foregroundStyle(Look.text).lineLimit(2).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                RoundButton(icon: Glyph.x, name: "Close", act: close)
            }
            .padding(.leading, 6)
            content
        }
        .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 18)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous).fill(Look.ground)
                .overlay(UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous).strokeBorder(Look.line, lineWidth: 1))
                .padding(.bottom, -2)
                .ignoresSafeArea(edges: .bottom)
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// A box to type in, in a panel.
struct PanelField: View {
    let hint: String
    @Binding var text: String
    let id: String
    var keyboard = UIKeyboardType.default
    let submit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(hint).foregroundStyle(Look.label))
            .focused($focused)
            .font(.body).foregroundStyle(Look.text)
            .keyboardType(keyboard)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .submitLabel(.go)
            .onSubmit(submit)
            .padding(.horizontal, 20).frame(height: 58)
            .background(Capsule().fill(Look.card).overlay(Capsule().strokeBorder(Look.lake, lineWidth: 2)))
            .accessibilityIdentifier(id)
            .onAppear { focused = true }
    }
}

/// The iPhone as the TV's keyboard: what's typed here is typed on the TV.
struct TypingPanel: View {
    @EnvironmentObject private var remote: RemoteModel

    /// The TV's own name for the box, if it has one.
    private var hint: String {
        let l = remote.typing?.label ?? ""
        return l.isEmpty ? "What to type" : l
    }

    var body: some View {
        Panel(title: "Type on \(remote.tv?.name ?? "the TV")", close: { remote.closeTyping() }) {
            PanelField(hint: hint, text: $remote.typed, id: "typing", submit: { remote.enterTyped() })
            HStack(spacing: 10) {
                Button("Clear") { remote.typed = "" }.buttonStyle(Pill(height: 52, wide: true))
                Button("Enter") { remote.enterTyped() }.buttonStyle(Pill(main: true, height: 52, wide: true))
            }
        }
    }
}

/// A TV that wasn't found by itself.
struct AddressPanel: View {
    @EnvironmentObject private var home: HomeModel
    @State private var typed = ""
    @State private var odd = false

    var body: some View {
        Panel(title: "Add a TV by its address", close: { home.asks = nil }) {
            Text(odd ? "That isn’t an address like 192.168.1.8." : "On the TV, Settings, then Phone shows it under the code.")
                .font(.callout).foregroundStyle(odd ? Look.bad : Look.sub).padding(.horizontal, 6)
            PanelField(hint: "192.168.1.8", text: $typed, id: "address", keyboard: .numbersAndPunctuation) { next() }
            Button("Next") { next() }.buttonStyle(Pill(main: true, height: 52, wide: true))
        }
    }

    private func next() {
        guard let a = Address(typed: typed) else {
            odd = true
            return
        }
        home.asks = nil
        home.pair(at: a)
    }
}

/// Another picture for a TV, a device's or a place on the street; or forgetting it.
struct LookPanel: View {
    @EnvironmentObject private var home: HomeModel
    @Environment(\.colorScheme) private var scheme
    let tv: Tv
    let now: Int

    var body: some View {
        Panel(title: tv.name, close: { home.asks = nil }) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(Places.order, id: \.self) { p in
                    Button {
                        Feel.press()
                        home.asks = nil
                        if p != now { home.move(tv, to: p) }
                    } label: {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay {
                                if Places.isDevice(p) { DevicePicture(place: p, light: .now(scheme), bird: p == now) } else { Street(place: p, light: .now(scheme), bird: p == now, at: 1 + p) }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(p == now ? Look.lake : Color.white.opacity(0.08), lineWidth: p == now ? 3 : 1))
                            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(Shrink())
                    .accessibilityLabel(Places.names[p])
                    .accessibilityAddTraits(p == now ? .isSelected : [])
                }
            }
            Button("Forget this TV") { home.asks = .forget(tv) }.buttonStyle(Pill(height: 52, wide: true)).padding(.top, 4)
        }
    }
}

/// Before a TV is forgotten.
struct ForgetPanel: View {
    @EnvironmentObject private var home: HomeModel
    let tv: Tv

    var body: some View {
        Panel(title: "Forget \(tv.name)?", close: { home.asks = nil }) {
            Text("This iPhone stops being its remote. You can pair it again any time.").font(.callout).foregroundStyle(Look.sub).padding(.horizontal, 6)
            HStack(spacing: 10) {
                Button("Keep it") { home.asks = nil }.buttonStyle(Pill(height: 52, wide: true))
                Button("Forget") {
                    home.asks = nil
                    home.forget(tv)
                }
                .buttonStyle(Pill(main: true, height: 52, wide: true))
            }
            .padding(.top, 6)
        }
    }
}
