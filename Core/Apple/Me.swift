import Foundation
import Security

/// This iPhone as the TVs' own remotes know it: an RSA key and a self-signed certificate (as Google's TV app and
/// androidtvremote2 make), which a TV remembers once it's paired. Made once and kept by the app (`Kept`); not in the
/// keychain, which would keep it after the app is deleted.
struct Me {
    let identity: SecIdentity
    let key: Der.RsaKey

    /// Takes a second or so the first time; off the main thread.
    static func make() throws -> (key: Data, certificate: Data) {
        let kind: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
        guard let k = SecKeyCreateRandomKey(kind as CFDictionary, nil), let pub = SecKeyCopyPublicKey(k),
              let pubData = SecKeyCopyExternalRepresentation(pub, nil) as Data?, let data = SecKeyCopyExternalRepresentation(k, nil) as Data? else {
            throw AtvError.odd("no key")
        }
        let tbs = Der.toBeSigned(name: "atvremote", publicKey: [UInt8](pubData))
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

    /// The one kept, or a new one (kept from then on).
    static func kept() throws -> Me {
        let k = Store.shared.read()
        if let a = k.remoteKey, let b = k.remoteCertificate, let me = try? Me(key: a, certificate: b) { return me }
        let made = try make()
        Store.shared.change {
            $0.remoteKey = made.key
            $0.remoteCertificate = made.certificate
            for i in $0.tvs.indices { $0.tvs[i].pin = nil }
        }
        return try Me(key: made.key, certificate: made.certificate)
    }

    /// A line to a TV's own remote, showing this iPhone's certificate.
    func line(_ host: String, port: Int, seconds: Double = 5) async throws -> SecureLine {
        try await NetLine.open(Address(host: host, port: port), tls: identity, seconds: seconds)
    }
}
