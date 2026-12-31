import Foundation
import Network
import Security

/// Lines to TVs through Apple's Network framework: plain ones to the TV's Tele, and TLS ones to the TVs' own remotes. Only over the
/// local network: never over the cell network, so what's sent can't leave the house that way.
final class NetLine: SecureLine, @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var closed = false
    private var certificate = [UInt8]()

    /// The TV's certificate (TLS only).
    var theirs: [UInt8] { lock.withLock { certificate } }

    private init(_ to: NWEndpoint, tls me: SecIdentity?) {
        queue = DispatchQueue(label: "com.qwerno.homeremote.line")
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let seen = Box()
        let p: NWParameters
        if let me {
            let t = NWProtocolTLS.Options(), o = t.securityProtocolOptions
            sec_protocol_options_set_min_tls_protocol_version(o, .TLSv12)
            if let i = sec_identity_create(me) { sec_protocol_options_set_local_identity(o, i) }
            // Android TV's certificates are its own, signed by nobody else. It's taken as it comes, and kept: pairing proves
            // it with the code on the TV's screen, and afterwards only the same one is accepted (AtvSession's pin).
            sec_protocol_options_set_verify_block(o, { _, trust, done in
                let t = sec_trust_copy_ref(trust).takeRetainedValue()
                if let c = (SecTrustCopyCertificateChain(t) as? [SecCertificate])?.first { seen.set([UInt8](SecCertificateCopyData(c) as Data)) }
                done(true)
            }, queue)
            p = NWParameters(tls: t, tcp: tcp)
        } else {
            p = NWParameters(tls: nil, tcp: tcp)
        }
        p.prohibitedInterfaceTypes = [.cellular]
        (p.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        connection = NWConnection(to: to, using: p)
        box = seen
    }

    private let box: Box

    /// The certificate on its way out of the TLS callback.
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var b = [UInt8]()
        func set(_ v: [UInt8]) { lock.withLock { b = v } }
        var value: [UInt8] { lock.withLock { b } }
    }

    /// Opens a line within `seconds`; with `tls`, showing this iPhone's certificate.
    static func open(_ to: NWEndpoint, tls me: SecIdentity? = nil, seconds: Double) async throws -> NetLine {
        let l = NetLine(to, tls: me)
        do {
            try await within(seconds, stop: { l.close() }) { try await l.start() }
            l.lock.withLock { l.certificate = l.box.value }
            return l
        } catch {
            let shut = l.connection.currentPath?.unsatisfiedReason == .localNetworkDenied
            l.close()
            throw shut ? LinkError.notAllowed : error is CancellationError ? LinkError.timedOut : error
        }
    }

    static func open(_ to: Address, tls me: SecIdentity? = nil, seconds: Double) async throws -> NetLine {
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: to.port)) else { throw LinkError.unreachable }
        return try await open(.hostPort(host: NWEndpoint.Host(to.host), port: port), tls: me, seconds: seconds)
    }

    private func start() async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            let once = Once(k)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: once.finish(nil)
                case .failed(let e): once.finish(Self.meaning(e))
                case .waiting(let e):
                    // Waiting for the person to allow the local network, or for the Wi-Fi, is waiting; a TV that says no isn't.
                    switch Self.meaning(e) {
                    case .nobodyHome: once.finish(LinkError.nobodyHome)
                    case .tls: once.finish(LinkError.tls)
                    default: break
                    }
                case .cancelled: once.finish(LinkError.unreachable)
                default: break
                }
            }
            connection.start(queue: queue)
        }
    }

    /// Lets a continuation go on once, whatever comes after.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var k: CheckedContinuation<Void, Error>?
        init(_ k: CheckedContinuation<Void, Error>) { self.k = k }

        func finish(_ e: LinkError?) {
            let c: CheckedContinuation<Void, Error>? = lock.withLock {
                defer { k = nil }
                return k
            }
            if let e { c?.resume(throwing: e) } else { c?.resume() }
        }
    }

    private static func meaning(_ e: NWError) -> LinkError {
        switch e {
        case .posix(.ECONNREFUSED): return .nobodyHome
        case .tls: return .tls
        default: return .unreachable
        }
    }

    /// The other end's address, once open.
    var address: Address? {
        guard case .hostPort(let host, let port)? = connection.currentPath?.remoteEndpoint, case .ipv4(let a) = host else { return nil }
        return Address(host: a.rawValue.map { String($0) }.joined(separator: "."), port: Int(port.rawValue))
    }

    func send(_ b: [UInt8]) {
        connection.send(content: Data(b), completion: .contentProcessed { [weak self] e in
            if e != nil { self?.close() }
        })
    }

    func receive() async throws -> [UInt8]? {
        if lock.withLock({ closed }) { return nil }
        return try await withCheckedThrowingContinuation { k in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, over, e in
                if let data, !data.isEmpty {
                    k.resume(returning: [UInt8](data))
                } else if let e {
                    k.resume(throwing: Self.meaning(e))
                } else {
                    k.resume(returning: over ? nil : [])
                }
            }
        }
    }

    func close() {
        let first = lock.withLock {
            defer { closed = true }
            return !closed
        }
        if first { connection.cancel() }
    }
}

/// Plain lines, for `TvCall`.
struct NetDialer: Dialer {
    func open(_ to: Address, seconds: Double) async throws -> Line { try await NetLine.open(to, seconds: seconds) }
}
