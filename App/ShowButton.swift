import ReplayKit
import SwiftUI

/// "Show my screen": this iPhone's screen on a TV. Only Apple's own sheet may start it, so Apple's button for that lies clear over ours; one
/// more tap there ("Start Broadcast"), and it's on the TV. On already: not anymore. A TV that can't take it says why. With a link ("Show it
/// from this iPhone"): it opens here, in its own app, once the screen's on the TV.
struct ShowButton<Label: View>: View {
    @EnvironmentObject private var home: HomeModel
    let tv: Tv
    var link: URL?
    @ViewBuilder let label: Label

    private var name: String { link == nil ? "Show my screen" : Self.showIt }
    static var showIt: String { "Show it from this iPhone" }

    var body: some View {
        if home.shows(on: tv) {
            if let link { button(name) { home.openHere(link) } } else { button("Stop showing my screen") { home.stopShowing() } }
        } else if let no = home.whyNot(show: tv) {
            button(name) { home.say(no) }
        } else {
            label.overlay { Sheet(name: name) { if let link { home.openHere(link) } } }
        }
    }

    private func button(_ name: String, _ act: @escaping () -> Void) -> some View {
        Button {
            Feel.press()
            act()
        } label: { label }
            .buttonStyle(Shrink())
            .accessibilityLabel(name)
            .accessibilityIdentifier("show")
    }
}

/// Apple's button for its broadcast sheet, with Tele picked in it.
private struct Sheet: UIViewRepresentable {
    let name: String
    let press: () -> Void

    func makeUIView(context: Context) -> Clear { Clear(name) }

    func updateUIView(_ v: Clear, context: Context) { v.press = press }

    /// As large as what it lies on, and not seen.
    final class Clear: UIView {
        private let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        var press: () -> Void = {}

        init(_ name: String) {
            super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
            picker.preferredExtension = ShowState.piece
            picker.showsMicrophoneButton = false
            picker.alpha = 0.02 // (nothing at all would take no touches)
            addSubview(picker)
            for b in picker.subviews.compactMap({ $0 as? UIButton }) {
                b.setImage(nil, for: .normal)
                b.addTarget(self, action: #selector(pressed), for: .touchDown)
                b.accessibilityLabel = name
                b.accessibilityIdentifier = "show"
            }
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            picker.frame = bounds
            for v in picker.subviews { v.frame = picker.bounds }
        }

        @objc private func pressed(_ b: UIButton) {
            Feel.press()
            press()
            #if DEBUG // Apple's sheet doesn't come up in a simulator: the screen tests see that the press reached its button
            b.accessibilityValue = "pressed"
            #endif
        }
    }
}
