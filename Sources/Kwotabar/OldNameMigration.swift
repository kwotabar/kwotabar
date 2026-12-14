import Foundation

/// The app was called "AI Usage Bar" until December 2026. On the first launch under the new name this
/// carries over the settings and the numbers-only history, once. Sign-in data is never copied:
/// the user signs in to Claude again on Claude's own page.
@MainActor
enum OldNameMigration {
    static let oldBundleID = "com.michaelfilson.AIUsageBar"
    private static let oldFolderName = "AIUsageBar"
    private static let doneKey = "migratedFromAIUsageBar"

    static func runIfNeeded(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: doneKey) else { return }
        defaults.set(true, forKey: doneKey)

        if let old = UserDefaults.standard.persistentDomain(forName: oldBundleID) {
            var copied = 0
            for (key, value) in old where !key.hasPrefix("NS") && defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
                copied += 1
            }
            log.notice("carried over \(copied, privacy: .public) settings from AI Usage Bar")
        }

        let fm = FileManager.default
        let oldDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(oldFolderName, isDirectory: true)
        let newDir = UsageController.supportDirectory
        guard fm.fileExists(atPath: oldDir.appendingPathComponent("history.sqlite").path),
              !fm.fileExists(atPath: newDir.appendingPathComponent("history.sqlite").path) else { return }
        try? fm.createDirectory(at: newDir, withIntermediateDirectories: true)
        for name in ["history.sqlite", "history.sqlite-wal", "history.sqlite-shm"] {
            let from = oldDir.appendingPathComponent(name)
            if fm.fileExists(atPath: from.path) { try? fm.copyItem(at: from, to: newDir.appendingPathComponent(name)) }
        }
        log.notice("carried over history from AI Usage Bar")
    }
}
