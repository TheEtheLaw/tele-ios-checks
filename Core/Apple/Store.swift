import Foundation

/// Where `Kept` is kept: one file in the folder that the app and its Share sheet have in common. Deleting the app deletes
/// it; it's left out of backups, so the TVs' keys stay on this iPhone.
final class Store: @unchecked Sendable {
    static let shared = Store()
    private static let group = "group.com.qwerno.homeremote"

    private let file: URL

    private init() {
        let f = FileManager.default
        let home = f.containerURL(forSecurityApplicationGroupIdentifier: Self.group)
            ?? f.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = home.appendingPathComponent("Kept", isDirectory: true)
        try? f.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        file = dir.appendingPathComponent("tvs.json")
    }

    /// What's kept. No waiting for the other one here: each change replaces the file whole, so there's always one to read.
    func read() -> Kept {
        // The first time (or unreadable): a new one is written, so this iPhone's id stays the same from now on.
        Self.load(file) ?? change { _ in }
    }

    /// Changes what's kept, with the app and the Share sheet waiting for each other; what's kept now.
    @discardableResult func change(_ how: (inout Kept) -> Void) -> Kept {
        var k = Kept()
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forMerging, error: nil) { at in
            if let old = Self.load(at) { k = old }
            how(&k)
            if let d = try? JSONEncoder().encode(k) { try? d.write(to: at, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        }
        return k
    }

    #if DEBUG
    func clear() { try? FileManager.default.removeItem(at: file) }
    #endif

    private static func load(_ at: URL) -> Kept? {
        guard let d = try? Data(contentsOf: at) else { return nil }
        var k = try? JSONDecoder().decode(Kept.self, from: d)
        k?.putRight()
        return k
    }
}
