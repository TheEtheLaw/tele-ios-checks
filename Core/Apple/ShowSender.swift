import AudioToolbox
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import Network
import os

/// Shows this iPhone's screen on a TV with Tele ("Show my screen"): asks the TV, makes the pictures (`ShowEncoder`) and sends them and the
/// iPhone's sound on a line of their own, encrypted with the pair's key (`ScreenWire`), until it's stopped here or on the TV. It goes straight
/// to the TV over the Wi-Fi; nothing is kept. iOS runs this in a piece of the app of its own (Show/), which may use little memory: no more
/// than a few pictures wait.
final class ShowSender: @unchecked Sendable {
    /// Why it ended.
    enum End: Equatable {
        /// This iPhone did it.
        case here
        case onTv
        case line
        case cant(String)
    }

    private static let log = Logger(subsystem: "com.qwerno.homeremote", category: "show")

    private let queue = DispatchQueue(label: "com.qwerno.homeremote.show", qos: .userInteractive)
    private let tv: Tv, who: TvCall.Signer
    private let seen: () -> Void, over: (End) -> Void
    private var line: NWConnection?
    private var out: ScreenWire.Out?, back: ScreenWire.In?
    private var waiting: ScreenQueue?
    private var encoder: ShowEncoder?
    private var sending = false, ended = false, bye = false
    private var lastSent = 0.0
    private var beat: DispatchSourceTimer?
    private var rate = 0, quietFrom = 0.0, dark = false
    private var sent = 0, sounds = 0
    /// Where the TV is, and how it's gone so far, for its notes.
    private var spot: Address?
    private var told = false, held: CGImagePropertyOrientation?

    /// `over` is told once, on a queue of its own.
    init(_ tv: Tv, as who: TvCall.Signer, seen: @escaping () -> Void, over: @escaping (End) -> Void) {
        self.tv = tv
        self.who = who
        self.seen = seen
        self.over = over
    }

    /// Seconds, on the clock that iOS times its pictures by.
    private static var now: Double { CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())) }

    // MARK: - Starting

    func begin() {
        Task {
            do {
                let nonce = Wire.nonce()
                var at = tv.address
                let r: TvCall.Screen
                do {
                    r = try await TvLink.call.screen(at, as: who, nonce: nonce)
                } catch let e as LinkError {
                    if case .refused = e { throw e }
                    guard let f = await Finder.find(tv.id, seconds: 5), f.address != at else { throw e } // it may be at another address now
                    at = f.address
                    Store.shared.change { $0.change(tv.id) { $0.address = at } }
                    r = try await TvLink.call.screen(at, as: who, nonce: nonce)
                }
                let up = ScreenWire.key(who.key, phone: nonce, tv: r.nonce, mine: true), down = ScreenWire.key(who.key, phone: nonce, tv: r.nonce, mine: false)
                let found = at
                queue.async {
                    self.spot = found
                    self.open(found.host, r, up, down)
                }
            } catch LinkError.refused(let status, _) where status == 404 {
                end(.cant("Tele on \(tv.name) is too old for this. It updates by itself within a day."))
            } catch { end(.cant(Words.why(error, tv.name))) }
        }
    }

    private func open(_ host: String, _ r: TvCall.Screen, _ up: [UInt8], _ down: [UInt8]) {
        guard !ended else { return }
        out = ScreenWire.Out(up)
        back = ScreenWire.In(down)
        let most = ShowEncoder.most(hevc: r.hevc, r.w, r.h)
        waiting = ScreenQueue(most: most)
        let e = ShowEncoder(mostW: r.w, mostH: r.h, fps: min(60, max(24, r.fps)), hevc: r.hevc, bits: most, back: queue)
        e.start = { [weak self] codec, w, h, b in
            self?.waiting?.start(codec, w, h, b, now: Self.now)
            self?.send()
        }
        e.picture = { [weak self] b, whole, at in self?.made(b, whole, at) }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 6
        let p = NWParameters(tls: nil, tcp: tcp)
        p.prohibitedInterfaceTypes = [.cellular]
        p.serviceClass = .interactiveVideo
        let l = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(clamping: r.port)) ?? 1, using: p)
        line = l
        l.stateUpdateHandler = { [weak self] s in
            guard let self, !self.ended else { return }
            switch s {
            case .ready:
                self.encoder = e // the pictures go from here on
                self.hear()
                self.tick()
            case .failed, .cancelled: self.finish(.line)
            case .waiting: self.finish(.cant("Couldn’t reach \(self.tv.name). Is it on, and is this iPhone on the same Wi-Fi?"))
            default: break
            }
        }
        l.start(queue: queue)
    }

    /// Says it's still here when a second goes by with nothing else: a screen that doesn't move sends nothing.
    private func tick() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 0.5)
        t.setEventHandler { [weak self] in
            guard let self, !self.ended else { return }
            if !self.told, self.sent > 90 {
                self.told = true
                self.note(self.numbers)
            }
            guard !self.sending, Self.now - self.lastSent > 0.9 else { return }
            self.waiting?.say(ScreenWire.Mine.here, now: Self.now)
            self.send()
        }
        t.resume()
        beat = t
    }

    // MARK: - From iOS

    /// The screen as it is now. iOS gives it as the iPhone is made; `held`: which way it's held.
    func screen(_ b: CMSampleBuffer, held: CGImagePropertyOrientation) {
        queue.sync { // (the picture is iOS's own again after this)
            guard !ended, let encoder, let p = CMSampleBufferGetImageBuffer(b) else { return }
            if dark { rest(false) }
            self.held = held
            // (ReplayKit calls it "left" when the top of what's seen is on the picture's left.)
            let turn: ShowEncoder.Turn = switch held {
            case .left, .leftMirrored: .clockwise
            case .right, .rightMirrored: .counter
            case .down, .downMirrored: .over
            default: .none
            }
            if !encoder.take(p, turn, at: CMSampleBufferGetPresentationTimeStamp(b)) { finish(.cant("This iPhone couldn’t send its screen.")) }
        }
    }

    /// What the iPhone's apps play, as iOS gives it.
    func sound(_ b: CMSampleBuffer) {
        queue.async { [self] in
            guard !ended, encoder != nil, let s = Self.pcm(b) else { return }
            let now = Self.now
            if s.rate != rate {
                rate = s.rate
                waiting?.sound(rate: rate, per: 480, now: now)
                quietFrom = now
            }
            if !s.quiet { quietFrom = now }
            guard now - quietFrom < 2 else { return } // two seconds of silence are sent, then none
            let at = ShowEncoder.micros(CMSampleBufferGetPresentationTimeStamp(b))
            var i = 0
            while i < s.data.count { // about 10 ms at a time
                let n = min(480 * 4, s.data.count - i)
                waiting?.packet(s.data.subdata(in: i..<(i + n)), at: at + Int64(i / 4) * 1_000_000 / Int64(rate), now: now)
                sounds += 1
                i += n
            }
            send()
        }
    }

    /// The iPhone's own screen went dark, or came back.
    func rests(_ on: Bool) { queue.async { self.rest(on) } }

    private func rest(_ on: Bool) {
        guard !ended, encoder != nil, on != dark else { return }
        dark = on
        waiting?.say(ScreenWire.Mine.rests, [on ? 1 : 0], now: Self.now)
        send()
    }

    /// Ends it from here.
    func stop() {
        queue.async { [self] in
            guard !ended, !bye else { return }
            bye = true
            guard line?.state == .ready, let d = try? out?.part(ScreenWire.Mine.bye) else { return finish(.here) }
            line?.send(content: d, completion: .contentProcessed { [weak self] _ in self?.finish(.here) })
            queue.asyncAfter(deadline: .now() + 0.5) { self.finish(.here) } // a line that's stuck isn't waited for
        }
    }

    // MARK: - The line

    private func made(_ b: Data, _ whole: Bool, _ at: Int64) {
        guard !ended, let ask = waiting?.picture(b, whole: whole, at: at, now: Self.now) else { return }
        if let to = ask.bits { encoder?.bits(to) }
        if ask.whole { encoder?.whole() }
        send()
    }

    /// One part after another: what waits, waits here, where it can still be left out.
    private func send() {
        guard !ended, !bye, !sending, let line, let i = waiting?.next() else { return }
        guard let d = try? out?.part(i.what, at: i.at, i.head, i.body) else { return finish(.line) }
        sending = true
        if i.what == ScreenWire.Mine.picture { sent += 1 }
        lastSent = Self.now
        line.send(content: d, completion: .contentProcessed { [weak self] e in
            guard let self else { return }
            self.sending = false
            if e != nil { self.finish(.line) } else { self.send() }
        })
    }

    private func hear() {
        line?.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] d, _, done, e in
            guard let self, !self.ended else { return }
            if let d, !d.isEmpty {
                self.back?.take([UInt8](d))
                do {
                    while let p = try self.back?.next() {
                        switch p.what {
                        case ScreenWire.Theirs.whole: self.encoder?.whole()
                        case ScreenWire.Theirs.seen: self.seen()
                        case ScreenWire.Theirs.closed: return self.finish(.onTv)
                        case ScreenWire.Theirs.slower:
                            if p.body.count >= 4, let to = self.waiting?.slower(p.body[..<4].reduce(0) { $0 << 8 | Int($1) }) { self.encoder?.bits(to) }
                        default: break // a newer TV's
                        }
                    }
                } catch { return self.finish(.line) }
            }
            if done || e != nil { return self.finish(.line) }
            self.hear()
        }
    }

    private func end(_ why: End) { queue.async { self.finish(why) } }

    private func finish(_ how: End) {
        guard !ended else { return }
        ended = true
        let why = bye && how == .line ? End.here : how // (the TV closes the line at the goodbye)
        let last = "over (\(why)): \(numbers)"
        Self.log.info("\(last, privacy: .public)")
        if why != .here { note(last) }
        beat?.cancel()
        line?.cancel()
        encoder?.close()
        encoder = nil
        waiting = nil
        let tell = over
        DispatchQueue.global().async { tell(why) }
    }

    /// How it goes, in numbers.
    private var numbers: String {
        "\(encoder?.name ?? "no encoder yet"), held \(held.map { "\($0.rawValue)" } ?? "?"), \(sent) pictures, \(waiting?.left ?? 0) left out, \(sounds) packets of sound at \(rate) Hz"
    }

    /// A line for the TV's own notes: an iPhone's can't be looked at, and what went wrong is seen there.
    private func note(_ s: String) {
        guard let spot else { return }
        let who = who
        Task { try? await TvLink.call.note(spot, as: who, "screen: " + s) }
    }

    // MARK: - Sound, as the TV takes it

    /// 16-bit stereo, the low byte first, out of whatever iOS gives; whether it's all silence.
    static func pcm(_ b: CMSampleBuffer) -> (data: Data, rate: Int, quiet: Bool)? {
        guard let f = CMSampleBufferGetFormatDescription(b), let a = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee, a.mFormatID == kAudioFormatLinearPCM,
              a.mSampleRate >= 8000, let d = CMSampleBufferGetDataBuffer(b) else { return nil }
        let n = CMBlockBufferGetDataLength(d), frames = CMSampleBufferGetNumSamples(b)
        var raw = [UInt8](repeating: 0, count: n)
        guard n > 0, CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: n, destination: &raw) == noErr else { return nil }
        let flags = a.mFormatFlags, big = flags & kAudioFormatFlagIsBigEndian != 0, float = flags & kAudioFormatFlagIsFloat != 0, apart = flags & kAudioFormatFlagIsNonInterleaved != 0
        let size = Int(a.mBitsPerChannel) / 8, channels = max(1, Int(a.mChannelsPerFrame))
        guard float ? size == 4 : size == 2 || size == 4, n >= frames * channels * size else { return nil }
        func sample(_ i: Int, _ c: Int) -> Int16 {
            let at = (apart ? c * frames + i : i * channels + c) * size
            if size == 2 { return Int16(bitPattern: big ? UInt16(raw[at]) << 8 | UInt16(raw[at + 1]) : UInt16(raw[at + 1]) << 8 | UInt16(raw[at])) }
            let v = (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(raw[at + (big ? $1 : 3 - $1)]) }
            return float ? Int16(max(-1, min(1, Float(bitPattern: v))) * 32767) : Int16(truncatingIfNeeded: Int32(bitPattern: v) >> 16)
        }
        var out = Data(count: frames * 4), quiet = true
        out.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in
            for i in 0..<frames {
                let l = sample(i, 0), r = channels > 1 ? sample(i, 1) : l
                if l != 0 || r != 0 { quiet = false }
                p.storeBytes(of: l.littleEndian, toByteOffset: 4 * i, as: Int16.self)
                p.storeBytes(of: r.littleEndian, toByteOffset: 4 * i + 2, as: Int16.self)
            }
        }
        return (out, Int(a.mSampleRate), quiet)
    }
}
