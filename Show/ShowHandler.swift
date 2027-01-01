import CoreMedia
import Foundation
import ImageIO
import ReplayKit

/// The piece of Tele that iOS hands this iPhone's screen to, once he has started it ("Show my screen" in the app, or a long press on Screen
/// Recording in the Control Center, then Tele): to the TV in use (`ShowSender`), until he stops it here, in the app, on the iPhone's red clock, or
/// with Back on the TV.
@objc(ShowHandler)
final class ShowHandler: RPBroadcastSampleHandler {
    private var sender: ShowSender?
    private var state = ShowState()
    private var ear: ShowState.Ear?
    private var beat: DispatchSourceTimer?
    private let lock = NSLock()
    /// The app asked for the end of it.
    private var asked = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let kept = Store.shared.read()
        guard let tv = kept.screenTv else { return leave("Pair Tele with a TV first, then show your screen on it.") }
        change {
            $0.tv = tv.id
            $0.name = tv.name
        }
        let s = ShowSender(tv, as: .init(phone: kept.phone, key: tv.key), seen: { [weak self] in
            self?.change { $0.seen = true }
        }, over: { [weak self] why in
            switch why {
            case .here: if self?.asked == true { self?.leave(nil) } // (else iOS ended it, and knows)
            case .onTv: self?.leave(nil)
            case .line: self?.leave("The line to \(tv.name) broke.")
            case .cant(let words): self?.leave(words)
            }
        })
        sender = s
        ear = ShowState.Ear(stop: true) { [weak self] in
            self?.asked = true
            self?.sender?.stop() // (its goodbye to the TV first)
        }
        let t = DispatchSource.makeTimerSource(queue: .global())
        t.schedule(deadline: .now() + 3, repeating: 3)
        t.setEventHandler { [weak self] in self?.change(tell: false) { _ in } }
        t.resume()
        beat = t
        s.begin()
    }

    override func processSampleBuffer(_ b: CMSampleBuffer, with type: RPSampleBufferType) {
        guard CMSampleBufferDataIsReady(b), let sender else { return }
        switch type {
        case .video:
            let held = (CMGetAttachment(b, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber)?.uint32Value
            sender.screen(b, held: held.flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up)
        case .audioApp:
            sender.sound(b)
        default: break // the microphone: never asked for, never sent
        }
    }

    override func broadcastPaused() { sender?.rests(true) }

    override func broadcastResumed() { sender?.rests(false) }

    override func broadcastFinished() {
        sender?.stop()
        over()
        Thread.sleep(forTimeInterval: 0.3) // its goodbye to the TV, before iOS ends this piece
    }

    private func change(tell: Bool = true, _ how: (inout ShowState) -> Void) {
        lock.withLock {
            guard !done else { return }
            how(&state)
            state.write(tell: tell)
        }
    }

    private var done = false

    private func over() {
        lock.withLock {
            guard !done else { return }
            done = true
            ShowState().write()
        }
        beat?.cancel()
        ear = nil
    }

    /// Ends it: with words that iOS shows, or quietly.
    private func leave(_ words: String?) {
        over()
        if let words {
            finishBroadcastWithError(NSError(domain: "Tele", code: 1, userInfo: [NSLocalizedFailureReasonErrorKey: words, NSLocalizedDescriptionKey: words]))
        } else {
            // (No error, no alert: iOS ends it as if he had.)
            perform(#selector(RPBroadcastSampleHandler.finishBroadcastWithError(_:)), with: nil)
        }
    }
}
