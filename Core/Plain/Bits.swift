import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Small things the link needs all over: hashes, hex, base64url, random bytes.
enum Bits {
    static func sha256(_ b: [UInt8]) -> [UInt8] { Array(SHA256.hash(data: Data(b))) }

    static func hmac(_ key: [UInt8], _ message: [UInt8]) -> [UInt8] {
        Array(HMAC<SHA256>.authenticationCode(for: Data(message), using: SymmetricKey(data: Data(key))))
    }

    static func hex(_ b: [UInt8]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var o = [UInt8]()
        o.reserveCapacity(b.count * 2)
        for x in b {
            o.append(digits[Int(x >> 4)])
            o.append(digits[Int(x & 15)])
        }
        return String(decoding: o, as: UTF8.self)
    }

    /// Bytes from hex, or nil if it isn't.
    static func unhex(_ s: String) -> [UInt8]? {
        let c = Array(s.utf8)
        guard c.count % 2 == 0 else { return nil }
        func nibble(_ x: UInt8) -> UInt8? {
            switch x {
            case 48...57: return x - 48
            case 65...70: return x - 55
            case 97...102: return x - 87
            default: return nil
            }
        }
        var o = [UInt8]()
        for i in stride(from: 0, to: c.count, by: 2) {
            guard let a = nibble(c[i]), let b = nibble(c[i + 1]) else { return nil }
            o.append(a << 4 | b)
        }
        return o
    }

    /// base64 for addresses ("-" and "_"), nothing at the end.
    static func b64(_ b: [UInt8]) -> String {
        Data(b).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Bytes from `b64`, or nil if it isn't that.
    static func unb64(_ s: String?) -> [UInt8]? {
        guard var t = s?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        t = t.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t).map(Array.init)
    }

    static func random(_ n: Int) -> [UInt8] {
        var g = SystemRandomNumberGenerator()
        return (0..<n).map { _ in UInt8.random(in: 0...255, using: &g) }
    }

    /// Equal, in the same time whatever they hold (for confirmations).
    static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
