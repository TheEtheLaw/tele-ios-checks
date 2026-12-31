import SwiftUI

/// The top of a page: what's on, as a picture that melts into the page; with nothing on, the rooftop at this hour (its bird turns
/// the way he presses, and hops on OK); a TV asleep: night, and the bird asleep.
struct Hero: View {
    let tv: Tv?
    /// The picture that's wanted (nil: the rooftop), and whether it's a channel's logo.
    var art: String?
    var sign = false
    let sky: Sky
    var asleep = false
    var across: CGFloat = 0.7, ridge: CGFloat = 246 / 336, size: CGFloat = 0.235
    /// How far down the rooftop starts to melt into the page.
    var fade: CGFloat = 0.46
    var face: CGFloat = 1
    var hops = 0
    var high: CGFloat = 62
    /// Told whether its top is dark (the clock over it is light then).
    var dark: (Bool) -> Void = { _ in }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @State private var last: Shot?

    /// A picture that came, and what it's of.
    private struct Shot {
        let image: UIImage
        let tv, key: String
        let sign: Bool
    }

    var body: some View {
        GeometryReader { g in
            let key = art.map { "\(tv?.id ?? "")/\($0)" } ?? "", shot = picture(key, wanted(g.size))
            let melt = shot == nil ? fade : scheme == .dark ? 0.44 : 0.36
            ZStack(alignment: .top) {
                if let shot {
                    PictureFill(image: shot.image, sign: shot.sign).id(ObjectIdentifier(shot.image)).transition(.opacity)
                    if !shot.sign { // the clock and the battery stay readable over a light picture
                        LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 96).transition(.opacity)
                    }
                } else {
                    Rooftop(sky: sky, asleep: asleep, across: across, ridge: ridge, size: size, face: face, hops: hops, high: high)
                        .id("\(sky.name)\(asleep)").transition(.opacity)
                }
                LinearGradient(stops: [
                    .init(color: Look.ground.opacity(0), location: melt), .init(color: Look.ground.opacity(0.38), location: melt + 0.16),
                    .init(color: Look.ground.opacity(0.84), location: melt + 0.38), .init(color: Look.ground, location: 0.98)
                ], startPoint: .top, endPoint: .bottom)
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
            .animation(.easeInOut(duration: 0.42), value: shot.map { ObjectIdentifier($0.image) })
            .animation(.easeInOut(duration: 0.42), value: "\(sky.name)\(asleep)")
            .task(id: key) {
                guard let tv, let art else {
                    last = nil
                    return
                }
                let logo = sign, i = await Pics.shared.get(tv, art, wanted(g.size))
                if Task.isCancelled { return }
                last = i.map { Shot(image: $0, tv: tv.id, key: key, sign: logo) }
            }
            .onChange(of: shot != nil || sky.dark, initial: true) { _, d in dark(d) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The size to ask for, in pixels. Its height is rounded, so that a page a little higher asks for the same picture.
    private func wanted(_ s: CGSize) -> CGSize {
        sign ? CGSize(width: 480, height: 270) : CGSize(width: s.width * scale, height: max(1, (s.height / 40).rounded(.down) * 40) * scale)
    }

    /// The picture to show: the wanted one when it's here; until then this TV's last one stays.
    private func picture(_ key: String, _ size: CGSize) -> Shot? {
        guard !key.isEmpty, let tv, let art else { return nil }
        if let last, last.key == key { return last }
        if let i = Pics.shared.here(tv, art, size) { return Shot(image: i, tv: tv.id, key: key, sign: sign) }
        return last?.tv == tv.id ? last : nil
    }
}
