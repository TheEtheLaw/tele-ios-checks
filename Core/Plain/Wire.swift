import Foundation

/// The phone link's wire, the same as the TV app's (its PhoneWire): how a TV is found, how this iPhone pairs with
/// it, and how the TV knows that a request came from an iPhone it paired with.
///
/// Pairing is SPAKE2 (RFC 9382) on P-256 with the code the TV shows. Both sides end up with the same key only if the
/// iPhone was given the TV's code, and nothing that crosses the Wi-Fi lets anyone try codes away from the TV, which takes
/// three tries per code. After pairing, every request carries an HMAC over what it asks, when, and a one-time number.
enum Wire {
    /// What the TVs say about themselves on the Wi-Fi (Bonjour), and the port they try first.
    static let service = "_ethanhome._tcp"
    static let port = 8791
    static let codeDigits = 6

    static let headerPhone = "X-Phone", headerTime = "X-Time", headerNonce = "X-Nonce", headerSign = "X-Sign"

    private static let label = "ethan-home-phone-v1"
    /// SPAKE2's two points: M is the phone's, N the TV's.
    static let m = P256Math.Point.fromHash("ethan-home phone link M")
    static let n = P256Math.Point.fromHash("ethan-home phone link N")

    /// What a finished pairing gives one side: the shared key, this side's confirmation, and the other's to expect.
    struct Keys: Equatable {
        let key: [UInt8]
        let mine, theirs: String
    }

    /// One side of one pairing try. The app is always the phone; the tests are the TV too.
    struct Pake {
        private let phone: Bool
        private let w, x: P256Math.Number
        /// What this side sends the other.
        let share: String

        init(phone: Bool, code: String, secret: P256Math.Number = .random()) {
            self.phone = phone
            w = Wire.codeNumber(code)
            x = secret
            let mine = P256Math.multiply(x, .base)!, blind = P256Math.multiply(w, phone ? Wire.m : Wire.n)!
            share = Bits.b64((P256Math.add(mine, blind) ?? mine).uncompressed)
        }

        /// The keys, from the other side's share; nil if that isn't a point on the curve.
        func finish(theirs: String, phoneId: String, tvId: String) -> Keys? {
            guard let b = Bits.unb64(theirs), let t = P256Math.Point(uncompressed: b),
                  let blind = P256Math.multiply(w, phone ? Wire.n : Wire.m)?.negated,
                  let plain = P256Math.add(t, blind), let k = P256Math.multiply(x, plain) else { return nil }
            let a = phone ? share : theirs, z = phone ? theirs : share
            let tt = Wire.transcript([Array(Wire.label.utf8), Array(phoneId.utf8), Array(tvId.utf8), Bits.unb64(a) ?? [],
                                      Bits.unb64(z) ?? [], k.uncompressed, w.bytes])
            let ka = Bits.sha256(tt)
            let ca = Bits.b64(Bits.hmac(Bits.hmac(ka, Array("confirm phone".utf8)), tt))
            let cb = Bits.b64(Bits.hmac(Bits.hmac(ka, Array("confirm tv".utf8)), tt))
            return Keys(key: Bits.hmac(ka, Array("key".utf8)), mine: phone ? ca : cb, theirs: phone ? cb : ca)
        }
    }

    static func codeNumber(_ code: String) -> P256Math.Number {
        let w = P256Math.Number(bytes: Bits.sha256(Array("\(label)|code|\(code)".utf8)))!.reducedByOrder
        return w.isZero ? P256Math.Number(l0: 1, l1: 0, l2: 0, l3: 0) : w
    }

    /// RFC 9382's transcript: each part with its length (8 bytes, the lowest first) in front.
    private static func transcript(_ parts: [[UInt8]]) -> [UInt8] {
        parts.flatMap { p in (0..<8).map { UInt8(truncatingIfNeeded: UInt64(p.count) >> UInt64(8 * $0)) } + p }
    }

    /// The signature over one request: its method, path, time, one-time number and its body's SHA-256.
    static func sign(key: [UInt8], method: String, path: String, time: Int64, nonce: String, body: [UInt8]) -> String {
        Bits.b64(Bits.hmac(key, Array("\(method)\n\(path)\n\(time)\n\(nonce)\n\(Bits.hex(Bits.sha256(body)))".utf8)))
    }

    static func nonce() -> String { Bits.b64(Bits.random(16)) }

    /// A new id (this iPhone's): 16 random bytes, in hex.
    static func newId() -> String { Bits.hex(Bits.random(16)) }

    /// Whether this is an id as `newId` makes them.
    static func isId(_ s: String?) -> Bool {
        guard let s, s.utf8.count == 32 else { return false }
        return s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
