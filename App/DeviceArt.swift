import CoreGraphics

/// Where each device's screen and bird are in its picture (Assets, Devices), made by design/devices/apps.py: change them there, so that
/// the Android app's stay the same.
enum DeviceArt {
    static let kinds = ["box", "projector", "can", "stick", "tele"]
    /// For each, a small card's and the large one's: its screen (left, top, width, height, corners), the bird's feet, its size, and 1
    /// when it looks left.
    static let places: [[[CGFloat]]] = [
        [[38, -37, 240, 135, 2, 210, 143.25, 0.27, 0],
         [200.16, -6.62, 218, 122.62, 2, 361.16, 161.25, 0.27, 0]],
        [[140, 18, 166, 93.38, 0, 62, 103, 0.24, 0],
         [258.88, 18, 193.12, 108.63, 0, 124.88, 121, 0.24, 0]],
        [[22, 26, 178, 100.12, 0, 248.9, 96, 0.24, 1],
         [113.28, 24, 206, 115.88, 0, 381.6, 114, 0.24, 1]],
        [[132, 66, 170, 95.62, 0, 126.4, 40.99, 0.27, 0],
         [94.4, 72, 212, 119.25, 0, 283.2, 49.1, 0.27, 1]],
        [[33, 31.38, 250, 140.62, 1.5, 77, 29.38, 0.25, 0],
         [152.2, 44.62, 262, 147.38, 1.5, 196.2, 42.62, 0.25, 0]]
    ]
}
