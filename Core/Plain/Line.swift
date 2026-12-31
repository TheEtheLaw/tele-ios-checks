import Foundation

/// One connection to a TV: bytes there and back.
protocol Line: AnyObject, Sendable {
    /// Sends these after what was sent before; if it can't, the line closes and `receive` says why.
    func send(_ b: [UInt8])
    /// What came next, or nil once the TV closed the line.
    func receive() async throws -> [UInt8]?
    func close()
}

/// A line with TLS on it, and who's at the other end.
protocol SecureLine: Line {
    /// The TV's certificate (DER).
    var theirs: [UInt8] { get }
}

/// Where a TV's Tele answers on the Wi-Fi.
struct Address: Hashable, Codable, Sendable {
    var host: String
    var port: Int

    /// An address as someone would type it: "192.168.1.8", "192.168.1.8:8791" or the TV's page "http://192.168.1.8:8791/phone".
    init?(typed: String) {
        var s = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for p in ["http://", "https://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), Address.isIPv4(String(parts[0])) else { return nil }
        var port = Wire.port
        if parts.count == 2 {
            guard let p = Int(parts[1]), (1...65535).contains(p) else { return nil }
            port = p
        }
        self.init(host: String(parts[0]), port: port)
    }

    init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    static func isIPv4(_ s: String) -> Bool {
        let p = s.split(separator: ".", omittingEmptySubsequences: false)
        return p.count == 4 && p.allSatisfy { $0.count <= 3 && $0.allSatisfy(\.isASCII) && (Int($0).map { (0...255).contains($0) } ?? false) }
    }
}

/// Opens lines to TVs.
protocol Dialer: Sendable {
    /// A plain line, open within `seconds`.
    func open(_ to: Address, seconds: Double) async throws -> Line
}

/// Something that must be over within `seconds`; if it isn't, `stop` ends it and this throws `LinkError.timedOut`.
func within<T: Sendable>(_ seconds: Double, stop: @escaping @Sendable () -> Void = {}, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T?.self) { g in
        g.addTask { try await work() }
        g.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return nil
        }
        defer { g.cancelAll() }
        while let r = try await g.next() {
            if let r { return r }
            stop()
            throw LinkError.timedOut
        }
        throw LinkError.timedOut
    }
}

/// What can go wrong between this iPhone and a TV's Tele.
enum LinkError: Error, Equatable {
    /// The TV said no, and its word for why ("code", "tries", "unpaired", "busy", ...).
    case refused(status: Int, why: String)
    /// Nothing answers at the TV's address.
    case unreachable
    /// Something answers there, but not on this port.
    case nobodyHome
    /// iOS keeps this app off the local network (Settings, Privacy & Security, Local Network).
    case notAllowed
    /// The other end didn't take this iPhone's certificate, or TLS failed some other way.
    case tls
    case timedOut
    /// The line closed too soon, or what came wasn't what a TV says.
    case odd(String)
}
