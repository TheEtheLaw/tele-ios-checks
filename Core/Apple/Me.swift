import Foundation
import Security

/// This iPhone as the TVs' own remotes know it: an RSA key and a self-signed certificate (as Google's TV app and
/// androidtvremote2 make), which a TV remembers once it's paired. Made once and kept by the app (`Kept`); not in the
/// keychain, which would keep it after the app is deleted.
///
/// A TV keeps one phone for each name: as a phone pairs, Google's remote service lets go of every other one whose certificate has the
/// same name. At first (up to 1.1, build 4) all phones said "atvremote", so two of them took turns being forgotten, and each was asked
/// for a code again and again. Now each has a name of its own. The old one is still shown to the TVs paired then, until they ask again.
struct Me {
    static let name = "atvremote"
    let identity: SecIdentity
    let key: Der.RsaKey

    /// Takes a second or so the first time; off the main thread.
    static func make(_ name: String) throws -> (key: Data, certificate: Data) {
        let kind: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
        guard let k = SecKeyCreateRandomKey(kind as CFDictionary, nil), let pub = SecKeyCopyPublicKey(k),
              let pubData = SecKeyCopyExternalRepresentation(pub, nil) as Data?, let data = SecKeyCopyExternalRepresentation(k, nil) as Data? else {
            throw AtvError.odd("no key")
        }
        let tbs = Der.toBeSigned(name: name, publicKey: [UInt8](pubData))
        guard let s = SecKeyCreateSignature(k, .rsaSignatureMessagePKCS1v15SHA256, Data(tbs) as CFData, nil) as Data? else { throw AtvError.odd("no signature") }
        return (data, Data(Der.certificate(toBeSigned: tbs, signature: [UInt8](s))))
    }

    init(key data: Data, certificate: Data) throws {
        let kind: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate, kSecAttrKeySizeInBits: 2048]
        guard let k = SecKeyCreateWithData(data as CFData, kind as CFDictionary, nil), let c = SecCertificateCreateWithData(nil, certificate as CFData),
              let i = SecIdentityCreate(nil, c, k), let n = Der.rsaKey(certificate: [UInt8](certificate)) else { throw AtvError.odd("the key kept") }
        identity = i
        key = n.key
    }

    /// The one `t`'s remote knows this iPhone by.
    static func of(_ t: Tv) throws -> Me {
        if t.own != true, let me = kept(\.remoteKey, \.remoteCertificate) { return me }
        return try own()
    }

    /// This iPhone's own, for every new pairing: the one kept, or a new one (kept from then on).
    static func own() throws -> Me {
        making.lock()
        defer { making.unlock() }
        let k = byOwnName ? \Kept.ownKey : \Kept.remoteKey, c = byOwnName ? \Kept.ownCertificate : \Kept.remoteCertificate
        if let me = kept(k, c) { return me }
        let made = try make(byOwnName ? "\(name)/\(Wire.newId().prefix(16))" : name)
        Store.shared.change {
            $0[keyPath: k] = made.key
            $0[keyPath: c] = made.certificate
        }
        return try Me(key: made.key, certificate: made.certificate)
    }

    private static let making = NSLock()

    private static func kept(_ key: KeyPath<Kept, Data?>, _ certificate: KeyPath<Kept, Data?>) -> Me? {
        let k = Store.shared.read()
        guard let a = k[keyPath: key], let b = k[keyPath: certificate] else { return nil }
        return try? Me(key: a, certificate: b) // unreadable: a new one (the TVs pair it again)
    }

    /// New pairings are by this iPhone's own name; not in the test that starts from how it was before.
    static let byOwnName: Bool = {
        #if DEBUG
        return !CommandLine.arguments.contains("-before")
        #else
        return true
        #endif
    }()

    /// A line to a TV's own remote, showing this iPhone's certificate.
    func line(_ host: String, port: Int, seconds: Double = 5) async throws -> SecureLine {
        try await NetLine.open(Address(host: host, port: port), tls: identity, seconds: seconds)
    }
}
