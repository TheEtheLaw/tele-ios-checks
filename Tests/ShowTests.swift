#if canImport(HomeRemote)
import AudioToolbox
import CoreMedia
import CoreVideo
import ImageIO
import XCTest
@testable import HomeRemote

/// "Show my screen" from end to end but for iOS's own part: made-up pictures and sound, as iOS gives them, through the app's sender to the
/// stand-in TV, which keeps what came (out/show) to be looked at.
final class ShowTests: XCTestCase {
    private let call = TvCall(dialer: TestNet())
    private let at = Address(host: TestNet.host, port: TestNet.link)

    private func state() async throws -> [String: Any] { try await TalkTests.control("/state") }
    private func screen() async throws -> [String: Any] { try await state()["screen"] as? [String: Any] ?? [:] }

    private func wait(_ what: String, _ seconds: Double = 6, _ ok: ([String: Any]) -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while true {
            let s = try await screen()
            if ok(s) { return }
            if Date() > end { return XCTFail("\(what): \(s)") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func paired() async throws -> (Tv, TvCall.Signer) {
        let phone = Wire.newId()
        for _ in 0..<20 {
            do {
                let tv = try await call.startPairing(at, phone: phone, phoneName: "A phone").tv
                let code = try await state()["code"] as? String ?? "", key = try await call.pair(at, phone: phone, tv: tv.id, code: code)
                return (Tv(id: tv.id, name: tv.name, address: at, key: key, used: Date()), .init(phone: phone, key: key))
            } catch LinkError.refused(_, let why) where why == "wait" || why == "busy" { try await Task.sleep(nanoseconds: 500_000_000) }
        }
        throw LinkError.timedOut
    }

    // MARK: - As iOS gives them

    /// An iPhone's screen held one way or another: dark, with a light square in the corner that's the top left for the eye, and a line that moves.
    private func picture(_ held: CGImagePropertyOrientation, _ step: Int) -> CMSampleBuffer {
        let w = 886, h = 1918
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
        let p = b!
        CVPixelBufferLockBaseAddress(p, [])
        let y = CVPixelBufferGetBaseAddressOfPlane(p, 0)!.assumingMemoryBound(to: UInt8.self), yr = CVPixelBufferGetBytesPerRowOfPlane(p, 0)
        let c = CVPixelBufferGetBaseAddressOfPlane(p, 1)!, cr = CVPixelBufferGetBytesPerRowOfPlane(p, 1)
        memset(c, 128, cr * CVPixelBufferGetHeightOfPlane(p, 1))
        let low = held == .left || held == .down, right = held == .right || held == .down, line = step * 23 % h
        for j in 0..<h {
            memset(y + j * yr, Int32(abs(j - line) < 12 ? 150 : 40 + j * 40 / h), w)
            if low ? j >= h - 300 : j < 300 { memset(y + j * yr + (right ? w - 300 : 0), 235, 300) }
        }
        CVPixelBufferUnlockBaseAddress(p, [])
        var f: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: p, formatDescriptionOut: &f)
        var t = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid), s: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: p, formatDescription: f!, sampleTiming: &t, sampleBufferOut: &s)
        return s!
    }

    /// 1024 samples of a tone at 44.1 kHz, the high byte first.
    private func sound(_ n: Int) -> CMSampleBuffer {
        var a = AudioStreamBasicDescription(mSampleRate: 44100, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsBigEndian | kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var d = [UInt8]()
        for i in 0..<1024 {
            let v = UInt16(bitPattern: Int16(8000 * sin(Double(n * 1024 + i) * 2 * .pi * 441 / 44100))) // (100 samples a wave)
            d += [UInt8(v >> 8), UInt8(v & 255), UInt8(v >> 8), UInt8(v & 255)]
        }
        var block: CMBlockBuffer?, f: CMAudioFormatDescription?, s: CMSampleBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: d.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: d.count, flags: 0, blockBufferOut: &block)
        CMBlockBufferReplaceDataBytes(with: d, blockBuffer: block!, offsetIntoDestination: 0, dataLength: d.count)
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &a, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &f)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: f!, sampleCount: 1024, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), packetDescriptions: nil, sampleBufferOut: &s)
        return s!
    }

    /// What's told at the end.
    private final class End: @unchecked Sendable {
        private let lock = NSLock()
        private var was: ShowSender.End?
        private(set) var times = 0

        func say(_ e: ShowSender.End) {
            lock.withLock {
                was = e
                times += 1
            }
        }

        func wait(_ seconds: Double = 8) async throws -> ShowSender.End? {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if let e = lock.withLock({ was }) { return e }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            return nil
        }
    }

    // MARK: - On the TV

    func testScreenOnATv() async throws {
        _ = try await TalkTests.control("/do?what=old&on=0")
        let (tv, me) = try await paired()
        for round in 0..<2 {
            _ = try await TalkTests.control("/do?what=hevc&on=\(1 - round)")
            let seen = expectation(description: "on the TV"), over = End()
            let s = ShowSender(tv, as: me, seen: { seen.fulfill() }, over: { over.say($0) })
            s.begin()
            try await wait("the TV was asked") { $0["kind"] as? String == "iphone" }
            try await Task.sleep(nanoseconds: 400_000_000)
            var n = 0, sounds = 0
            let began = Date()
            // Held upright, turned to one side, the other, and over; a second and a half each.
            for held in [CGImagePropertyOrientation.up, .left, .right, .down] {
                for _ in 0..<36 {
                    autoreleasepool { s.screen(picture(held, n), held: held) }
                    n += 1
                    while Double(sounds) * 1024 / 44100 < Date().timeIntervalSince(began) {
                        s.sound(sound(sounds))
                        sounds += 1
                    }
                    try await Task.sleep(nanoseconds: 24_000_000)
                }
            }
            await fulfillment(of: [seen], timeout: 5)
            let took = try await screen(), sizes = took["sizes"] as? String ?? ""
            print("show: \(took)")
            XCTAssertTrue(sizes.hasPrefix("886x1918") && sizes.contains("1918x886"), sizes)
            XCTAssertEqual(took["sound"] as? String, "1 44100 480")
            XCTAssertGreaterThan(took["pictures"] as? Int ?? 0, 110)
            XCTAssertGreaterThan(took["packets"] as? Int ?? 0, 300)
            XCTAssertGreaterThanOrEqual(took["wholes"] as? Int ?? 0, 3) // one for each size (and the one the TV asks for, when it isn't the same one)
            var said = [String]() // its numbers, once, for the TV's notes
            for _ in 0..<50 where said.count <= round {
                said = (try await state()["log"] as? [String] ?? []).filter { $0.contains("says: screen: 8") || $0.contains("says: screen: 1") }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            XCTAssertEqual(said.count, round + 1, "\(said)")
            print("show: \(said.last ?? "")")
            // A screen that doesn't move: it says it's there.
            s.rests(true)
            try await wait("dark") { $0["rests"] as? Int == 1 && $0["here"] as? Int ?? 0 > 1 }
            if round == 0 {
                s.stop()
                try await wait("its goodbye") { $0["end"] as? String == "bye" }
                let e = try await over.wait()
                XCTAssertEqual(e, ShowSender.End.here)
            } else {
                _ = try await TalkTests.control("/do?what=close")
                let e = try await over.wait()
                XCTAssertEqual(e, ShowSender.End.onTv)
            }
            try await Task.sleep(nanoseconds: 300_000_000)
            XCTAssertEqual(over.times, 1)
        }
    }

    /// A TV that takes no more than 1080 lines gets it that small, whole.
    func testSmallerTv() async throws {
        _ = try await TalkTests.control("/do?what=old&on=0")
        _ = try await TalkTests.control("/do?what=hevc&on=1")
        _ = try await TalkTests.control("/do?what=most&w=1920&h=1080")
        let (tv, me) = try await paired(), over = End(), s = ShowSender(tv, as: me, seen: {}, over: { over.say($0) })
        s.begin()
        try await wait("the TV was asked") { $0["kind"] as? String == "iphone" }
        try await Task.sleep(nanoseconds: 400_000_000)
        for n in 0..<50 {
            let held = n < 25 ? CGImagePropertyOrientation.up : .left
            autoreleasepool { s.screen(picture(held, n), held: held) }
            try await Task.sleep(nanoseconds: 28_000_000)
        }
        try await wait("both ways") { ($0["sizes"] as? String ?? "").hasPrefix("498x1080") && ($0["sizes"] as? String ?? "").contains("1918x886") && $0["pictures"] as? Int ?? 0 > 35 }
        s.stop()
        let e = try await over.wait()
        XCTAssertEqual(e, ShowSender.End.here)
        _ = try await TalkTests.control("/do?what=most&w=3840&h=2160")
    }

    /// TVs that can't.
    func testNot() async throws {
        _ = try await TalkTests.control("/do?what=old&on=0")
        let (tv, me) = try await paired()
        func why(_ t: Tv, _ who: TvCall.Signer) async throws -> ShowSender.End? {
            let over = End(), s = ShowSender(t, as: who, seen: {}, over: { over.say($0) })
            s.begin()
            return try await over.wait(20)
        }
        let stranger = try await why(tv, .init(phone: Wire.newId(), key: me.key))
        XCTAssertEqual(stranger, ShowSender.End.cant("Living Room doesn’t know this iPhone anymore. Pair it again."))
        let away = Tv(id: Wire.newId(), name: tv.name, address: Address(host: TestNet.host, port: 18_790), key: me.key, used: Date())
        let nobody = try await why(away, me)
        XCTAssertEqual(nobody, ShowSender.End.cant("Couldn’t reach Living Room. Is it on, and is this iPhone on the same Wi-Fi?"))
        _ = try await TalkTests.control("/do?what=old&on=1")
        let old = try await why(tv, me)
        XCTAssertEqual(old, ShowSender.End.cant("Tele on Living Room is too old for this. It updates by itself within a day."))
        _ = try await TalkTests.control("/do?what=old&on=0")
    }
}
#endif
