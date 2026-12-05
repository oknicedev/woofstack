import Foundation

/// The app used to be called SnapHound. On the first WoofStack launch, bring along
/// its settings, library database and thumbnail cache so nothing has to be redone.
enum Migration {
    static let oldBundleID = "dev.oknice.snaphound"

    static func fromSnapHound() {
        let defaults = UserDefaults.standard
        let fm = FileManager.default
        let marker = "migratedFromSnapHound"
        guard !defaults.bool(forKey: marker) else { return }
        defer { defaults.set(true, forKey: marker) }

        // Settings: copy the old domain's values the new one doesn't have yet.
        if let old = defaults.persistentDomain(forName: oldBundleID), !old.isEmpty {
            let bundleID = Bundle.main.bundleIdentifier ?? "dev.oknice.woofstack"
            var current = defaults.persistentDomain(forName: bundleID) ?? [:]
            for (k, v) in old where current[k] == nil { current[k] = v }
            defaults.setPersistentDomain(current, forName: bundleID)
        }

        // Library (database, learned-tag rejections): move the folder if there's no new one.
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        move(support.appendingPathComponent("SnapHound"), to: support.appendingPathComponent("WoofStack"))

        // Thumbnails are a cache; moving them just saves re-rendering.
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        move(caches.appendingPathComponent(oldBundleID), to: caches.appendingPathComponent("dev.oknice.woofstack"))
    }

    private static func move(_ from: URL, to: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) else { return }
        do { try fm.moveItem(at: from, to: to) } catch { NSLog("WoofStack: couldn't move \(from.path) → \(to.path): \(error)") }
    }
}
