import SwiftUI
import UIKit

/// Pairing a TV, step by step: the TV shows a code of six digits for its Tele (sending, and the keyboard), then its own
/// remote shows one of six letters and digits for the keys. Each is typed here once, and never again.
@MainActor
final class Pairing: ObservableObject, Identifiable {
    enum Step: Equatable {
        /// Waiting for the TV to show a code.
        case asking
        /// The code of Tele's own link, then the remote's.
        case link, remote
    }

    nonisolated let id = UUID()
    @Published private(set) var step = Step.asking
    @Published private(set) var name: String
    @Published private(set) var typed = ""
    /// What went wrong, if something did; `over`: this try is over, and "Try again" starts another.
    @Published private(set) var trouble: String?
    @Published private(set) var over = false
    @Published private(set) var busy = false
    /// Goes up with each wrong code (the boxes shake).
    @Published private(set) var wrong = 0
    /// The demo TV's code, for its screen.
    @Published private(set) var demoCode: String?

    static let length = 6
    private weak var home: HomeModel?
    private let found: Found?
    private var tv: Tv?
    private var tvId = ""
    private var remote: AtvPairing?
    private var job: Task<Void, Never>?

    init(found: Found, home: HomeModel) {
        self.found = found
        self.home = home
        name = found.name
        start()
    }

    init(remoteOf t: Tv, home: HomeModel) {
        found = nil
        tv = t
        self.home = home
        name = t.name
        start()
    }

    /// Starts, or starts over where it stopped: with the TV paired already, only its remote is left.
    func start() {
        job?.cancel()
        remote?.close()
        remote = nil
        trouble = nil
        over = false
        busy = false
        typed = ""
        step = .asking
        job = Task {
            if let tv { await askRemote(tv) } else if let found { await askLink(found) }
        }
    }

    /// Closed before it's over.
    func cancel() {
        job?.cancel()
        remote?.close()
        home?.pairingDone()
    }

    // MARK: - Typing the code

    func type(_ c: Character) {
        guard step != .asking, !busy, !over, typed.count < Self.length else { return }
        trouble = nil
        typed.append(c)
        if typed.count == Self.length { submit() }
    }

    func delete() {
        guard !busy, !typed.isEmpty else { return }
        typed.removeLast()
    }

    private func submit() {
        busy = true
        let code = typed
        job = Task {
            if step == .link { await linkCode(code) } else { await remoteCode(code) }
        }
    }

    private func notTheCode() {
        busy = false
        typed = ""
        wrong += 1
        trouble = "That’s not the code on \(name). Try again."
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    private func stop(_ words: String) {
        busy = false
        over = true
        typed = ""
        trouble = words
    }

    // MARK: - Tele's own link

    private func askLink(_ f: Found) async {
        if f.id == Tv.demoId {
            try? await Task.sleep(nanoseconds: 500_000_000)
            demoCode = "482913"
            step = .link
            return
        }
        do {
            let phone = Store.shared.read().phone
            // The TV starts one pairing every 4 seconds: just after another, it takes a moment.
            for attempt in 0... {
                do {
                    let r = try await TvLink.call.startPairing(f.address, phone: phone, phoneName: UIDevice.current.model)
                    name = r.tv.name
                    tvId = r.tv.id
                    break
                } catch LinkError.refused(_, "wait") where attempt < 5 {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            step = .link
        } catch {
            if !Task.isCancelled { stop(Words.why(error, name)) }
        }
    }

    private func linkCode(_ code: String) async {
        guard let f = found else { return }
        if f.id == Tv.demoId {
            guard code == demoCode else { return notTheCode() }
            await linked(Tv.demo())
            return
        }
        do {
            let phone = Store.shared.read().phone
            let key = try await TvLink.call.pair(f.address, phone: phone, tv: tvId, code: code)
            await linked(Tv(id: tvId, name: name, address: f.address, key: key, used: Date()))
        } catch LinkError.refused(_, "code") {
            notTheCode()
        } catch {
            stop(Words.why(error, name))
        }
    }

    private func linked(_ t: Tv) async {
        tv = t
        home?.paired(t)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        busy = false
        typed = ""
        step = .asking
        try? await Task.sleep(nanoseconds: 900_000_000) // the TV's first code goes away
        if !Task.isCancelled { await askRemote(t) }
    }

    // MARK: - The TV's own remote

    private func askRemote(_ t: Tv) async {
        if t.isDemo {
            demoCode = "7C41E9"
            step = .remote
            return
        }
        do {
            let me = try await Task.detached(priority: .userInitiated) { try Me.own() }.value
            let at = Store.shared.read().tvs.first { $0.id == t.id }?.address ?? t.address
            let line = try await me.line(at.host, port: Atv.pairPort)
            remote = try await AtvPairing(line, mine: me.key, name: "Tele on \(UIDevice.current.name)")
            step = .remote
        } catch LinkError.nobodyHome {
            // No remote service on this TV: sending is what it takes, and that's paired. (Or it's starting: the remote's page asks it again.)
            Store.shared.change { $0.change(t.id) { $0.sendOnly = !$0.hasRemote } }
            home?.pairingDone()
        } catch {
            if !Task.isCancelled { stop(Words.remote(error, name)) }
        }
    }

    private func remoteCode(_ code: String) async {
        guard let t = tv else { return }
        if t.isDemo {
            guard code == demoCode else { return notTheCode() }
            return finished(t)
        }
        do {
            guard try await remote?.finish(code) == true else { return notTheCode() }
            remote?.close()
            finished(t)
        } catch {
            stop("The code ran out. Try again for a new one.")
        }
    }

    private func finished(_ t: Tv) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        Store.shared.change {
            $0.change(t.id) {
                $0.pin = nil // the first session keeps the TV's fingerprint
                $0.own = Me.byOwnName ? true : nil
                $0.sendOnly = false
            }
        }
        home?.pairingDone()
    }
}
