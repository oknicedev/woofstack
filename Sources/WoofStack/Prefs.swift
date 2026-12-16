import Foundation

enum Placement: String, CaseIterable, Identifiable {
    case library, inPlace
    var id: String { rawValue }
    var title: String { self == .library ? "Fetch into my Screenshots library" : "Leave them where they are" }
    var blurb: String {
        self == .library
            ? "New screenshots slide off your Desktop into a tidy folder. Your Desktop stays clean."
            : "Files stay put. WoofStack still names, tags and indexes them."
    }
}

enum FolderStructure: String, CaseIterable, Identifiable {
    case month, kind, app, kindMonth, flat
    var id: String { rawValue }
    var title: String {
        switch self {
        case .month: return "By month · 2026/12 December"
        case .kind: return "By kind · Code, Receipts, Chats…"
        case .app: return "By app · Xcode, Safari, Slack…"
        case .kindMonth: return "By kind, then month"
        case .flat: return "One folder"
        }
    }
}

enum HotkeyChoice: String, CaseIterable, Identifiable {
    case shiftCmd2, ctrlOptS, optCmdS, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .shiftCmd2: return "⇧⌘2 (next to the screenshot keys)"
        case .ctrlOptS: return "⌃⌥S"
        case .optCmdS: return "⌥⌘S"
        case .off: return "Off"
        }
    }
}

/// All settings. Simple ones up front, the rest under Advanced.
enum Prefs {
    static let defaults = UserDefaults.standard

    enum Key {
        static let onboarded = "onboarded"
        static let placement = "placement"
        static let autoRename = "autoRename"
        static let renameExisting = "renameExisting"
        /// Set only when the user turns renameExisting on in Settings: it's opt-in.
        static let renameExistingOptIn = "renameExistingOptIn"
        static let template = "nameTemplate"
        static let structure = "folderStructure"
        static let libraryPath = "libraryPath"
        static let finderTags = "finderTags"
        static let watched = "watchedFolders"
        static let strictness = "strictness"
        static let accuracy = "ocrAccuracy"
        static let toast = "showFetchToast"
        static let menuBar = "showMenuBarIcon"
        static let hotkey = "hotkey"
        static let sensitive = "detectSensitive"
        static let autoTrashDays = "autoTrashDays"
        static let spotlightDiscovery = "spotlightDiscovery"
        static let sound = "fetchSound"
        static let gridSize = "gridSize"
        static let learnTags = "learnTags"
    }

    static let defaultTemplate = "{date} {app} – {title}"

    static func register() {
        // Renaming files you already had is strictly opt-in. Earlier builds could switch
        // it on from onboarding's one-time checkbox; only a choice made in Settings counts.
        if !defaults.bool(forKey: Key.renameExistingOptIn) { defaults.removeObject(forKey: Key.renameExisting) }
        defaults.register(defaults: [
            Key.placement: Placement.library.rawValue,
            Key.autoRename: true,
            Key.renameExisting: false,
            Key.template: defaultTemplate,
            Key.structure: FolderStructure.month.rawValue,
            Key.libraryPath: defaultLibrary.path,
            Key.finderTags: true,
            Key.strictness: Detector.Strictness.smart.rawValue,
            Key.accuracy: Analyzer.Accuracy.accurate.rawValue,
            Key.toast: true,
            Key.menuBar: true,
            Key.hotkey: HotkeyChoice.shiftCmd2.rawValue,
            Key.sensitive: true,
            Key.autoTrashDays: 0,
            Key.spotlightDiscovery: false,     // searches all of ~, so strictly opt-in
            Key.sound: true,
            Key.gridSize: 210.0,
            Key.learnTags: true,
        ])
    }

    static var defaultLibrary: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Screenshots")
    }

    static var placement: Placement { Placement(rawValue: defaults.string(forKey: Key.placement) ?? "") ?? .library }
    static var autoRename: Bool { defaults.bool(forKey: Key.autoRename) }
    static var template: String {
        let t = defaults.string(forKey: Key.template) ?? ""
        return t.trimmingCharacters(in: .whitespaces).isEmpty ? defaultTemplate : t
    }
    static var structure: FolderStructure { FolderStructure(rawValue: defaults.string(forKey: Key.structure) ?? "") ?? .month }
    static var library: URL {
        let p = defaults.string(forKey: Key.libraryPath) ?? ""
        return p.isEmpty ? defaultLibrary : URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
    }
    static var finderTags: Bool { defaults.bool(forKey: Key.finderTags) }
    static var strictness: Detector.Strictness { Detector.Strictness(rawValue: defaults.string(forKey: Key.strictness) ?? "") ?? .smart }
    static var accuracy: Analyzer.Accuracy { Analyzer.Accuracy(rawValue: defaults.string(forKey: Key.accuracy) ?? "") ?? .accurate }
    static var hotkey: HotkeyChoice { HotkeyChoice(rawValue: defaults.string(forKey: Key.hotkey) ?? "") ?? .shiftCmd2 }
    static var detectSensitive: Bool { defaults.bool(forKey: Key.sensitive) }
    static var autoTrashDays: Int { defaults.integer(forKey: Key.autoTrashDays) }

    /// Folders the hound keeps an eye on. Always includes the system screenshot folder
    /// and the library.
    static var watchedFolders: [URL] {
        get {
            if let saved = defaults.array(forKey: Key.watched) as? [String] {
                return saved.map { URL(fileURLWithPath: $0) }
            }
            let home = FileManager.default.homeDirectoryForCurrentUser
            var list = [Detector.systemScreenshotFolder, home.appendingPathComponent("Desktop"), home.appendingPathComponent("Downloads")]
            list = list.reduce(into: []) { acc, u in if !acc.contains(where: { $0.standardizedFileURL == u.standardizedFileURL }) { acc.append(u) } }
            return list
        }
        set { defaults.set(newValue.map(\.path), forKey: Key.watched) }
    }

    /// Everything we watch, including the library (recursively indexed).
    static var allWatchRoots: [URL] {
        var roots = watchedFolders
        if !roots.contains(where: { $0.standardizedFileURL == library.standardizedFileURL }) { roots.append(library) }
        return roots
    }
}
