#if canImport(HomeRemote)
import Foundation
@testable import HomeRemote

/// The app's own lines and certificate, for the tests on a Mac (the stand-in TV runs there, with real TLS).
struct TestNet: Dialer {
    static let host = "127.0.0.1", link = 18791, pair = Atv.pairPort, remote = Atv.remotePort, control = 18799

    func open(_ to: Address, seconds: Double) async throws -> Line { try await NetLine.open(to, seconds: seconds) }

    /// This iPhone, as a TV's remote knows it.
    struct Me {
        let certificate: [UInt8]
        let key: Der.RsaKey
        private let me: HomeRemote.Me

        init(_ name: String = "atvremote/0123456789abcdef") throws {
            let m = try HomeRemote.Me.make(name)
            me = try HomeRemote.Me(key: m.key, certificate: m.certificate)
            certificate = [UInt8](m.certificate)
            key = me.key
        }

        func line(_ port: Int) async throws -> SecureLine { try await me.line(TestNet.host, port: port) }
    }
}
#endif
