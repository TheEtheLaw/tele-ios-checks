import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// This iPhone's screen on its way to a TV ("Show my screen"), and what the TV says back, on a line of its own: the same as the TV app's
/// ScreenWire. The TV gives the line's port and both sides a number for this once (`TvCall.screen`); the line's keys come of the pair's key
/// and those two. Every part is encrypted and can't be changed or sent twice (AES-GCM, counted): an iPhone's screen shows all that's on it.
///
/// A part: its length (4 bytes), then, encrypted, what it is (1 byte), its moment on this iPhone's clock (8 bytes, microseconds) and what's
/// in it, and the seal (16 bytes).
enum ScreenWire {
    static let version = 1
    /// What this iPhone says: what a decoder starts from (codec 1, width 2, height 2, Annex B); a picture (1: whole in itself, Annex B); the
    /// sound's kind (kind 1, rate 4, samples a packet 2); a packet of it; its own screen off (1) or back (0); it's over; still here.
    enum Mine { static let start: UInt8 = 1, picture: UInt8 = 2, sound: UInt8 = 3, packet: UInt8 = 4, rests: UInt8 = 5, bye: UInt8 = 6, here: UInt8 = 7 }
    /// What the TV says: a whole picture, please; closed on the TV; it's on the TV's screen; at most this many bits a second.
    enum Theirs { static let whole: UInt8 = 1, closed: UInt8 = 2, seen: UInt8 = 3, slower: UInt8 = 4 }
    static let h264: UInt8 = 1, hevc: UInt8 = 2
    /// No part is bigger.
    static let most = 8 << 20

    /// One way's key; `mine`: this iPhone's parts.
    static func key(_ pair: [UInt8], phone: String, tv: String, mine: Bool) -> [UInt8] {
        let k = Bits.hmac(pair, Array("tele screen \(version)|\(phone)|\(tv)".utf8))
        return Array(mine ? k[..<16] : k[16..<32])
    }

    private static func nonce(_ n: UInt64) throws -> AES.GCM.Nonce { try AES.GCM.Nonce(data: Data([0, 0, 0, 0] + bytes(n))) }

    /// The highest byte first.
    static func bytes<T: FixedWidthInteger>(_ v: T) -> [UInt8] {
        (0..<MemoryLayout<T>.size).reversed().map { UInt8(truncatingIfNeeded: v >> T($0 * 8)) }
    }

    /// Makes one side's parts, each ready to send.
    struct Out {
        private let key: SymmetricKey
        private var count: UInt64 = 0

        init(_ key: [UInt8]) { self.key = SymmetricKey(data: Data(key)) }

        mutating func part(_ what: UInt8, at us: Int64 = 0, _ head: [UInt8] = [], _ body: Data = Data()) throws -> Data {
            let n = 9 + head.count + body.count
            guard n <= ScreenWire.most else { throw LinkError.odd("too much for one part") }
            var plain = Data(capacity: n)
            plain.append(what)
            plain.append(contentsOf: bytes(us))
            plain.append(contentsOf: head)
            plain.append(body)
            let length = Data(bytes(UInt32(n)))
            let box = try AES.GCM.seal(plain, using: key, nonce: nonce(count), authenticating: length)
            count += 1
            var out = Data(capacity: 4 + n + 16)
            out.append(length)
            out.append(box.ciphertext)
            out.append(box.tag)
            return out
        }
    }

    /// Reads the other side's.
    struct In {
        struct Part: Equatable {
            let what: UInt8
            let at: Int64
            let body: [UInt8]
        }

        private let key: SymmetricKey
        private var count: UInt64 = 0
        private var got = [UInt8]()

        init(_ key: [UInt8]) { self.key = SymmetricKey(data: Data(key)) }

        mutating func take(_ more: [UInt8]) { got += more }

        /// The next whole part, or nil until more comes; throws when it isn't the other side's.
        mutating func next() throws -> Part? {
            guard got.count >= 4 else { return nil }
            let n = got[..<4].reduce(0) { $0 << 8 | Int($1) }
            guard (9...ScreenWire.most).contains(n) else { throw LinkError.odd("not a part") }
            guard got.count >= 4 + n + 16 else { return nil }
            let box = try AES.GCM.SealedBox(nonce: nonce(count), ciphertext: Data(got[4..<(4 + n)]), tag: Data(got[(4 + n)..<(20 + n)]))
            guard let plain = try? [UInt8](AES.GCM.open(box, using: key, authenticating: Data(got[..<4]))) else { throw LinkError.odd("not from the other side") }
            count += 1
            got.removeFirst(20 + n)
            return Part(what: plain[0], at: plain[1..<9].reduce(Int64(0)) { $0 << 8 | Int64($1) }, body: Array(plain[9...]))
        }
    }
}

/// What waits to go to the TV, sound before pictures. When the Wi-Fi can't keep up it asks for fewer bits; when it's well behind, what
/// waits is left out and it goes on from a whole picture, so the TV is never far behind the iPhone. The same as the Android app's
/// ScreenLine. Times in seconds.
struct ScreenQueue {
    struct Item {
        let what: UInt8
        let at: Int64
        let head: [UInt8]
        let body: Data
        let since: Double
    }

    /// What the encoder is asked for.
    struct Ask: Equatable {
        /// The next picture whole in itself.
        var whole = false
        /// This many bits a second from now on.
        var bits: Int?
    }

    /// A picture that has waited this long: fewer bits; this long: the ones that wait are left out.
    static let tight = 0.11, late = 0.42, least = 1_200_000

    private var pictures = [Item](), sounds = [Item]()
    private(set) var bits: Int
    private var most: Int
    private var skips = false
    private var lessAt = -1.0, easyAt = 0.0
    private(set) var left = 0

    init(most: Int) {
        self.most = most
        bits = most
    }

    var isEmpty: Bool { pictures.isEmpty && sounds.isEmpty }

    /// How long the oldest picture has waited.
    func waits(_ now: Double) -> Double { pictures.first { $0.what == ScreenWire.Mine.picture }.map { now - $0.since } ?? 0 }

    mutating func start(_ codec: UInt8, _ w: Int, _ h: Int, _ start: Data, now: Double) {
        skips = false
        pictures.append(Item(what: ScreenWire.Mine.start, at: 0, head: [codec] + ScreenWire.bytes(UInt16(w)) + ScreenWire.bytes(UInt16(h)), body: start, since: now))
    }

    mutating func picture(_ b: Data, whole: Bool, at us: Int64, now: Double) -> Ask {
        var ask = Ask()
        let w = waits(now)
        if whole { // nothing before it is needed anymore
            if w > 0.05 { drop() }
            skips = false
        } else if skips {
            left += 1
            return ask
        } else if w > Self.late {
            drop()
            left += 1
            skips = true
            ask.whole = true
            ask.bits = less(0.6, now)
            return ask
        }
        if w > Self.tight { ask.bits = less(0.75, now) }
        else if w > 0.035 { easyAt = now }
        else if bits < most, now - easyAt > 3 {
            easyAt = now
            bits = min(most, bits * 6 / 5 + 200_000)
            ask.bits = bits
        }
        pictures.append(Item(what: ScreenWire.Mine.picture, at: us, head: [whole ? 1 : 0], body: b, since: now))
        return ask
    }

    /// The pictures that wait go; a start that waits stays.
    private mutating func drop() {
        left += pictures.filter { $0.what == ScreenWire.Mine.picture }.count
        pictures = pictures.last { $0.what == ScreenWire.Mine.start }.map { [$0] } ?? []
    }

    private mutating func less(_ by: Double, _ now: Double) -> Int? {
        easyAt = now
        guard now - lessAt >= 0.6 || lessAt < 0, bits > Self.least else { return nil }
        lessAt = now
        bits = max(Self.least, Int(Double(bits) * by))
        return bits
    }

    /// The TV says how much it takes: how many bits now.
    mutating func slower(_ to: Int) -> Int {
        most = min(most, max(Self.least, to))
        bits = min(bits, most)
        return bits
    }

    /// Sound from here on: 16-bit stereo at `rate`, `per` samples a packet.
    mutating func sound(rate: Int, per: Int, now: Double) {
        sounds.append(Item(what: ScreenWire.Mine.sound, at: 0, head: [1] + ScreenWire.bytes(UInt32(rate)) + ScreenWire.bytes(UInt16(per)), body: Data(), since: now))
    }

    mutating func packet(_ b: Data, at us: Int64, now: Double) {
        // More than a second waits: the oldest go.
        while sounds.count > 60, let i = sounds.firstIndex(where: { $0.what == ScreenWire.Mine.packet }) { sounds.remove(at: i) }
        sounds.append(Item(what: ScreenWire.Mine.packet, at: us, head: [], body: b, since: now))
    }

    mutating func say(_ what: UInt8, _ head: [UInt8] = [], now: Double) {
        sounds.append(Item(what: what, at: 0, head: head, body: Data(), since: now))
    }

    mutating func next() -> Item? {
        if !sounds.isEmpty { return sounds.removeFirst() }
        return pictures.isEmpty ? nil : pictures.removeFirst()
    }
}
