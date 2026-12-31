import Foundation

/// The curve P-256 (FIPS 186-4, D.1.2.3), just what pairing needs: adding points and multiplying them by a number.
/// Apple's CryptoKit has the curve but not these two sums by themselves, and SPAKE2 is made of them.
enum P256Math {

    // MARK: - Numbers below the curve's prime, in Montgomery's form

    /// A number modulo p, four 64-bit limbs, the lowest first.
    struct Field: Equatable {
        var l0, l1, l2, l3: UInt64

        static let zero = Field(l0: 0, l1: 0, l2: 0, l3: 0)
        /// p = ffffffff00000001000000000000000000000000ffffffffffffffffffffffff
        static let p = Field(l0: 0xffff_ffff_ffff_ffff, l1: 0x0000_0000_ffff_ffff, l2: 0, l3: 0xffff_ffff_0000_0001)
        /// 2^512 mod p: takes a number into Montgomery's form.
        private static let r2 = Field(l0: 0x0000_0000_0000_0003, l1: 0xffff_fffb_ffff_ffff, l2: 0xffff_ffff_ffff_fffe, l3: 0x0000_0004_ffff_fffd)
        static let one = Field(l0: 1, l1: 0, l2: 0, l3: 0).inside

        var isZero: Bool { l0 | l1 | l2 | l3 == 0 }

        /// From an ordinary number to Montgomery's form, and back.
        var inside: Field { self * Field.r2 }
        var outside: Field { self * Field(l0: 1, l1: 0, l2: 0, l3: 0) }

        /// 32 bytes, the highest first; nil if they aren't 32 or the number isn't below p.
        init?(bytes: [UInt8]) {
            guard let n = Number(bytes: bytes), n.isBelow(Field.p) else { return nil }
            self = Field(l0: n.l0, l1: n.l1, l2: n.l2, l3: n.l3).inside
        }

        init(l0: UInt64, l1: UInt64, l2: UInt64, l3: UInt64) {
            self.l0 = l0
            self.l1 = l1
            self.l2 = l2
            self.l3 = l3
        }

        var bytes: [UInt8] {
            let o = outside
            return Number(l0: o.l0, l1: o.l1, l2: o.l2, l3: o.l3).bytes
        }

        private static func reduced(_ t0: UInt64, _ t1: UInt64, _ t2: UInt64, _ t3: UInt64, _ carry: UInt64) -> Field {
            let (s0, b0) = t0.subtractingReportingOverflow(p.l0)
            let (s1, b1) = minus(t1, p.l1, b0)
            let (s2, b2) = minus(t2, p.l2, b1)
            let (s3, b3) = minus(t3, p.l3, b2)
            if carry == 0 && b3 { return Field(l0: t0, l1: t1, l2: t2, l3: t3) }
            return Field(l0: s0, l1: s1, l2: s2, l3: s3)
        }

        @inline(__always) private static func plus(_ a: UInt64, _ b: UInt64, _ c: UInt64) -> (UInt64, UInt64) {
            let (x, o1) = a.addingReportingOverflow(b)
            let (y, o2) = x.addingReportingOverflow(c)
            return (y, (o1 ? 1 : 0) + (o2 ? 1 : 0))
        }

        @inline(__always) private static func minus(_ a: UInt64, _ b: UInt64, _ borrow: Bool) -> (UInt64, Bool) {
            let (x, o1) = a.subtractingReportingOverflow(b)
            let (y, o2) = x.subtractingReportingOverflow(borrow ? 1 : 0)
            return (y, o1 || o2)
        }

        static func + (a: Field, b: Field) -> Field {
            let (t0, c0) = plus(a.l0, b.l0, 0)
            let (t1, c1) = plus(a.l1, b.l1, c0)
            let (t2, c2) = plus(a.l2, b.l2, c1)
            let (t3, c3) = plus(a.l3, b.l3, c2)
            return reduced(t0, t1, t2, t3, c3)
        }

        static func - (a: Field, b: Field) -> Field {
            let (s0, b0) = a.l0.subtractingReportingOverflow(b.l0)
            let (s1, b1) = minus(a.l1, b.l1, b0)
            let (s2, b2) = minus(a.l2, b.l2, b1)
            let (s3, b3) = minus(a.l3, b.l3, b2)
            guard b3 else { return Field(l0: s0, l1: s1, l2: s2, l3: s3) }
            let (t0, c0) = plus(s0, p.l0, 0)
            let (t1, c1) = plus(s1, p.l1, c0)
            let (t2, c2) = plus(s2, p.l2, c1)
            let (t3, _) = plus(s3, p.l3, c2)
            return Field(l0: t0, l1: t1, l2: t2, l3: t3)
        }

        /// a·b / 2^256 mod p (Montgomery's product; for this p the helper number is 1).
        static func * (a: Field, b: Field) -> Field {
            var t0: UInt64 = 0, t1: UInt64 = 0, t2: UInt64 = 0, t3: UInt64 = 0, t4: UInt64 = 0, t5: UInt64 = 0
            func round(_ x: UInt64) {
                // t += a · x
                var c: UInt64 = 0
                (t0, c) = muladd(a.l0, x, t0, 0)
                (t1, c) = muladd(a.l1, x, t1, c)
                (t2, c) = muladd(a.l2, x, t2, c)
                (t3, c) = muladd(a.l3, x, t3, c)
                let (s, o) = t4.addingReportingOverflow(c)
                t4 = s
                t5 = o ? 1 : 0
                // t += m · p, then down one limb
                let m = t0
                var d: UInt64 = 0
                (_, d) = muladd(m, p.l0, t0, 0)
                (t0, d) = muladd(m, p.l1, t1, d)
                (t1, d) = muladd(m, p.l2, t2, d)
                (t2, d) = muladd(m, p.l3, t3, d)
                let (u, v) = t4.addingReportingOverflow(d)
                t3 = u
                t4 = t5 + (v ? 1 : 0)
            }
            round(b.l0)
            round(b.l1)
            round(b.l2)
            round(b.l3)
            return reduced(t0, t1, t2, t3, t4)
        }

        /// x·y + a + c, as (low, high): it always fits.
        @inline(__always) private static func muladd(_ x: UInt64, _ y: UInt64, _ a: UInt64, _ c: UInt64) -> (UInt64, UInt64) {
            var (high, low) = x.multipliedFullWidth(by: y)
            var o: Bool
            (low, o) = low.addingReportingOverflow(a)
            if o { high &+= 1 }
            (low, o) = low.addingReportingOverflow(c)
            if o { high &+= 1 }
            return (low, high)
        }

        var squared: Field { self * self }

        /// 1/x (x^(p-2)); 0 for 0.
        var inverse: Field {
            // p - 2 = ffffffff00000001000000000000000000000000fffffffffffffffffffffffd
            power([0xffff_ffff_0000_0001, 0, 0x0000_0000_ffff_ffff, 0xffff_ffff_ffff_fffd])
        }

        /// x to the power of a number given as four limbs, the highest first.
        func power(_ e: [UInt64]) -> Field {
            var r = Field.one
            for limb in e {
                for i in stride(from: 63, through: 0, by: -1) {
                    r = r.squared
                    if limb >> UInt64(i) & 1 == 1 { r = r * self }
                }
            }
            return r
        }
    }

    /// A plain 256-bit number (a scalar), the lowest limb first.
    struct Number: Equatable {
        var l0, l1, l2, l3: UInt64

        /// The curve's order: ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551
        static let order = Number(l0: 0xf3b9_cac2_fc63_2551, l1: 0xbce6_faad_a717_9e84, l2: 0xffff_ffff_ffff_ffff, l3: 0xffff_ffff_0000_0000)

        init(l0: UInt64, l1: UInt64, l2: UInt64, l3: UInt64) {
            self.l0 = l0
            self.l1 = l1
            self.l2 = l2
            self.l3 = l3
        }

        /// 32 bytes, the highest first.
        init?(bytes: [UInt8]) {
            guard bytes.count == 32 else { return nil }
            func limb(_ at: Int) -> UInt64 { bytes[at..<(at + 8)].reduce(0) { $0 << 8 | UInt64($1) } }
            self.init(l0: limb(24), l1: limb(16), l2: limb(8), l3: limb(0))
        }

        var bytes: [UInt8] {
            [l3, l2, l1, l0].flatMap { l in (0..<8).map { UInt8(truncatingIfNeeded: l >> UInt64(56 - 8 * $0)) } }
        }

        var isZero: Bool { l0 | l1 | l2 | l3 == 0 }

        func isBelow(_ o: Number) -> Bool {
            if l3 != o.l3 { return l3 < o.l3 }
            if l2 != o.l2 { return l2 < o.l2 }
            if l1 != o.l1 { return l1 < o.l1 }
            return l0 < o.l0
        }

        func isBelow(_ o: Field) -> Bool { isBelow(Number(l0: o.l0, l1: o.l1, l2: o.l2, l3: o.l3)) }

        /// This number modulo the order (any 256-bit number is below twice the order).
        var reducedByOrder: Number {
            if isBelow(Number.order) { return self }
            let o = Number.order
            let (a, b0) = l0.subtractingReportingOverflow(o.l0)
            func less(_ x: UInt64, _ y: UInt64, _ b: Bool) -> (UInt64, Bool) {
                let (p, q) = x.subtractingReportingOverflow(y)
                let (r, s) = p.subtractingReportingOverflow(b ? 1 : 0)
                return (r, q || s)
            }
            let (b, b1) = less(l1, o.l1, b0)
            let (c, b2) = less(l2, o.l2, b1)
            let (d, _) = less(l3, o.l3, b2)
            return Number(l0: a, l1: b, l2: c, l3: d)
        }

        /// A random number from 1 to the order less 1.
        static func random() -> Number {
            var g = SystemRandomNumberGenerator()
            while true {
                let n = Number(l0: g.next(), l1: g.next(), l2: g.next(), l3: g.next())
                if !n.isZero && n.isBelow(order) { return n }
            }
        }

        func bit(_ i: Int) -> Bool {
            let l = i < 64 ? l0 : i < 128 ? l1 : i < 192 ? l2 : l3
            return l >> UInt64(i % 64) & 1 == 1
        }
    }

    // MARK: - Points

    /// A point on the curve (never the one at infinity: that's nil where it can happen).
    struct Point: Equatable {
        let x, y: Field

        /// The curve's own starting point.
        static let base = Point(hexX: "6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296",
                                hexY: "4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5")

        init(x: Field, y: Field) {
            self.x = x
            self.y = y
        }

        fileprivate init(hexX: String, hexY: String) {
            x = Field(bytes: Bits.unhex(hexX)!)!
            y = Field(bytes: Bits.unhex(hexY)!)!
        }

        /// From 65 bytes (4, x, y), if that's a point on the curve.
        init?(uncompressed b: [UInt8]) {
            guard b.count == 65, b[0] == 4, let x = Field(bytes: Array(b[1..<33])), let y = Field(bytes: Array(b[33..<65])) else { return nil }
            self.init(x: x, y: y)
            guard y.squared == Point.curve(x) else { return nil }
        }

        var uncompressed: [UInt8] { [4] + x.bytes + y.bytes }

        var negated: Point { Point(x: x, y: Field.zero - y) }

        /// x³ - 3x + b
        static func curve(_ x: Field) -> Field { (x.squared - three) * x + b }

        static let three = Field(l0: 3, l1: 0, l2: 0, l3: 0).inside
        static let b = Field(bytes: Bits.unhex("5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b")!)!

        /// A point from a hash: the first x (SHA-256 of the label and a counter) that's on the curve, with an even y.
        /// Nobody knows how such a point relates to the base point, which is what SPAKE2 needs of its two.
        static func fromHash(_ label: String) -> Point {
            var i = 0
            while true {
                let h = Bits.sha256(Array("\(label)#\(i)".utf8))
                i += 1
                let n = Number(bytes: h)!
                let x = Field(l0: n.l0, l1: n.l1, l2: n.l2, l3: n.l3).inside // the hash modulo p
                let rhs = curve(x)
                // The square root: rhs^((p+1)/4), since p = 3 (mod 4).
                let y = rhs.power([0x3fff_ffff_c000_0000, 0x4000_0000_0000_0000, 0x0000_0000_4000_0000, 0])
                guard y.squared == rhs else { continue }
                return Point(x: x, y: y.bytes[31] & 1 == 1 ? Field.zero - y : y)
            }
        }
    }

    /// A point as (X/Z², Y/Z³), which needs no division until the end; Z = 0 is the point at infinity.
    private struct Jacobian {
        var x, y, z: Field

        static let infinity = Jacobian(x: .one, y: .one, z: .zero)

        init(x: Field, y: Field, z: Field) {
            self.x = x
            self.y = y
            self.z = z
        }

        init(_ p: Point) { self.init(x: p.x, y: p.y, z: .one) }

        var point: Point? {
            if z.isZero { return nil }
            let i = z.inverse, i2 = i.squared
            return Point(x: x * i2, y: y * i2 * i)
        }

        /// 2·this (for a = -3).
        var doubled: Jacobian {
            if z.isZero || y.isZero { return .infinity }
            let delta = z.squared, gamma = y.squared, beta = x * gamma
            let t = (x - delta) * (x + delta)
            let alpha = t + t + t
            let beta2 = beta + beta, beta4 = beta2 + beta2
            let x3 = alpha.squared - beta4 - beta4
            let g1 = gamma.squared, g2 = g1 + g1, g4 = g2 + g2
            let y3 = alpha * (beta4 - x3) - g4 - g4
            return Jacobian(x: x3, y: y3, z: (y + z).squared - gamma - delta)
        }

        /// this + o, a point given plainly.
        func adding(_ o: Point) -> Jacobian {
            if z.isZero { return Jacobian(o) }
            let zz = z.squared
            let u2 = o.x * zz, s2 = o.y * zz * z
            let h = u2 - x, r = s2 - y
            if h.isZero { return r.isZero ? doubled : .infinity }
            let hh = h.squared, hhh = hh * h, v = x * hh
            let x3 = r.squared - hhh - v - v
            return Jacobian(x: x3, y: r * (v - x3) - y * hhh, z: z * h)
        }
    }

    /// k·p; nil is the point at infinity.
    static func multiply(_ k: Number, _ p: Point) -> Point? {
        var r = Jacobian.infinity
        for i in stride(from: 255, through: 0, by: -1) {
            r = r.doubled
            if k.bit(i) { r = r.adding(p) }
        }
        return r.point
    }

    /// p + q; nil is the point at infinity.
    static func add(_ p: Point, _ q: Point) -> Point? { Jacobian(p).adding(q).point }
}
