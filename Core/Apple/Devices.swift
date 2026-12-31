import SwiftUI

/// The devices themselves, each in a place of its own: a box under the TV, a projector and its sheet, a small one at a camp by the lake,
/// a stick on a branch, a TV in a living room. What's on shows on the screen in the picture; asleep, it's by the light of the moon there.
/// The bird sits on the one in use. The pictures (Assets, Devices) are made by design/devices, and the Android app has the same;
/// `Places` says which goes with which TV.
struct DevicePicture: View {
    /// Which one (`Places.box` and on).
    let place: Int
    let light: Street.Light
    /// What's on: the TV, its picture's number there, and whether that's a channel's logo.
    var tv: Tv?
    var art: String?
    var sign = false
    var bird = false

    /// A small card's own width of the picture and the large one's (it's 300 high), and how much more there is on each side.
    private static let wide: [CGFloat] = [316, 472], more: [CGFloat] = [42, 58]

    var body: some View {
        GeometryReader { g in
            let shape = g.size.width > g.size.height * 1.45 ? 1 : 0, which = place - Places.box
            let a = DeviceArt.places[which][shape], more = Self.more[shape], all = Self.wide[shape] + 2 * more
            let k = max(g.size.height / 300, g.size.width / all), left = (g.size.width - all * k) / 2
            let name = DeviceArt.kinds[which] + (shape == 1 ? "-w-" : "-s-"), top = max(0, a[1] * k), x = left + (more + a[0]) * k
            ZStack(alignment: .topLeading) {
                Image(name + light.name).resizable().frame(width: all * k, height: 300 * k).offset(x: left).id(light).transition(.opacity)
                if let tv, let art, light != .night {
                    TvPicture(tv: tv, number: art, sign: sign, quiet: true, high: 0.5)
                        .frame(width: a[2] * k, height: a[3] * k).clipShape(RoundedRectangle(cornerRadius: a[4] * k)).offset(x: x, y: a[1] * k).transition(.opacity)
                    Image(name + "over").resizable().frame(width: a[2] * k, height: (a[1] + a[3]) * k - top).offset(x: x, y: top) // the beam, a leaf
                }
                if bird {
                    let sky = StreetArt.skies[light.rawValue], b = a[7] * k
                    Canvas { c, _ in
                        c.translateBy(x: left + (more + a[5]) * k, y: a[6] * k - 67 * b)
                        c.scaleBy(x: a[8] > 0 ? -b : b, y: b)
                        Bird.draw(c, bird: sky[24], wing: sky[25], asleep: light == .night)
                    }
                    .frame(width: g.size.width, height: g.size.height)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .animation(.easeOut(duration: 0.3), value: light)
            .animation(.easeOut(duration: 0.3), value: art)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}
