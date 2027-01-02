import SwiftUI
import UIKit

/// Pictures from a TV, by the number it gave them, two at a time; the last ones are kept while the app runs.
@MainActor
final class Pics {
    static let shared = Pics()

    private let kept: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 60 << 20
        return c
    }()
    /// Asked for and not there: not again while the app runs.
    private var none = Set<String>()
    private var busy = 0
    private var line = [CheckedContinuation<Void, Never>]()

    /// How it's kept: the TV, the picture, and its size in pixels (a TV makes them from 40 to 1400 a side).
    private struct Want {
        let key: String
        let w, h: Int

        init(_ t: Tv, _ number: String, _ size: CGSize) {
            let k = min(1, 1400 / max(size.width, size.height, 1))
            w = max(40, Int((size.width * k).rounded()))
            h = max(40, Int((size.height * k).rounded()))
            key = "\(t.id)/\(number)/\(w)x\(h)"
        }
    }

    /// The picture if it's here already.
    func here(_ t: Tv, _ number: String, _ size: CGSize) -> UIImage? {
        t.isDemo ? UIImage(named: number) : kept.object(forKey: Want(t, number, size).key as NSString)
    }

    /// The picture, `size` in pixels; nil: there's none, or the TV's out of reach.
    func get(_ t: Tv, _ number: String, _ size: CGSize) async -> UIImage? {
        if let i = here(t, number, size) { return i }
        let want = Want(t, number, size)
        if t.isDemo || none.contains(want.key) { return nil }
        if busy >= 2 { await withCheckedContinuation { line.append($0) } } else { busy += 1 }
        defer { if line.isEmpty { busy -= 1 } else { line.removeFirst().resume() } }
        if Task.isCancelled { return nil }
        if let i = kept.object(forKey: want.key as NSString) { return i }
        do {
            let b = try await TvLink.call.art(t.address, as: TvLink.signer(t), number, want.w, want.h)
            let i = await Task.detached(priority: .userInitiated) { UIImage(data: Data(b))?.preparingForDisplay() }.value
            guard let i else {
                none.insert(want.key)
                return nil
            }
            kept.setObject(i, forKey: want.key as NSString, cost: want.w * want.h * 4)
            return i
        } catch LinkError.refused {
            none.insert(want.key)
        } catch {} // out of reach: again the next time
        return nil
    }
}

/// A TV's picture in its place, filling it; until it's there, its place in a quiet color.
struct TvPicture: View {
    let tv: Tv?
    let number: String?
    /// A channel's logo, not a picture: it stands on lake.
    var sign = false
    /// Nothing in its place until it's there (what's under it shows).
    var quiet = false
    /// Let go once it's out of sight, and got again when it's back (one of a list that may be very long).
    var brief = false
    /// How much of its place's height a logo takes.
    var high: CGFloat = 0.3

    @Environment(\.displayScale) private var scale
    @State private var got: UIImage?
    @State private var of = ""

    var body: some View {
        GeometryReader { g in
            let key = "\(tv?.id ?? "")/\(number ?? "")", size = sign ? CGSize(width: 480, height: 270) : CGSize(width: g.size.width * scale, height: g.size.height * scale)
            ZStack {
                if let i = of == key ? got : now(size) {
                    PictureFill(image: i, sign: sign, high: high).transition(.opacity)
                } else if !quiet {
                    Look.tile
                }
            }
            .animation(.easeOut(duration: 0.26), value: got == nil)
            .task(id: key) {
                guard let tv, let number, g.size.width > 0 else { return }
                let i = await Pics.shared.get(tv, number, size)
                if Task.isCancelled { return }
                got = i
                of = key
            }
        }
        .onDisappear {
            if brief {
                got = nil
                of = ""
            }
        }
        .accessibilityHidden(true)
    }

    private func now(_ size: CGSize) -> UIImage? {
        guard let tv, let number else { return nil }
        return Pics.shared.here(tv, number, size)
    }
}

/// A picture filling its place, or a channel's logo in the middle of it.
struct PictureFill: View {
    let image: UIImage
    var sign = false
    var high: CGFloat = 0.3

    var body: some View {
        if sign {
            ZStack {
                Look.screen
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: 170).atMost(high)
            }
        } else {
            Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
        }
    }
}

private extension View {
    /// At most this much of its place's height.
    func atMost(_ part: CGFloat) -> some View {
        GeometryReader { g in self.frame(maxHeight: g.size.height * part).position(x: g.size.width / 2, y: g.size.height * 0.42) }
    }
}
