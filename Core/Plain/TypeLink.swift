import Foundation

/// What's in Tele's own text box on the TV, for an iPhone that types (its app from 4.73 on). `at`, `to`: its cursor, in UTF-16 letters as
/// Android counts them. `n` goes up with every change.
struct TvField: Equatable, Sendable {
    var n = 0
    var open = false
    var id = 0
    var text = ""
    var at = 0, to = 0
    var hint = ""

    init() {}

    init(_ r: [String: Any]) {
        n = r["n"] as? Int ?? 0
        open = r["open"] as? Bool ?? false
        id = r["id"] as? Int ?? 0
        text = r["text"] as? String ?? ""
        let most = text.utf16.count
        at = min(max(r["at"] as? Int ?? most, 0), most)
        to = min(max(r["to"] as? Int ?? at, at), most)
        hint = r["hint"] as? String ?? ""
    }
}

/// The typing box here and Tele's own text box on the TV, kept the same while this one's open, whichever of the two he types on. What's in the
/// TV's is asked for first, so it's there to edit at once; then every change goes as the whole text, one after the other (never what changed:
/// that piled up whenever the two weren't the same to begin with), and what's typed on the TV comes back the same way. Both at the same
/// moment: this one's stands. The same as the Android remote's TypeLink.
@MainActor
final class TypeLink {
    /// The two calls (`TvCall.field`, `TvCall.type`).
    struct Line: Sendable {
        let look: @Sendable (_ after: Int, _ wait: Int) async throws -> TvField
        let put: @Sendable (_ box: Int, _ text: String, _ at: Int, _ to: Int, _ go: Bool) async throws -> TvField
    }

    private static let wait = 12

    private let line: Line
    /// The text there now, and what the box is for.
    private let show: (String, String) -> Void
    /// Whether what's typed goes to Tele's own box. False: the TV has none with the focus (an app's, maybe), or a Tele from before this.
    private let tells: (Bool) -> Void
    private var closed = false, own = false, once = false, said = false, dirty = false, sending = false, running = false, going = false, elsewhere = false
    private var n = 0, id = 0
    /// What this box had as this began, and has now.
    private let first: String
    private var text: String
    private var at = 0
    /// Typed on the TV while a change of this one's was on its way: shown once that's answered, if nothing newer goes.
    private var later: TvField?
    private var looking: Task<Void, Never>?

    /// `shown`: what this box has already ("" if nothing's known yet).
    init(_ line: Line, shown: String, show: @escaping (String, String) -> Void, own: @escaping (Bool) -> Void) {
        self.line = line
        self.show = show
        tells = own
        first = shown
        text = shown
        at = shown.utf16.count
    }

    func start() {
        looking = Task { [weak self] in
            var after = 0, wait = 0, wrong = 0
            while let line = self?.line, self?.closed == false {
                do {
                    let f = try await line.look(after, wait)
                    wrong = 0
                    after = f.n
                    wait = Self.wait
                    self?.heard(f, mine: false)
                } catch LinkError.refused { // a Tele from before this, or an iPhone it doesn't know
                    self?.none()
                    return
                } catch {
                    if Task.isCancelled { return }
                    wrong += 1
                    if wrong >= 3 { self?.none() }
                    wait = 0
                    after = 0
                    self?.n = 0 // (Tele started again counts from the start)
                    try? await Task.sleep(nanoseconds: UInt64(min(4000, 400 * wrong)) * 1_000_000)
                }
            }
        }
    }

    /// This box changed: all of it.
    func typed(_ new: String) {
        at = Self.cursor(from: text, to: new)
        text = new
        if own {
            dirty = true
            send()
        }
    }

    /// What he typed has gone another way meanwhile (the TV's remote service): once Tele's box answers, what it has stands.
    func wentElsewhere() { elsewhere = true }

    /// Enter here: as the Search key on the TV's own keyboard. False: not Tele's box.
    func go() -> Bool {
        guard own else { return false }
        going = true
        dirty = true
        send()
        return true
    }

    /// What's typed is still on its way to the TV.
    var busy: Bool { dirty || sending }

    /// What was typed last still goes.
    func close() {
        closed = true
        looking?.cancel()
    }

    /// Where the cursor is after one text became the other: behind what came in (in UTF-16 letters).
    static func cursor(from had: String, to want: String) -> Int {
        let a = Array(had.utf16), b = Array(want.utf16)
        var x = a.count, y = b.count, same = 0
        while same < min(x, y), a[same] == b[same] { same += 1 }
        while x > same, y > same, a[x - 1] == b[y - 1] {
            x -= 1
            y -= 1
        }
        if y < b.count, UTF16.isTrailSurrogate(b[y]) { y += 1 } // never in the middle of an emoji
        return y
    }

    /// No box of Tele's to type in, as far as can be told.
    private func none() {
        if closed || said && !own { return }
        said = true
        own = false
        tells(false)
    }

    /// The TV's box as it says it is.
    private func heard(_ now: TvField, mine: Bool) {
        var f = now
        if mine { // (with its answer, at once: an older one that comes between the two would count as typed on the TV)
            sending = false
            if let l = later, !dirty, l.n > f.n { f = l }
            later = nil
        }
        if closed || f.n < n { return } // (older than what's known)
        n = f.n
        var new: String?
        if f.open {
            if !own {
                if once || elsewhere || text == first {
                    new = f.text
                    dirty = false
                } else { // he typed before the TV answered: his letters go in where its cursor is, or (this box had its words already) his text stands
                    if first.isEmpty {
                        let u = Array(f.text.utf16), his = text
                        new = String(decoding: u[..<f.at], as: UTF16.self) + his + String(decoding: u[f.to...], as: UTF16.self)
                        f.at += his.utf16.count
                    }
                    dirty = true
                }
                elsewhere = false
            } else if f.id != id { // another box on the TV
                new = f.text
                dirty = false
            } else if f.text != text { // typed on the TV
                if dirty || sending { later = f } else { new = f.text }
            }
            id = f.id
            once = true
        }
        if let new {
            text = new
            at = f.at
        }
        let tell = !said || own != f.open
        said = true
        own = f.open
        if let new { show(new, f.hint) }
        if tell { tells(own) }
        if own, dirty, !mine { send() }
    }

    /// One change after the other, always the latest.
    private func send() {
        guard !running else { return }
        running = true
        Task {
            var wrong = 0
            while own, dirty {
                let t = text, a = at, g = going
                dirty = false
                going = false
                sending = true
                do {
                    let f = try await line.put(id, t, a, a, g)
                    wrong = 0
                    heard(f, mine: true)
                } catch { // it didn't get there: once more, a few times
                    sending = false
                    wrong += 1
                    if wrong > 3 { continue }
                    dirty = true
                    going = going || g
                    try? await Task.sleep(nanoseconds: UInt64(250 * wrong) * 1_000_000)
                }
            }
            running = false
        }
    }
}
