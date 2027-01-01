import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// This iPhone's screen made into pictures for a TV by its own encoder, as they come: set upright, as big as iOS gives them and the TV takes
/// them. Whole pictures only at the start and when they're asked for (the line loses none). One queue at a time.
final class ShowEncoder {
    /// How a picture is set upright: iOS gives the screen as the iPhone is made, whichever way it's held.
    enum Turn { case none, clockwise, counter, over }

    /// What the next pictures' decoder starts from (its codec, their size, Annex B).
    var start: (UInt8, Int, Int, Data) -> Void = { _, _, _, _ in }
    /// One picture (Annex B), whether it's whole in itself, and its moment (microseconds).
    var picture: (Data, Bool, Int64) -> Void = { _, _, _ in }

    private let mostW, mostH, fps: Int
    private var hevc: Bool, bits: Int
    private var session: VTCompressionSession?
    private var w = 0, h = 0
    /// Goes up with each session: what an old one still says is left alone.
    private var turnOf = 0
    private var turner: VTPixelRotationSession?, pool: CVPixelBufferPool?
    private var poolW = 0, poolH = 0, poolKind: OSType = 0
    private var wantsWhole = true, said = false
    private let back: DispatchQueue
    private(set) var name = ""

    /// `mostW`, `mostH`: the most the TV takes, as it lies. What's made is told on `back`.
    init(mostW: Int, mostH: Int, fps: Int, hevc: Bool, bits: Int, back: DispatchQueue) {
        self.mostW = mostW
        self.mostH = mostH
        self.fps = fps
        self.hevc = hevc
        self.bits = bits
        self.back = back
    }

    deinit { close() }

    /// As many bits a second as the biggest picture is worth.
    static func most(hevc: Bool, _ w: Int, _ h: Int) -> Int {
        let px = Double(min(w * h, 2_600_000)) // (iOS gives no more than that)
        return Int(max(5_000_000, min(20_000_000, px * 60 * (hevc ? 0.085 : 0.125))))
    }

    /// One picture of the screen. False: no encoder takes it.
    func take(_ b: CVPixelBuffer, _ turn: Turn, at: CMTime) -> Bool {
        let side = turn == .clockwise || turn == .counter, bw = CVPixelBufferGetWidth(b), bh = CVPixelBufferGetHeight(b)
        let pw = side ? bh : bw, ph = side ? bw : bh
        let by = min(1, min(Double(mostW) / Double(pw), Double(mostH) / Double(ph)))
        let tw = max(2, Int(Double(pw) * by) / 2 * 2), th = max(2, Int(Double(ph) * by) / 2 * 2)
        if session == nil || tw != w || th != h, !make(tw, th) { return false }
        guard let s = session, let p = turn == .none ? b : set(b, turn, pw, ph) else { return true }
        let how = wantsWhole ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        wantsWhole = false
        let mine = turnOf, codec = hevc ? ScreenWire.hevc : ScreenWire.h264
        let e = VTCompressionSessionEncodeFrame(s, imageBuffer: p, presentationTimeStamp: at, duration: .invalid, frameProperties: how, infoFlagsOut: nil) { [weak self, back = self.back] status, _, sample in
            guard status == noErr, let sample, CMSampleBufferDataIsReady(sample) else { return }
            back.async { self?.made(sample, codec, mine) }
        }
        if e != noErr { // (iOS took the encoder away: the next picture makes a new one)
            close()
            wantsWhole = true
        }
        return true
    }

    /// The next picture whole in itself.
    func whole() { wantsWhole = true }

    func bits(_ perSecond: Int) {
        bits = perSecond
        if let session { rate(session) }
    }

    func close() {
        if let session { VTCompressionSessionInvalidate(session) }
        session = nil
        turnOf += 1
    }

    // MARK: - The encoder

    private func make(_ tw: Int, _ th: Int) -> Bool {
        close()
        let kinds: [(CMVideoCodecType, Bool)] = (hevc ? [(kCMVideoCodecType_HEVC, true), (kCMVideoCodecType_HEVC, false)] : []) + [(kCMVideoCodecType_H264, true), (kCMVideoCodecType_H264, false)]
        for (codec, quick) in kinds {
            var new: VTCompressionSession?
            let spec = quick ? [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary : nil
            guard VTCompressionSessionCreate(allocator: nil, width: Int32(tw), height: Int32(th), codecType: codec, encoderSpecification: spec, imageBufferAttributes: nil,
                                             compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &new) == noErr, let s = new else { continue }
            func set(_ k: CFString, _ v: CFTypeRef) { VTSessionSetProperty(s, key: k, value: v) }
            set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
            set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
            set(kVTCompressionPropertyKey_ProfileLevel, codec == kCMVideoCodecType_HEVC ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_High_AutoLevel)
            set(kVTCompressionPropertyKey_MaxKeyFrameInterval, 1_000_000 as CFNumber)
            set(kVTCompressionPropertyKey_ExpectedFrameRate, fps as CFNumber)
            set(kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2)
            set(kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2)
            set(kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
            rate(s)
            guard VTCompressionSessionPrepareToEncodeFrames(s) == noErr else {
                VTCompressionSessionInvalidate(s)
                continue
            }
            session = s
            w = tw
            h = th
            hevc = codec == kCMVideoCodecType_HEVC
            wantsWhole = true
            said = false
            name = "\(tw) x \(th), \(hevc ? "HEVC" : "H.264")\(quick ? ", quick" : "")"
            return true
        }
        return false
    }

    private func rate(_ s: VTCompressionSession) {
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: bits as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_DataRateLimits, value: [bits / 8 * 3 / 2, 1] as CFArray)
    }

    /// What the encoder made, on `back`.
    private func made(_ s: CMSampleBuffer, _ codec: UInt8, _ of: Int) {
        guard of == turnOf, let b = CMSampleBufferGetDataBuffer(s), let f = CMSampleBufferGetFormatDescription(s) else { return }
        let notes = (CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: false) as? [[CFString: Any]])?.first
        let whole = !(notes?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        if whole, !said {
            guard let sets = Self.sets(f, hevc: codec == ScreenWire.hevc) else { return }
            said = true
            start(codec, w, h, sets)
        }
        guard said else { return }
        let n = CMBlockBufferGetDataLength(b)
        var d = Data(count: n)
        let got = d.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: n, destination: $0.baseAddress!) }
        guard got == noErr, Self.startCodes(&d) else { return }
        picture(d, whole, Self.micros(CMSampleBufferGetPresentationTimeStamp(s)))
    }

    static func micros(_ t: CMTime) -> Int64 { Int64((CMTimeGetSeconds(t) * 1_000_000).rounded()) }

    /// Each piece's length in front of it becomes a start code. False: it isn't made of such pieces.
    static func startCodes(_ d: inout Data) -> Bool {
        d.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) -> Bool in
            var at = 0
            while at + 4 <= p.count {
                let n = Int(p[at]) << 24 | Int(p[at + 1]) << 16 | Int(p[at + 2]) << 8 | Int(p[at + 3])
                p[at] = 0
                p[at + 1] = 0
                p[at + 2] = 0
                p[at + 3] = 1
                at += 4 + n
            }
            return at == p.count
        }
    }

    /// The decoder's own pieces (VPS, SPS, PPS), each after a start code.
    private static func sets(_ f: CMFormatDescription, hevc: Bool) -> Data? {
        var out = Data(), count = 1, i = 0
        while i < count {
            var p: UnsafePointer<UInt8>?, n = 0, all = 0
            let e = hevc ? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(f, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &n, parameterSetCountOut: &all, nalUnitHeaderLengthOut: nil)
                : CMVideoFormatDescriptionGetH264ParameterSetAtIndex(f, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &n, parameterSetCountOut: &all, nalUnitHeaderLengthOut: nil)
            guard e == noErr, let p else { return nil }
            out.append(contentsOf: [0, 0, 0, 1])
            out.append(p, count: n)
            count = all
            i += 1
        }
        return out
    }

    // MARK: - Upright

    private func set(_ b: CVPixelBuffer, _ turn: Turn, _ pw: Int, _ ph: Int) -> CVPixelBuffer? {
        if turner == nil { VTPixelRotationSessionCreate(nil, &turner) }
        let kind = CVPixelBufferGetPixelFormatType(b)
        if pool == nil || poolW != pw || poolH != ph || poolKind != kind {
            pool = nil
            let like: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kind, kCVPixelBufferWidthKey: pw, kCVPixelBufferHeightKey: ph, kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()]
            CVPixelBufferPoolCreate(nil, nil, like as CFDictionary, &pool)
            poolW = pw
            poolH = ph
            poolKind = kind
        }
        var new: CVPixelBuffer?
        guard let turner, let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &new) == kCVReturnSuccess, let out = new else { return nil }
        VTSessionSetProperty(turner, key: kVTPixelRotationPropertyKey_Rotation, value: turn == .clockwise ? kVTRotation_CW90 : turn == .counter ? kVTRotation_CCW90 : kVTRotation_180)
        return VTPixelRotationSessionRotateImage(turner, b, out) == noErr ? out : nil
    }
}
