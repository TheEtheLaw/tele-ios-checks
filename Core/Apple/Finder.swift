import Combine
import Foundation
import Network

/// A TV running Tele, found on this Wi-Fi.
struct Found: Identifiable, Equatable, Sendable {
    let id, name: String
    let address: Address
}

/// Finds the TVs that run Tele on this Wi-Fi: each says it's there (Bonjour) with its id. On a Wi-Fi that doesn't pass
/// that on, each address of this iPhone's own network is asked once.
@MainActor
final class Finder: ObservableObject {
    @Published private(set) var found = [Found]()
    /// iOS keeps the app off the local network.
    @Published private(set) var denied = false
    /// It has looked for a while and there's nothing (more) yet.
    @Published private(set) var slow = false

    /// Bonjour's word for it (kDNSServiceErr_PolicyDenied).
    private static let policyDenied: Int32 = -65_570
    /// What Bonjour says now. While iOS's question about the local network is on the screen it says no too, so it counts as
    /// denied only once the app is in front again and it still says so.
    private var refused = false
    var inFront = true { didSet { weigh() } }
    private var weighing: Task<Void, Never>?

    private var browser: NWBrowser?
    private var jobs = [Task<Void, Never>](), waiting = [Task<Void, Never>]()
    /// The TVs by how they were found (their Bonjour name, or their address).
    private var by = [String: Found]()
    private var asked = Set<String>()
    private let call = TvCall(dialer: NetDialer())

    func start() {
        guard browser == nil else { return }
        slow = false
        let p = NWParameters()
        p.includePeerToPeer = false
        let b = NWBrowser(for: .bonjour(type: Wire.service, domain: nil), using: p)
        b.stateUpdateHandler = { [weak self] s in
            Task { @MainActor in self?.state(s) }
        }
        b.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in self?.results(results) }
        }
        browser = b
        b.start(queue: .main)
        wait()
    }

    /// Looks anew, for someone who's waiting for a TV to come up.
    func lookAgain() {
        guard browser != nil else { return start() }
        slow = false
        waiting.forEach { $0.cancel() }
        wait()
    }

    /// What to do when nothing comes: ask each address, and say so.
    private func wait() {
        waiting = [Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.askEachAddress()
        }, Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.slow = true
        }]
    }

    func stop() {
        browser?.cancel()
        browser = nil
        weighing?.cancel()
        (jobs + waiting).forEach { $0.cancel() }
        jobs = []
        waiting = []
        asked = []
        by = [:]
    }

    private func state(_ s: NWBrowser.State) {
        switch s {
        case .waiting(.dns(let code)), .failed(.dns(let code)):
            refused = code == Self.policyDenied
            weigh()
        case .ready:
            refused = false
            weigh()
        default:
            break
        }
        if case .failed = s { // iOS ended it (it does after a while in the background): again
            browser = nil
            start()
        }
    }

    private func results(_ all: Set<NWBrowser.Result>) {
        if !all.isEmpty {
            refused = false
            weigh()
        }
        var here = Set<String>()
        for r in all {
            guard case .service(let name, _, _, _) = r.endpoint else { continue }
            here.insert(name)
            guard by[name] == nil, asked.insert(name).inserted else { continue }
            let to = r.endpoint
            jobs.append(Task { [weak self, call] in
                // Its address, from a line to it; then the TV says who it is itself.
                for _ in 0..<3 {
                    if let l = try? await NetLine.open(to, seconds: 5) {
                        let a = l.address
                        l.close()
                        if let a, let h = try? await call.hello(a) {
                            self?.add(name, Found(id: h.id, name: h.name, address: a))
                            return
                        }
                    }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { return }
                }
                self?.asked.remove(name)
            })
        }
        for name in by.keys where !name.hasPrefix("address:") && !here.contains(name) {
            by[name] = nil
            asked.remove(name)
        }
        publish()
    }

    private func weigh() {
        weighing?.cancel()
        if !refused {
            denied = false
            return
        }
        guard inFront, !denied else { return }
        weighing = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled, self.refused, self.inFront else { return }
            self.denied = true
        }
    }

    private func add(_ how: String, _ f: Found) {
        guard browser != nil else { return }
        by[how] = f
        publish()
    }

    private func publish() {
        var seen = Set<String>()
        found = by.sorted { $0.key < $1.key }.map(\.value).filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Asks each address of this iPhone's own network (its last number, 1 to 254) whether Tele is there.
    private func askEachAddress() async {
        guard found.isEmpty, let mine = Self.wifiAddress(), let dot = mine.lastIndex(of: ".") else { return }
        let net = mine[...dot], call = call
        await withTaskGroup(of: Found?.self) { g in
            var next = 1
            func more() {
                while next < 255 {
                    let host = "\(net)\(next)"
                    next += 1
                    if host == mine { continue }
                    g.addTask {
                        let a = Address(host: host, port: Wire.port)
                        guard !Task.isCancelled, let l = try? await NetLine.open(a, seconds: 0.6) else { return nil }
                        l.close()
                        guard let h = try? await call.hello(a, seconds: 3) else { return nil }
                        return Found(id: h.id, name: h.name, address: a)
                    }
                    return
                }
            }
            for _ in 0..<24 { more() }
            while let f = await g.next() {
                if let f { add("address:\(f.address.host)", f) }
                if Task.isCancelled { break }
                more()
            }
        }
    }

    /// This iPhone's address on the Wi-Fi, or nil without one.
    nonisolated static func wifiAddress() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var at = first
        while let i = at?.pointee {
            defer { at = i.ifa_next }
            guard let a = i.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), String(cString: i.ifa_name) == "en0" else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a, socklen_t(a.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 { return String(cString: name) }
        }
        return nil
    }

    /// Looks for one TV by its id, for at most `seconds` (its address may have changed).
    static func find(_ id: String, seconds: Double) async -> Found? {
        let f = Finder()
        f.start()
        defer { f.stop() }
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !Task.isCancelled {
            if let x = f.found.first(where: { $0.id == id }) { return x }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return nil
    }
}
