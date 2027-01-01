import Foundation

/// The bit of ASN.1 (DER) that certificates need: writing this iPhone's own, and reading a TV's public key out of its.
enum Der {

    /// An RSA public key: its two numbers, the highest byte first, no sign byte, as few bytes as it takes (the way Android
    /// TV's remote adds them up when it pairs).
    struct RsaKey: Equatable, Sendable {
        let modulus, exponent: [UInt8]
    }

    // MARK: - Reading

    /// One element: its tag, its content, and where the next one starts.
    private static func element(_ b: [UInt8], _ at: Int) -> (tag: UInt8, start: Int, end: Int)? {
        guard at >= 0, at + 2 <= b.count else { return nil }
        var n = Int(b[at + 1]), start = at + 2
        if n >= 0x80 {
            let count = n & 0x7f
            guard (1...4).contains(count), start + count <= b.count else { return nil }
            n = b[start..<(start + count)].reduce(0) { $0 << 8 | Int($1) }
            start += count
        }
        guard n >= 0, start + n <= b.count else { return nil }
        return (b[at], start, start + n)
    }

    /// The elements inside b[start..<end], in order.
    private static func children(_ b: [UInt8], _ start: Int, _ end: Int) -> [(tag: UInt8, at: Int, start: Int, end: Int)]? {
        var at = start, out = [(tag: UInt8, at: Int, start: Int, end: Int)]()
        while at < end {
            guard let e = element(b, at), e.end <= end else { return nil }
            out.append((e.tag, at, e.start, e.end))
            at = e.end
        }
        return out
    }

    /// A key from PKCS #1: SEQUENCE { modulus, exponent }.
    static func rsaKey(pkcs1 b: [UInt8]) -> RsaKey? {
        guard let s = element(b, 0), s.tag == 0x30, let c = children(b, s.start, s.end), c.count >= 2, c[0].tag == 2, c[1].tag == 2 else { return nil }
        func number(_ e: (tag: UInt8, at: Int, start: Int, end: Int)) -> [UInt8] { Array(b[e.start..<e.end].drop { $0 == 0 }) }
        let k = RsaKey(modulus: number(c[0]), exponent: number(c[1]))
        return k.modulus.isEmpty || k.exponent.isEmpty ? nil : k
    }

    /// The RSA key in a certificate, and the certificate's whole key part (for its fingerprint).
    static func rsaKey(certificate b: [UInt8]) -> (key: RsaKey, info: [UInt8])? {
        guard let c = element(b, 0), c.tag == 0x30, let outer = children(b, c.start, c.end), let tbs = outer.first, tbs.tag == 0x30,
              var f = children(b, tbs.start, tbs.end) else { return nil }
        if f.first?.tag == 0xa0 { f.removeFirst() } // the version, when it's said
        // serial, signature kind, issuer, validity, subject, key
        guard f.count >= 6, f[5].tag == 0x30, let k = children(b, f[5].start, f[5].end), k.count == 2, k[1].tag == 3,
              k[1].end - k[1].start > 1, b[k[1].start] == 0, let key = rsaKey(pkcs1: Array(b[(k[1].start + 1)..<k[1].end])) else { return nil }
        return (key, Array(b[f[5].at..<f[5].end]))
    }

    // MARK: - Writing

    static func tagged(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        var n = content.count
        if n < 0x80 { return [tag, UInt8(n)] + content }
        var len = [UInt8]()
        while n > 0 {
            len.insert(UInt8(n & 255), at: 0)
            n >>= 8
        }
        return [tag, 0x80 | UInt8(len.count)] + len + content
    }

    private static func sequence(_ parts: [UInt8]...) -> [UInt8] { tagged(0x30, parts.flatMap { $0 }) }

    /// A number that isn't negative, from its bytes.
    private static func integer(_ b: [UInt8]) -> [UInt8] {
        var d = Array(b.drop { $0 == 0 })
        if d.isEmpty || d[0] & 0x80 != 0 { d.insert(0, at: 0) }
        return tagged(2, d)
    }

    private static func oid(_ dotted: String) -> [UInt8] {
        let p = dotted.split(separator: ".").map { Int($0)! }
        var o = [UInt8(p[0] * 40 + p[1])]
        for v in p[2...] {
            var v = v, part = [UInt8(v & 0x7f)]
            v >>= 7
            while v > 0 {
                part.insert(UInt8(v & 0x7f) | 0x80, at: 0)
                v >>= 7
            }
            o += part
        }
        return tagged(6, o)
    }

    private static func time(_ d: Date) -> [UInt8] {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        let p = c.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        let s = [p.year! % 100, p.month!, p.day!, p.hour!, p.minute!, p.second!].map { ($0 < 10 ? "0" : "") + String($0) }.joined() + "Z"
        return tagged(0x17, Array(s.utf8)) // UTCTime, good until 2050
    }

    private static let sha256WithRsa = sequence(oid("1.2.840.113549.1.1.11"), tagged(5, []))

    /// What gets signed in a self-signed certificate for `name`, good for 10 years: `publicKey` is the RSA key as PKCS #1. `alt`: its
    /// other name (a plain one: letters, digits, dashes).
    static func toBeSigned(name: String, alt: String = "atvremote", publicKey: [UInt8], serial: [UInt8] = Bits.random(8), now: Date = Date()) -> [UInt8] {
        let who = sequence(tagged(0x31, sequence(oid("2.5.4.3"), tagged(0x0c, Array(name.utf8)))))
        let good = sequence(time(now.addingTimeInterval(-86_400)), time(now.addingTimeInterval(10 * 365 * 86_400)))
        let key = sequence(sequence(oid("1.2.840.113549.1.1.1"), tagged(5, [])), tagged(3, [0] + publicKey))
        let limits = sequence(oid("2.5.29.19"), tagged(4, sequence(tagged(1, [0xff]), integer([0]))))
        let names = sequence(oid("2.5.29.17"), tagged(4, sequence(tagged(0x82, Array(alt.utf8)))))
        var number = serial
        number[0] = number[0] & 0x7f | 1 // positive, and never zero
        return sequence(tagged(0xa0, integer([2])), integer(number), sha256WithRsa, who, good, who, key, tagged(0xa3, sequence(limits, names)))
    }

    /// The certificate, from what was signed and its signature (SHA-256 with RSA).
    static func certificate(toBeSigned: [UInt8], signature: [UInt8]) -> [UInt8] {
        sequence(toBeSigned, sha256WithRsa, tagged(3, [0] + signature))
    }
}
