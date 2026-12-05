import AppKit
import Combine
import SwiftUI

enum SidebarItem: Hashable {
    case all, recent, favorites, untidy, duplicates, sensitive
    case kind(ShotCategory)
    case app(String)
    case tag(String)
    case lookalikes(String, [Int64])
    /// A pinned search: the grid shows what the query finds.
    case saved(String)

    var title: String {
        switch self {
        case .all: return "All Screenshots"
        case .recent: return "Last 7 Days"
        case .favorites: return "Favorites"
        case .untidy: return "Needs Tidying"
        case .duplicates: return "Duplicates"
        case .sensitive: return "Sensitive"
        case .kind(let k): return k.title
        case .app(let a): return a
        case .tag(let t): return "#\(t)"
        case .lookalikes(let t, _): return "Looks like #\(t)"
        case .saved(let q): return q
        }
    }

    /// Stable key for storing pins (look-alike lists are temporary, so they have none).
    var pinKey: String? {
        switch self {
        case .all: return "all"
        case .recent: return "recent"
        case .favorites: return "favorites"
        case .untidy: return "untidy"
        case .duplicates: return "duplicates"
        case .sensitive: return "sensitive"
        case .kind(let k): return "kind:" + k.rawValue
        case .app(let a): return "app:" + a
        case .tag(let t): return "tag:" + t
        case .saved(let q): return "search:" + q
        case .lookalikes: return nil
        }
    }

    init?(pinKey k: String) {
        func rest(_ p: String) -> String? { k.hasPrefix(p) ? String(k.dropFirst(p.count)) : nil }
        switch k {
        case "all": self = .all
        case "recent": self = .recent
        case "favorites": self = .favorites
        case "untidy": self = .untidy
        case "duplicates": self = .duplicates
        case "sensitive": self = .sensitive
        default:
            if let r = rest("kind:"), let c = ShotCategory(rawValue: r) { self = .kind(c) }
            else if let r = rest("app:") { self = .app(r) }
            else if let r = rest("tag:") { self = .tag(r) }
            else if let r = rest("search:") { self = .saved(r) }
            else { return nil }
        }
    }
}

/// The sidebar's Pinned section: any place you go often, in your order.
@MainActor
final class Pins: ObservableObject {
    static let shared = Pins()
    private static let key = "pinnedItems"
    @Published private(set) var items: [SidebarItem] = []

    private init() {
        items = (Prefs.defaults.stringArray(forKey: Self.key) ?? []).compactMap(SidebarItem.init(pinKey:))
    }

    func isPinned(_ i: SidebarItem) -> Bool { items.contains(i) }

    func toggle(_ i: SidebarItem) {
        guard i.pinKey != nil else { return }
        if let idx = items.firstIndex(of: i) { items.remove(at: idx) } else { items.append(i) }
        save()
    }

    func move(from: IndexSet, to: Int) { items.move(fromOffsets: from, toOffset: to); save() }

    /// Keeps pins pointing at a renamed tag.
    func rename(_ old: SidebarItem, to new: SidebarItem) {
        guard let i = items.firstIndex(of: old) else { return }
        if items.contains(new) { items.remove(at: i) } else { items[i] = new }
        save()
    }

    func remove(_ i: SidebarItem) { items.removeAll { $0 == i }; save() }

    private func save() { Prefs.defaults.set(items.compactMap(\.pinKey), forKey: Self.key) }
}

struct DaySection: Identifiable {
    let id: Date
    let title: String
    let shots: [Shot]
}

/// Window state: what's selected, what's searched, what's shown.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var sidebar: SidebarItem? = .all
    /// A new search (the field going from empty to typed) looks through everything, not
    /// just the folder, kind or tag picked before. Picking one while searching still narrows it.
    @Published var search = "" {
        didSet { if oldValue.isEmpty && !search.isEmpty && sidebar != .all { sidebar = .all } }
    }
    @Published var selection: Set<Int64> = []
    @Published var anchor: Int64?                // last clicked, for shift-click and arrows
    @Published var previewID: Int64?
    @Published var showInspector = true
    @Published private(set) var results: [Shot] = []
    /// Bumped whenever results are recomputed; the grid applies a new snapshot only then.
    private(set) var resultsVersion = 0
    @Published private(set) var sections: [DaySection] = []
    @Published private(set) var query = Query()
    @Published var gridSize: Double = Prefs.defaults.double(forKey: Prefs.Key.gridSize) {
        didSet { Prefs.defaults.set(gridSize, forKey: Prefs.Key.gridSize) }
    }

    private var bag: Set<AnyCancellable> = []
    private let library = Library.shared

    private init() {
        Publishers.CombineLatest3(library.$shots, $sidebar, $search.debounce(for: .milliseconds(90), scheduler: RunLoop.main))
            .receive(on: RunLoop.main)
            .sink { [weak self] shots, item, text in self?.recompute(shots, item, text) }
            .store(in: &bag)
    }

    var focused: Shot? {
        if let a = anchor, selection.contains(a), let s = library.shot(a) { return s }
        return selection.first.flatMap { library.shot($0) }
    }

    var selectedShots: [Shot] { results.filter { selection.contains($0.id) } }

    private func recompute(_ shots: [Shot], _ item: SidebarItem?, _ text: String) {
        Perf.measure("AppModel.recompute") { recomputeBody(shots, item, text) }
    }

    private func recomputeBody(_ shots: [Shot], _ item: SidebarItem?, _ text: String) {
        var text = text
        if case .saved(let saved) = item { text = saved + " " + text }
        let q = Query.parse(text)
        query = q
        var base: [Shot]
        let stats = library.stats
        switch item ?? .all {
        case .all: base = shots
        case .recent:
            let cut = Date().addingTimeInterval(-7 * 86400)
            base = shots.filter { $0.created > cut }
        case .favorites: base = shots.filter(\.favorite)
        case .untidy: base = shots.filter { !library.isTidy($0) }
        case .sensitive: base = shots.filter(\.sensitive)
        case .duplicates:
            let ids = Set(stats.duplicateGroups.flatMap { $0 })
            base = shots.filter { ids.contains($0.id) }
        case .kind(let k): base = shots.filter { $0.category == k && $0.status == .analyzed }
        case .app(let a): base = shots.filter { $0.app == a }
        case .tag(let t): base = shots.filter { $0.tags.contains(t) || $0.learned.contains(t) }
        case .saved: base = shots
        case .lookalikes(let t, let ids):
            let set = Set(ids)
            base = shots.filter { set.contains($0.id) }
        }
        if !q.isEmpty {
            let scored = base.compactMap { s in q.score(s).map { (s, $0) } }
            // Text search: best matches first. Filters only: keep time order.
            base = q.words.isEmpty && q.phrases.isEmpty ? scored.map(\.0)
                : scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.created > $1.0.created }.map(\.0)
        }
        resultsVersion += 1
        results = base
        sections = (q.words.isEmpty && q.phrases.isEmpty) ? Self.group(base) : [DaySection(id: .distantFuture, title: "\(base.count) match\(base.count == 1 ? "" : "es")", shots: base)]
        let visible = Set(base.map(\.id))
        if !selection.isSubset(of: visible) { selection = selection.intersection(visible) }
    }

    private static let weekday: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEEE"; return f }()
    private static let thisYear: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d"; return f }()
    private static let otherYear: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MMMM d, yyyy"; return f }()

    /// Shots arrive newest first, so a day boundary is only computed when we cross one
    /// (a handful of Calendar calls instead of one per shot).
    static func group(_ shots: [Shot]) -> [DaySection] {
        let cal = Calendar.current
        let now = Date()
        var out: [DaySection] = []
        var current: [Shot] = []
        var dayStart = Date.distantFuture, dayEnd = Date.distantFuture
        func close() {
            guard !current.isEmpty else { return }
            out.append(DaySection(id: dayStart, title: title(dayStart, cal, now), shots: current))
            current = []
        }
        let sorted = shots.isSorted ? shots : shots.sorted { $0.created > $1.created }
        for s in sorted {
            if s.created < dayStart || s.created >= dayEnd {
                close()
                dayStart = cal.startOfDay(for: s.created)
                dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86400)
            }
            current.append(s)
        }
        close()
        return out
    }

    private static var titleCache: [Date: String] = [:]
    private static var titleCacheDay = Date.distantPast

    /// Section titles are cached per day (formatting ~1,500 day headers took ~30 ms).
    private static func title(_ day: Date, _ cal: Calendar, _ now: Date) -> String {
        let today = cal.startOfDay(for: now)
        if today != titleCacheDay { titleCache = [:]; titleCacheDay = today }
        if let t = titleCache[day] { return t }
        let t = makeTitle(day, cal, now)
        titleCache[day] = t
        return t
    }

    private static func makeTitle(_ day: Date, _ cal: Calendar, _ now: Date) -> String {
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        if let d = cal.dateComponents([.day], from: day, to: now).day, d < 7 { return weekday.string(from: day) }
        if cal.component(.year, from: day) == cal.component(.year, from: now) { return thisYear.string(from: day) }
        return otherYear.string(from: day)
    }

    // MARK: Selection

    func click(_ id: Int64) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            anchor = id
        } else if mods.contains(.shift), let a = anchor,
                  let i = results.firstIndex(where: { $0.id == a }), let j = results.firstIndex(where: { $0.id == id }) {
            selection.formUnion(results[min(i, j)...max(i, j)].map(\.id))
        } else {
            selection = [id]; anchor = id
        }
    }

    func move(_ delta: Int, columns: Int) {
        guard !results.isEmpty else { return }
        let current = anchor.flatMap { a in results.firstIndex { $0.id == a } } ?? -1
        let step = abs(delta) == 1 ? delta : delta.signum() * max(1, columns)
        let next = max(0, min(results.count - 1, current + step))
        let id = results[next].id
        if NSEvent.modifierFlags.contains(.shift) { selection.insert(id) } else { selection = [id] }
        anchor = id
        if previewID != nil { previewID = id }
    }

    func selectAll() { selection = Set(results.map(\.id)) }

    // MARK: Actions

    func copyImages(_ shots: [Shot]) {
        guard !shots.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        var objects: [NSPasteboardWriting] = shots.map { $0.url as NSURL }
        if shots.count == 1, let img = NSImage(contentsOf: shots[0].url) { objects.insert(img, at: 0) }
        pb.writeObjects(objects)
    }

    func copyText(_ shots: [Shot]) {
        let text = shots.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func reveal(_ shots: [Shot]) { NSWorkspace.shared.activateFileViewerSelecting(shots.map(\.url)) }

    func open(_ shots: [Shot]) { for s in shots { NSWorkspace.shared.open(s.url) } }

    static let previewApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview")

    /// Opens in Preview (all at once, so they share one window), for markup and cropping.
    func openInPreview(_ shots: [Shot]) {
        guard !shots.isEmpty else { return }
        guard let app = Self.previewApp else { open(shots); return }
        NSWorkspace.shared.open(shots.map(\.url), withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func open(_ shots: [Shot], with app: URL) {
        NSWorkspace.shared.open(shots.map(\.url), withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func trashSelection() {
        let ids = Array(selection)
        guard !ids.isEmpty else { return }
        // Keep the user's place: select the neighbour.
        if let i = results.firstIndex(where: { selection.contains($0.id) }) {
            let rest = results.filter { !selection.contains($0.id) }
            let next = rest.isEmpty ? nil : rest[min(i, rest.count - 1)].id
            selection = next.map { [$0] } ?? []
            anchor = next
        }
        if previewID != nil { previewID = selection.first }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { library.trash(ids) }
    }
}

private extension Array where Element == Shot {
    var isSorted: Bool {
        guard count > 1 else { return true }
        for i in 1..<count where self[i].created > self[i - 1].created { return false }
        return true
    }
}
