import AppKit
import Foundation

/// Knows the apps on this Mac, and which one was in front at any moment, so a
/// screenshot can be traced back to where it was taken.
final class AppCatalog: @unchecked Sendable {
    static let shared = AppCatalog()

    struct App: Hashable { let name: String; let bundleID: String }

    private var byName: [String: App] = [:]    // folded display name → app
    private let lock = NSLock()
    private var loaded = false

    // Timeline of frontmost apps (most recent last).
    private var timeline: [(Date, App)] = []
    private var observer: Any?

    // Apps that come forward because of the capture itself, never what's being captured.
    // WoofStack isn't here: screenshots of WoofStack are screenshots of WoofStack.
    private static let ignored: Set<String> = ["com.apple.screencaptureui", "com.apple.Screenshot", "dev.oknice.snaphound",
                                               "com.apple.loginwindow", "com.apple.dock", "com.apple.notificationcenterui",
                                               "com.apple.controlcenter", "com.apple.Spotlight", "cc.ffitch.shottr",
                                               "pl.maketheweb.cleanshotx", "com.apple.WindowManager"]

    func load() {
        lock.lock(); defer { lock.unlock() }
        guard !loaded else { return }
        loaded = true
        let fm = FileManager.default
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                    "/System/Library/CoreServices", NSHomeDirectory() + "/Applications"]
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(item)
                guard let b = Bundle(url: url), let id = b.bundleIdentifier else { continue }
                let names = [b.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
                             b.object(forInfoDictionaryKey: "CFBundleName") as? String,
                             (item as NSString).deletingPathExtension].compactMap { $0 }
                let display = (item as NSString).deletingPathExtension
                for n in names where n.count >= 2 {
                    let key = n.folded
                    if byName[key] == nil { byName[key] = App(name: display, bundleID: id) }
                }
            }
        }
        // Menu bar names that differ from the bundle name.
        let aliases = ["code": "Visual Studio Code", "system settings": "System Settings", "chrome": "Google Chrome"]
        for (alias, target) in aliases { if let a = byName[target.folded] { byName[alias] = a } }
    }

    func app(named name: String) -> App? {
        load()
        lock.lock(); defer { lock.unlock() }
        return byName[name.folded]
    }

    /// Full-screen captures include the menu bar, whose first bold word is the app.
    func appFromMenuBar(_ a: Analysis) -> App? {
        guard Devices.isMacScreen(a.width, a.height) else { return nil }
        let strip = a.boxes.filter { $0.y + $0.h > 0.972 && $0.x < 0.5 }.sorted { $0.x < $1.x }
        for box in strip.prefix(2) {
            var words = box.text.split(separator: " ").map(String.init)
            if words.first == "" || words.first == "" { words.removeFirst() }
            // Try "Visual Studio Code", "Google Chrome", then single word.
            for n in stride(from: min(3, words.count), through: 1, by: -1) {
                let candidate = words.prefix(n).joined(separator: " ")
                if let app = app(named: candidate) { return app }
            }
        }
        return nil
    }

    /// Third-party tools sometimes put the app in the name: "CleanShot 2026-… Safari".
    func appFromFileName(_ name: String) -> App? { nil }

    // MARK: Frontmost timeline

    func startTracking() {
        record(NSWorkspace.shared.frontmostApplication)
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.record(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
    }

    private func record(_ running: NSRunningApplication?) {
        guard let r = running, let id = r.bundleIdentifier, !Self.ignored.contains(id) else { return }
        let app = App(name: r.localizedName ?? id, bundleID: id)
        lock.lock(); defer { lock.unlock() }
        timeline.append((Date(), app))
        if timeline.count > 400 { timeline.removeFirst(100) }
    }

    /// The app that was in front at `date`, if we were watching then.
    func frontmost(at date: Date) -> App? {
        lock.lock(); defer { lock.unlock() }
        guard let first = timeline.first, date >= first.0.addingTimeInterval(-2) else { return nil }
        return timeline.last(where: { $0.0 <= date.addingTimeInterval(0.5) })?.1 ?? first.1
    }

    private var icons: [String: NSImage] = [:]
    private var noIcon: Set<String> = []

    /// Cached: NSWorkspace lookups cost ~0.25 ms each, far too much per cell render.
    func icon(forBundle id: String) -> NSImage? {
        guard !id.isEmpty else { return nil }
        lock.lock()
        if let i = icons[id] { lock.unlock(); return i }
        if noIcon.contains(id) { lock.unlock(); return nil }
        lock.unlock()
        let img = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) }
        lock.lock(); if let img { icons[id] = img } else { noIcon.insert(id) }; lock.unlock()
        return img
    }
}
