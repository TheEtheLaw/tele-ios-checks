import ReplayKit
import SwiftUI

/// "Show my screen": this iPhone's screen on a TV. Only Apple's own sheet may start it, so Apple's button for that lies clear over ours; one
/// more tap there ("Start Broadcast"), and it's on the TV. On already: not anymore. A TV that can't take it says why.
struct ShowButton<Label: View>: View {
    @EnvironmentObject private var home: HomeModel
    let tv: Tv
    @ViewBuilder let label: Label

    var body: some View {
        if home.shows(on: tv) {
            button("Stop showing my screen") { home.stopShowing() }
        } else if let no = home.whyNot(show: tv) {
            button("Show my screen") { home.say(no) }
        } else {
            label.overlay { Sheet() }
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
    func makeUIView(context: Context) -> Clear { Clear() }

    func updateUIView(_ v: Clear, context: Context) {}

    /// As large as what it lies on, and not seen.
    final class Clear: UIView {
        private let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))

        init() {
            super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
            picker.preferredExtension = ShowState.piece
            picker.showsMicrophoneButton = false
            picker.alpha = 0.02 // (nothing at all would take no touches)
            addSubview(picker)
            for b in picker.subviews.compactMap({ $0 as? UIButton }) {
                b.setImage(nil, for: .normal)
                b.addTarget(self, action: #selector(pressed), for: .touchDown)
                b.accessibilityLabel = "Show my screen"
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
            #if DEBUG // Apple's sheet doesn't come up in a simulator: the screen tests see that the press reached its button
            b.accessibilityValue = "pressed"
            #endif
        }
    }
}
