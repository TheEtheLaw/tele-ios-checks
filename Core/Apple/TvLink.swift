import Foundation

/// Talking to a TV's Tele, for the app and its Share sheet alike.
enum TvLink {
    static let call = TvCall(dialer: NetDialer(), keep: { key in Store.shared.change { $0.sealed(key) } })

    static func signer(_ tv: Tv) -> TvCall.Signer { .init(phone: Store.shared.read().phone, key: tv.key, sealed: tv.sealed ?? false) }

    /// Sends a TV a link or words: at its last address, else wherever it is on the Wi-Fi now (kept for next time). A TV
    /// that no longer knows this iPhone is forgotten here too.
    static func send(_ tv: Tv, text: String, subject: String? = nil, share: Bool = false) async throws -> TvCall.Did {
        if tv.isDemo { return Demo.open(text, subject) }
        let who = signer(tv)
        do {
            do {
                return used(tv, tv.address, try await call.send(tv.address, as: who, text: text, subject: subject, share: share))
            } catch let e as LinkError {
                if case .refused = e { throw e }
                guard let f = await Finder.find(tv.id, seconds: 6), f.address != tv.address else { throw e }
                return used(tv, f.address, try await call.send(f.address, as: who, text: text, subject: subject, share: share))
            }
        } catch LinkError.refused(let status, "unpaired") {
            Store.shared.change { $0.forget(tv.id) }
            throw LinkError.refused(status: status, why: "unpaired")
        }
    }

    private static func used(_ tv: Tv, _ at: Address, _ did: TvCall.Did) -> TvCall.Did {
        Store.shared.change {
            $0.change(tv.id) {
                $0.address = at
                $0.used = Date()
            }
        }
        return did
    }
}

/// What the demo TV does with something sent to it. The films are made up.
enum Demo {
    static let films = ["The Quiet Orchard", "Low Tide Radio", "Nine Lanterns", "The Last Ferry North", "Orbit Street", "Paper Harbor", "A Map of Rain", "Saltwater Postcards"]
    /// Why each of its picks is there, as a TV says it.
    static let why = ["Nine Lanterns": "New to stream", "The Last Ferry North": "Because you watched The Quiet Orchard", "Orbit Street": "Highly rated",
                      "Paper Harbor": "In theaters", "A Map of Rain": "Hidden gems", "Saltwater Postcards": "New to stream"]

    static func open(_ text: String, _ subject: String?) -> TvCall.Did {
        let words = [subject, text].compactMap { $0 }.joined(separator: " ").lowercased()
        let link = text.lowercased().contains("://")
        let did: TvCall.Did
        if let f = films.first(where: { words.contains($0.lowercased()) }) {
            did = .init(ok: true, name: f, said: "Playing on the demo TV")
        } else if link {
            did = .init(ok: true, name: subject.flatMap { $0.isEmpty ? nil : $0 } ?? "Your link", said: "Opened on the demo TV")
        } else {
            did = .init(ok: true, name: "“\(text.trimmingCharacters(in: .whitespacesAndNewlines))”", said: "Searching on the demo TV")
        }
        Store.shared.change {
            $0.demo = DemoSent(name: did.name, link: link, at: Date())
            $0.change(Tv.demoId) { $0.used = Date() }
        }
        return did
    }
}
