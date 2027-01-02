import Foundation

/// A TV this iPhone is paired with.
struct Tv: Codable, Equatable, Identifiable, Sendable {
    /// The TV's own id, and its name as it says it.
    var id, name: String
    /// Where it was last.
    var address: Address
    /// The pair's key: every request to the TV is signed with it.
    var key: [UInt8]
    /// When it was used last (the one used last opens first).
    var used: Date
    /// Its own remote's fingerprint, once a remote session has worked (nil: not yet).
    var pin: String?
    /// Its remote knows this iPhone by the iPhone's own name (`Me`), not by the one all phones had at first (nil: it was paired then).
    var own: Bool?
    /// It has no remote of Android TV's (a Samsung TV): it takes what's sent to it, not keys.
    var sendOnly = false
    /// What it says it is ("box", "stick", "projector", "portable", "tv"; nil: it hasn't said).
    var kind: String?
    /// Its place on the street, when he picked one (`Places`); nil: the one that goes with it.
    var place: Int?
    /// It has taken encrypted requests with this key: nothing goes to it in any other way again (nil: not yet).
    var sealed: Bool?

    /// It has a remote of its own, whatever its port says just now: this iPhone has used it, or it's a thing that runs Android TV. (One that was
    /// just turned on answers as Tele before its own remote is up, and was taken for a Samsung TV then: its keys went away.)
    var hasRemote: Bool { pin != nil || own == true || ["box", "stick", "projector", "portable"].contains(kind ?? "") }

    /// The demo: a TV that's only in the app, for anyone without a TV that runs Tele.
    static let demoId = String(repeating: "0", count: 32)
    static func demo() -> Tv { Tv(id: demoId, name: "Demo TV", address: Address(host: "0.0.0.0", port: 0), key: [], used: Date()) }
    var isDemo: Bool { id == Self.demoId }
}

/// Something sent to the demo TV.
struct DemoSent: Codable, Equatable {
    let name: String
    let link: Bool
    let at: Date
}

/// All that Tele keeps, on this iPhone only: the TVs, and what they know this iPhone by. Deleting the app deletes it.
struct Kept: Codable, Equatable {
    /// This iPhone's id on the link.
    var phone = Wire.newId()
    /// This iPhone's key and certificate for the TVs' own remotes (made when first needed).
    var ownKey: Data?
    var ownCertificate: Data?
    /// The ones from when all phones had one name, for the TVs paired then.
    var remoteKey: Data?
    var remoteCertificate: Data?
    var tvs = [Tv]()
    /// What was sent to the demo TV last, for its screen.
    var demo: DemoSent?
    /// TVs on this Wi-Fi that he has seen offered and hasn't paired (by id): they aren't offered on the remote's page again.
    var seen: [String]?

    /// The TVs, the one used last first.
    var inOrder: [Tv] { tvs.sorted { $0.used > $1.used } }

    /// Where this iPhone's screen goes ("Show my screen"): the TV in use, or the last one used that can take it.
    var screenTv: Tv? { inOrder.first { !$0.isDemo && !$0.sendOnly } }

    /// Taken for one without a remote by an older version, which it isn't.
    mutating func putRight() {
        for i in tvs.indices where tvs[i].sendOnly && tvs[i].hasRemote { tvs[i].sendOnly = false }
    }

    /// Adds a TV, or takes the place of the one with its id.
    mutating func put(_ tv: Tv) {
        guard let i = tvs.firstIndex(where: { $0.id == tv.id }) else { return tvs.append(tv) }
        let old = tvs[i]
        tvs[i] = tv
        if tv.kind == nil { tvs[i].kind = old.kind }
        if tv.own == nil { tvs[i].own = old.own } // the link was paired again, not its remote
        if tv.place == nil { tvs[i].place = old.place } // paired again: it stays where he put it
    }

    /// Changes a TV if it's still kept.
    mutating func change(_ id: String, _ how: (inout Tv) -> Void) {
        if let i = tvs.firstIndex(where: { $0.id == id }) { how(&tvs[i]) }
    }

    mutating func forget(_ id: String) { tvs.removeAll { $0.id == id } }

    /// The TV of this pair's key takes encrypted requests.
    mutating func sealed(_ key: [UInt8]) {
        if let i = tvs.firstIndex(where: { $0.key == key && !$0.isDemo }) { tvs[i].sealed = true }
    }
}

/// What went wrong, in words for the person holding the iPhone.
enum Words {
    static func why(_ e: Error, _ tv: String) -> String {
        if case LinkError.refused(_, let why) = e {
            switch why {
            case "unpaired": return "\(tv) doesn’t know this iPhone anymore. Pair it again."
            case "busy": return "Another phone is pairing with \(tv) right now. Try again in a few minutes."
            case "wait": return "Try again in a moment."
            case "code": return "That’s not the code on \(tv). Try again."
            case "tries": return "That was three tries. Pair again for a new code."
            case "no pairing": return "The code ran out. Pair again for a new one."
            case "time": return "This iPhone’s clock and \(tv)’s are far apart. Check the time on both."
            case "empty": return "There was nothing to send."
            case "gone": return "That isn’t on \(tv) anymore."
            case "old": return "Tele on \(tv) is too old for this app. It updates by itself within a day."
            default: return "\(tv) said no (\(why))."
            }
        }
        if case LinkError.notAllowed = e { return "Tele isn’t allowed on your local network. Turn it on in Settings." }
        return "Couldn’t reach \(tv). Is it on, and is this iPhone on the same Wi-Fi?"
    }

    /// What the TV made of something sent to it: what it is, and what it did; or why not, in the TV's own words (one with an app from before
    /// 4.74 only says that it couldn't tell).
    static func answer(_ d: TvCall.Did, _ tv: String) -> (title: String, line: String, ok: Bool) {
        if d.ok { return (d.name.isEmpty ? "Sent to \(tv)" : d.name, d.said, true) }
        if d.said.isEmpty || d.said.hasPrefix("Couldn't tell") { return ("Couldn’t tell what that is", "Try other words, or another link.", false) }
        return ("Not on \(tv)", d.said.hasSuffix(".") ? d.said : d.said + ".", false)
    }

    /// The same for the TV's own remote.
    static func remote(_ e: Error, _ tv: String) -> String {
        switch e {
        case LinkError.notAllowed: return "Local network is off for Tele. Turn it on in Settings."
        case LinkError.unreachable, LinkError.timedOut: return "Is \(tv) on, and is this iPhone on its Wi-Fi?"
        case AtvError.notReady, AtvError.quiet: return "\(tv)’s remote isn’t answering. Trying again."
        default: return "Couldn’t connect to \(tv)’s remote. Trying again."
        }
    }
}
