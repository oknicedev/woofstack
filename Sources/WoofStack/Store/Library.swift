import AppKit
import Combine
import Foundation

struct FetchEvent: Identifiable, Equatable {
    let id = UUID()
    let shot: Shot
    let oldName: String
    let batch: String?
}

struct LibraryStats {
    var total = 0
    var recent = 0
    var favorites = 0
    var untidy = 0
    var sensitive = 0
    var byKind: [ShotCategory: Int] = [:]
    var byApp: [(String, String, Int)] = []      // name, bundleID, count
    var byTag: [(String, Int)] = []
    var duplicateGroups: [[Int64]] = []
    var duplicateCount: Int { duplicateGroups.reduce(0) { $0 + $1.count - 1 } }
}

/// The hound's memory and legs: owns the database, finds screenshots, sends them
/// through analysis, and moves files. Everything UI-facing is on the main actor.
@MainActor
final class Library: ObservableObject {
    static let shared = Library()

    @Published private(set) var shots: [Shot] = []           // visible, newest first
    @Published private(set) var stats = LibraryStats()
    // Progress lives in its own object: it ticks many times a second and only the
    // little status views should redraw for it, not the whole grid.
    let progress = LibraryProgress.shared
    private(set) var queued: Int { get { progress.queued } set { progress.queued = newValue } }
    private(set) var sessionTotal: Int { get { progress.sessionTotal } set { progress.sessionTotal = newValue } }
    private(set) var scanning: Bool { get { progress.scanning } set { progress.scanning = newValue } }
    @Published var lastFetch: FetchEvent?
    /// Onboarding's one-time "tidy what I already have": lasts until the first sniff ends.
    var tidyInitialScan = false
    @Published private(set) var canUndo = false

    let db: Database
    private var byID: [Int64: Shot] = [:]
    private var byPath: [String: Int64] = [:]
    private var inFlight: Set<Int64> = []
    private var liveIDs: Set<Int64> = []
    private var renameAfterReading: Set<Int64> = []   // names that carried a wrong app
    private var selfMoved: [String: Date] = [:]
    private var publishScheduled = false
    private var watcher: Watcher?
    private var spotlight: NSMetadataQuery?
    private var spotlightObserver: Any?
    private var defaultsObserver: Any?

    /// Settings `isTidy` needs, read once instead of per shot (UserDefaults + URL work
    /// for every one of thousands of shots was a third of each refresh).
    private struct TidyRule { var prefix: String; var autoRename: Bool; var inPlace: Bool }
    private var tidyRule = TidyRule(prefix: "", autoRename: true, inPlace: false)

    private let analysisQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "WoofStack analysis"
        q.maxConcurrentOperationCount = max(2, min(3, ProcessInfo.processInfo.activeProcessorCount / 3))
        q.qualityOfService = .utility
        return q
    }()
    private let ioQueue = DispatchQueue(label: "dev.oknice.woofstack.io", qos: .utility)

    static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WoofStack")
    }

    private init() {
        do { db = try Database(url: Self.supportDir.appendingPathComponent("Library.sqlite")) }
        catch { fatalError("WoofStack can't open its library: \(error)") }
        for s in db.allShots() { byID[s.id] = s; byPath[s.path] = s.id }
        canUndo = db.lastBatch() != nil
        refreshRules()
        publishNow()
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let before = (self.tidyRule.prefix, self.tidyRule.autoRename, self.tidyRule.inPlace)
                self.refreshRules()
                if before != (self.tidyRule.prefix, self.tidyRule.autoRename, self.tidyRule.inPlace) { self.schedulePublish() }
            }
        }
    }

    private func refreshRules() {
        tidyRule = TidyRule(prefix: Prefs.library.standardizedFileURL.path + "/", autoRename: Prefs.autoRename, inPlace: Prefs.placement == .inPlace)
    }

    // MARK: Lifecycle

    func start() {
        AppCatalog.shared.startTracking()
        ioQueue.async { AppCatalog.shared.load() }
        TagLearner.shared.rebuild(from: Array(byID.values))
        verifyFiles()
        repairWrongApps()
        restartWatcher()
        rescan()
        autoTrashIfWanted()
    }

    /// Screenshots that arrived from elsewhere (iPhone imports, AirDrop) used to get
    /// whatever app was in front on the Mac. Forget that app, read them again and, if
    /// WoofStack named the file, fix the name. Runs once.
    private func repairWrongApps() {
        let key = "repairedWrongAppsV1"
        guard !Prefs.defaults.bool(forKey: key) else { return }
        Prefs.defaults.set(true, forKey: key)
        let suspects = byID.values.filter { s in
            !s.bundleID.isEmpty && s.status == .analyzed && !Devices.isMacScreen(s.width, s.height)
                && !Detector.takenOnThisMac(s.url, originalName: s.originalName, width: s.width, height: s.height)
        }
        guard !suspects.isEmpty else { return }
        Perf.log("repairWrongApps: \(suspects.count) screenshots lose a guessed app")
        for var s in suspects {
            s.app = ""; s.bundleID = ""
            s.rebuildSearchBlob()
            store(s)
            if s.renamed { renameAfterReading.insert(s.id) }
            enqueue(s.id, priority: false)
        }
    }

    func restartWatcher() {
        if watcher == nil {
            watcher = Watcher(onFiles: { [weak self] urls in self?.watcherFound(urls) },
                              onRemoved: { [weak self] urls in self?.watcherLost(urls) })
        }
        try? FileManager.default.createDirectory(at: Prefs.library, withIntermediateDirectories: true)
        watcher?.start(Prefs.allWatchRoots)
    }

    /// Looks everywhere we're allowed to: watched folders, the library, and Spotlight's
    /// list of files macOS marked as screen captures.
    func rescan() {
        scanning = true
        let roots = Prefs.watchedFolders
        let library = Prefs.library
        ioQueue.async { [weak self] in
            var found: [URL] = []
            let fm = FileManager.default
            for root in roots {
                guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
                found += items.filter(Detector.isImage)
            }
            if let e = fm.enumerator(at: library, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                for case let u as URL in e where Detector.isImage(u) { found.append(u) }
            }
            DispatchQueue.main.async {
                self?.discover(found, live: false, inLibrary: true)
                if Prefs.defaults.bool(forKey: Prefs.Key.spotlightDiscovery) { self?.spotlightScan() } else { self?.scanning = false }
            }
        }
        requeueStale()
    }

    private func spotlightScan() {
        let q = NSMetadataQuery()
        q.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1")
        q.searchScopes = [NSMetadataQueryUserHomeScope]
        spotlightObserver = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                q.disableUpdates()
                var urls: [URL] = []
                for i in 0..<q.resultCount {
                    guard let item = q.result(at: i) as? NSMetadataItem,
                          let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
                    if path.contains("/Library/") || path.contains("/.Trash/") || path.contains("/node_modules/") { continue }
                    if path.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }
                    urls.append(URL(fileURLWithPath: path))
                }
                q.stop()
                if let o = self.spotlightObserver { NotificationCenter.default.removeObserver(o) }
                self.spotlight = nil
                // Spotlight's index can be stale: only trust files that still carry the marker.
                self.ioQueue.async { [weak self] in
                    let marked = urls.filter(Detector.hasScreenCaptureMarker)
                    DispatchQueue.main.async {
                        self?.discover(marked, live: false, trusted: true)
                        self?.scanning = false
                    }
                }
            }
        }
        spotlight = q
        q.start()
    }

    // MARK: Discovery

    /// Adds new screenshots. `live` = just taken; those get the full treatment
    /// (frontmost-app hint, auto rename/move, toast).
    /// `relinkOnly` = only reconnect known screenshots that were moved; add nothing new.
    func discover(_ urls: [URL], live: Bool, trusted: Bool = false, inLibrary: Bool = false, relinkOnly: Bool = false) {
        let strictness = Prefs.strictness
        let libraryPath = Prefs.library.standardizedFileURL.path
        let known = Set(byPath.keys)
        let missingBySize = Dictionary(grouping: byID.values.filter { $0.status == .missing }, by: \.bytes)
        ioQueue.async { [weak self] in
            var fresh: [(Shot, Bool)] = []
            var relinks: [(Int64, String)] = []
            for raw in urls {
                let url = raw.standardizedFileURL
                if known.contains(url.path) { continue }
                let isInLibrary = url.path.hasPrefix(libraryPath + "/")
                // Files in our own library are screenshots by definition.
                guard trusted || isInLibrary || Detector.isScreenshot(url, strictness: strictness) else { continue }
                guard Detector.isImage(url) else { continue }
                let rv = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
                let bytes = Int64(rv?.fileSize ?? 0)
                // A file we lost track of (moved in Finder)? Relink, keep its tags.
                if let candidates = missingBySize[bytes], let img = Analyzer.loadImage(url, maxPixel: 512) {
                    let h = Analyzer.dHash(img)
                    if let m = candidates.first(where: { Analyzer.hamming($0.dhash, h) <= 1 }) {
                        relinks.append((m.id, url.path)); continue
                    }
                }
                if relinkOnly { continue }
                let info = Analyzer.quickInfo(url)
                var s = Shot(path: url.path, originalName: url.lastPathComponent,
                             created: Detector.dateFromName(url.lastPathComponent) ?? info?.created ?? rv?.creationDate ?? Date())
                s.bytes = bytes
                s.width = info?.width ?? 0
                s.height = info?.height ?? 0
                let isLive = live && Date().timeIntervalSince(s.created) < 120
                if isLive, Detector.takenOnThisMac(url, originalName: s.originalName, width: s.width, height: s.height),
                   let app = AppCatalog.shared.frontmost(at: s.created) { s.app = app.name; s.bundleID = app.bundleID }
                s.rebuildSearchBlob()
                fresh.append((s, isLive))
            }
            // Insert off the main thread; the main actor only registers the results.
            guard let db = self?.db else { return }
            Perf.measure("Library.insert") {
                for i in fresh.indices { fresh[i].0.id = db.save(fresh[i].0) }
            }
            DispatchQueue.main.async { self?.ingest(fresh, relinks: relinks) }
        }
    }

    private func ingest(_ fresh: [(Shot, Bool)], relinks: [(Int64, String)]) {
        for (id, path) in relinks {
            guard var s = byID[id] else { continue }
            byPath[s.path] = nil
            s.path = path; s.status = .analyzed
            s.rebuildSearchBlob()
            store(s)
        }
        var newIDs: [(Int64, Bool)] = []
        for (s, isLive) in fresh where byPath[s.path] == nil && s.id != 0 && byID[s.id] == nil {
            let id = s.id
            byID[id] = s; byPath[s.path] = id
            if isLive { liveIDs.insert(id) }
            newIDs.append((id, isLive))
        }
        // Newest first, so recent screenshots are useful within seconds.
        for (id, isLive) in newIDs.sorted(by: { (byID[$0.0]?.created ?? .distantPast) > (byID[$1.0]?.created ?? .distantPast) }) {
            enqueue(id, priority: isLive)
        }
        schedulePublish()
    }

    private func requeueStale() {
        for s in byID.values where s.status == .pending || (s.status == .analyzed && s.version < Analyzer.version) {
            enqueue(s.id, priority: false)
        }
    }

    // MARK: Analysis

    private func enqueue(_ id: Int64, priority: Bool) {
        guard let s = byID[id], !inFlight.contains(id) else { return }
        inFlight.insert(id)
        queued += 1
        sessionTotal += 1
        let url = s.url, name = s.originalName
        let hint: (name: String, bundleID: String)? = s.app.isEmpty ? nil : (s.app, s.bundleID)
        let accuracy = Prefs.accuracy
        let detectSensitive = Prefs.detectSensitive
        let op = BlockOperation { [weak self] in
            let t0 = Date()
            let analysis = Analyzer.analyze(url, accuracy: accuracy)
            Perf.record("Analyzer.analyze (bg)", Date().timeIntervalSince(t0) * 1000)
            let verdict = analysis.map { Classifier.classify($0, fileName: name, appHint: hint) }
            DispatchQueue.main.async {
                self?.finish(id, analysis, verdict, detectSensitive: detectSensitive)
            }
        }
        op.queuePriority = priority ? .veryHigh : .normal
        op.qualityOfService = priority ? .userInitiated : .utility
        analysisQueue.addOperation(op)
    }

    private func finish(_ id: Int64, _ a: Analysis?, _ v: Verdict?, detectSensitive: Bool) {
        Perf.measure("Library.finish") { finishBody(id, a, v, detectSensitive: detectSensitive) }
    }

    private func finishBody(_ id: Int64, _ a: Analysis?, _ v: Verdict?, detectSensitive: Bool) {
        inFlight.remove(id)
        queued = max(0, queued - 1)
        let tidyThis = tidyInitialScan
        if queued == 0 { sessionTotal = 0; tidyInitialScan = false }
        guard var s = byID[id] else { return }
        guard let a, let v else {
            s.status = FileManager.default.fileExists(atPath: s.path) ? .failed : .missing
            store(s); return
        }
        s.width = a.width; s.height = a.height; s.dhash = a.dhash
        s.boxes = a.boxes; s.text = a.text; s.labels = a.labels
        s.category = v.category; s.app = v.app; s.bundleID = v.bundleID
        s.title = v.title; s.links = v.links
        // Your own call (from the ⋯ menu) beats detection.
        s.sensitive = s.sensitiveChoice ?? (detectSensitive && v.sensitive)
        s.autoTags = v.autoTags.filter { $0 != "sensitive" } + (s.sensitive ? ["sensitive"] : [])
        s.status = .analyzed; s.version = Analyzer.version
        // Your own tags, learned: strong lookalikes get them automatically (✨).
        TagLearner.shared.update(s)
        for t in TagLearner.shared.autoTags(for: s) where !s.learned.contains(t) { s.learned.append(t) }
        s.rebuildSearchBlob()
        store(s)

        if renameAfterReading.remove(id) != nil, s.renamed, Prefs.autoRename {
            organize([id], rename: true, move: false, batch: "fix-app-\(UUID().uuidString)")
            return
        }
        let live = liveIDs.remove(id) != nil
        let wantsRename = Prefs.autoRename && (live || tidyThis || Prefs.defaults.bool(forKey: Prefs.Key.renameExisting)) && !s.renamed
        let wantsMove = Prefs.placement == .library && live
        if wantsRename || wantsMove {
            let old = s.fileName
            let batch = "auto-\(UUID().uuidString)"
            organize([id], rename: wantsRename, move: wantsMove, batch: batch)
            if live, let updated = byID[id] { announce(FetchEvent(shot: updated, oldName: old, batch: batch)) }
        } else {
            // Existing files are only touched when the user tidies them.
            if live {
                if Prefs.finderTags { Organizer.writeFinderTags(s) }
                announce(FetchEvent(shot: s, oldName: s.fileName, batch: nil))
            }
        }
    }

    private func announce(_ e: FetchEvent) {
        lastFetch = e
        NotificationCenter.default.post(name: .woofStackFetched, object: e)
    }

    // MARK: Organizing

    /// Renames and/or moves shots per the settings; one undo step per call.
    @discardableResult
    func organize(_ ids: [Int64], rename: Bool, move: Bool, batch: String = "tidy-\(UUID().uuidString)") -> Int {
        var moves: [Database.Move] = []
        for id in ids {
            guard var s = byID[id], s.status != .missing else { continue }
            let target = Organizer.target(for: s, rename: rename, move: move)
            let from = s.url
            if let to = Organizer.move(from, to: target) {
                selfMoved[from.path] = Date(); selfMoved[to.path] = Date()
                byPath[s.path] = nil
                s.path = to.standardizedFileURL.path
                if rename { s.renamed = true }
                s.rebuildSearchBlob()
                store(s)
                moves.append(.init(shotID: id, from: from.path, to: s.path))
            }
            if Prefs.finderTags { Organizer.writeFinderTags(s) }
        }
        if !moves.isEmpty { db.record(batch: batch, moves: moves); canUndo = true }
        return moves.count
    }

    /// Tidy everything that isn't tidy yet.
    var untidyIDs: [Int64] { shots.filter { !isTidy($0) }.map(\.id) }

    func isTidy(_ s: Shot) -> Bool {
        let r = tidyRule
        return (s.renamed || !r.autoRename) && (r.inPlace || s.path.hasPrefix(r.prefix))
    }

    func tidy(_ ids: [Int64]) -> Int {
        organize(ids.filter { byID[$0]?.status == .analyzed }, rename: Prefs.autoRename, move: Prefs.placement == .library)
    }

    func undoLast() {
        guard let (batch, moves) = db.lastBatch() else { canUndo = false; return }
        if batch.hasPrefix("trash-") { untrash(batch, moves) } else { for m in moves {
            guard var s = byID[m.shotID] else { continue }
            let from = URL(fileURLWithPath: m.to), back = URL(fileURLWithPath: m.from)
            guard FileManager.default.fileExists(atPath: from.path) else { continue }
            if let to = Organizer.move(from, to: back) {
                selfMoved[from.path] = Date(); selfMoved[to.path] = Date()
                byPath[s.path] = nil
                s.path = to.standardizedFileURL.path
                s.renamed = false
                s.rebuildSearchBlob()
                store(s)
            }
        } }
        db.forget(batch: batch)
        canUndo = db.lastBatch() != nil
    }

    func undo(batch: String) {
        guard let (last, _) = db.lastBatch(), last == batch else { return }
        undoLast()
    }

    // MARK: Edits

    func update(_ id: Int64, _ change: (inout Shot) -> Void) {
        guard var s = byID[id] else { return }
        change(&s)
        s.rebuildSearchBlob()
        store(s)
    }

    func setTitle(_ id: Int64, _ title: String) {
        update(id) { $0.title = title.trimmingCharacters(in: .whitespacesAndNewlines) }
        if Prefs.autoRename { organize([id], rename: true, move: false) }
    }

    func toggleFavorite(_ ids: [Int64]) {
        let on = !ids.allSatisfy { byID[$0]?.favorite == true }
        for id in ids { update(id) { $0.favorite = on } }
    }

    /// Marks shots sensitive or not by hand; re-sniffing keeps your choice.
    func setSensitive(_ on: Bool, for ids: [Int64]) {
        for id in ids {
            update(id) { s in
                s.sensitiveChoice = on
                s.sensitive = on
                s.autoTags = s.autoTags.filter { $0 != "sensitive" } + (on ? ["sensitive"] : [])
            }
        }
    }

    func addTag(_ tag: String, to ids: [Int64]) {
        let t = tag.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        for id in ids {
            update(id) { s in
                if !s.tags.contains(t) { s.tags.append(t) }
                s.learned.removeAll { $0 == t }
            }
            if Prefs.finderTags, let s = byID[id] { Organizer.writeFinderTags(s) }
        }
        TagLearner.shared.learn(t, shots: Array(byID.values))
        applyLearned(t)
    }

    /// Gives a learned tag (✨) to every existing screenshot that's a strong match.
    func applyLearned(_ tag: String) {
        guard TagLearner.shared.enabled else { return }
        TagLearner.shared.lookalikes(for: tag, among: Array(byID.values), strict: true) { [weak self] ids in
            guard let self, !ids.isEmpty else { return }
            for id in ids { self.update(id) { s in if !s.tags.contains(tag) && !s.learned.contains(tag) { s.learned.append(tag) } } }
            Perf.log("learner: #\(tag) → \(ids.count) lookalikes")
        }
    }

    /// A ✨ learned tag you agree with becomes a real tag (and a new example).
    func confirmLearned(_ tag: String, on id: Int64) { addTag(tag, to: [id]) }

    var allShots: [Shot] { Array(byID.values) }

    func removeTag(_ tag: String, from id: Int64) { removeTag(tag, from: [id]) }

    /// Takes a tag off several shots at once; the hound relearns the tag once, not per shot.
    func removeTag(_ tag: String, from ids: [Int64]) {
        var rejected: [Int64] = [], hadUserTag = false
        for id in ids {
            guard let before = byID[id] else { continue }
            if before.learned.contains(tag) || before.tags.contains(tag) { rejected.append(id) }
            if before.tags.contains(tag) { hadUserTag = true }
            update(id) { s in s.tags.removeAll { $0 == tag }; s.learned.removeAll { $0 == tag }; s.autoTags.removeAll { $0 == tag } }
            guard let s = byID[id] else { continue }
            var tags = (try? s.url.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
            tags.removeAll { $0 == tag }
            try? (s.url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
        }
        TagLearner.shared.reject(tag, for: rejected)
        if hadUserTag { TagLearner.shared.learn(tag, shots: Array(byID.values)) }
    }

    /// Renames a tag everywhere (merging into `new` if that already exists).
    func renameTag(_ old: String, to new: String) {
        let n = new.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != old else { return }
        for s in byID.values where s.tags.contains(old) || s.learned.contains(old) {
            update(s.id) { s in
                if s.tags.contains(old) { s.tags.removeAll { $0 == old }; if !s.tags.contains(n) { s.tags.append(n) } }
                if s.learned.contains(old) { s.learned.removeAll { $0 == old }; if !s.tags.contains(n) && !s.learned.contains(n) { s.learned.append(n) } }
            }
            if Prefs.finderTags, let s = byID[s.id] { Organizer.writeFinderTags(s); removeFinderTag(old, from: s) }
        }
        let c = TagColors.shared.color(old)
        if c != .none, TagColors.shared.color(n) == .none { TagColors.shared.set(c, for: n) }
        TagColors.shared.set(.none, for: old)
        TagLearner.shared.rebuildProfiles(Array(byID.values))
    }

    /// Removes a tag from every screenshot (it isn't a "this one is wrong" lesson).
    func deleteTag(_ tag: String) {
        for s in byID.values where s.tags.contains(tag) || s.learned.contains(tag) {
            update(s.id) { s in s.tags.removeAll { $0 == tag }; s.learned.removeAll { $0 == tag } }
            if let s = byID[s.id] { removeFinderTag(tag, from: s) }
        }
        TagColors.shared.set(.none, for: tag)
        TagLearner.shared.rebuildProfiles(Array(byID.values))
    }

    private func removeFinderTag(_ tag: String, from s: Shot) {
        var tags = (try? s.url.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
        guard tags.contains(tag) else { return }
        tags.removeAll { $0 == tag }
        try? (s.url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }

    func setCategory(_ c: ShotCategory, for ids: [Int64]) {
        for id in ids { update(id) { $0.category = c } }
    }

    func reanalyze(_ ids: [Int64]) {
        for id in ids {
            update(id) { $0.status = .pending; $0.version = 0 }
            enqueue(id, priority: true)
        }
    }

    func reanalyzeAll() {
        Thumbnails.shared.clear()
        for s in byID.values where s.status != .missing { reanalyze([s.id]) }
    }

    /// Moves files to the Trash (recoverable) and forgets them. When `undoable`, it's one
    /// undo step (⌘Z) that brings the files back from the Trash.
    func trash(_ ids: [Int64], undoable: Bool = true) {
        let shots = ids.compactMap { byID[$0] }
        let urls = shots.map(\.url)
        for u in urls { selfMoved[u.path] = Date() }
        NSWorkspace.shared.recycle(urls) { [weak self] moved, _ in
            Task { @MainActor in
                guard let self else { return }
                let gone = shots.filter { moved[$0.url] != nil }
                self.forget(gone.map(\.id))
                guard undoable, !gone.isEmpty else { return }
                let batch = "trash-\(UUID().uuidString)"
                self.trashed[batch] = gone
                self.db.record(batch: batch, moves: gone.map { .init(shotID: $0.id, from: $0.path, to: moved[$0.url]!.standardizedFileURL.path) })
                self.canUndo = true
            }
        }
    }

    /// Shots trashed this session, by undo batch, so undo brings back their tags and notes
    /// too. After a relaunch, undo still puts the files back; they're sniffed afresh.
    private var trashed: [String: [Shot]] = [:]

    private func untrash(_ batch: String, _ moves: [Database.Move]) {
        let saved = Dictionary((trashed.removeValue(forKey: batch) ?? []).map { ($0.id, $0) }) { a, _ in a }
        var unknown: [URL] = []
        for m in moves {
            let from = URL(fileURLWithPath: m.to)
            guard FileManager.default.fileExists(atPath: from.path),
                  let to = Organizer.move(from, to: URL(fileURLWithPath: m.from)) else { continue }
            selfMoved[from.path] = Date(); selfMoved[to.path] = Date()
            guard var s = saved[m.shotID], byID[s.id] == nil else { unknown.append(to); continue }
            s.path = to.standardizedFileURL.path
            s.rebuildSearchBlob()
            byID[s.id] = s
            byPath[s.path] = s.id
            db.restoreAsync(s)
            TagLearner.shared.update(s)
            schedulePublish()
        }
        if !unknown.isEmpty { discover(unknown, live: false, trusted: true) }
    }

    func forget(_ ids: [Int64]) {
        for id in ids { if let s = byID.removeValue(forKey: id) { byPath[s.path] = nil; TagLearner.shared.forget(id) } }
        db.delete(ids: ids)
        schedulePublish()
    }

    func forgetMissing() { forget(byID.values.filter { $0.status == .missing }.map(\.id)) }

    func resetLibrary() {
        analysisQueue.cancelAllOperations()
        db.deleteAll()
        byID = [:]; byPath = [:]; inFlight = []; queued = 0; sessionTotal = 0
        Thumbnails.shared.clear()
        canUndo = false
        publishNow()
        rescan()
    }

    func shot(_ id: Int64) -> Shot? { byID[id] }

    // MARK: Watcher

    private func watcherFound(_ urls: [URL]) {
        let now = Date()
        selfMoved = selfMoved.filter { now.timeIntervalSince($0.value) < 10 }
        let fresh = urls.filter { selfMoved[$0.standardizedFileURL.path] == nil && byPath[$0.standardizedFileURL.path] == nil }
        // FSEvents reports whole subtrees. Watched folders count only at their top level
        // (like rescan); the library counts all the way down. Deeper files are only
        // used to relink screenshots that were moved there.
        func real(_ u: URL) -> String { u.resolvingSymlinksInPath().standardizedFileURL.path }
        let tops = Set(Prefs.watchedFolders.map(real))
        let library = real(Prefs.library)
        var top: [URL] = [], deep: [URL] = []
        for u in fresh {
            let p = real(u)
            if p.hasPrefix(library + "/") || tops.contains(real(u.deletingLastPathComponent())) { top.append(u) } else { deep.append(u) }
        }
        if !top.isEmpty { discover(top, live: true) }
        if !deep.isEmpty { discover(deep, live: false, relinkOnly: true) }
    }

    private func watcherLost(_ urls: [URL]) {
        for u in urls {
            let p = u.standardizedFileURL.path
            if selfMoved[p] != nil { continue }
            guard let id = byPath[p], var s = byID[id], !FileManager.default.fileExists(atPath: p) else { continue }
            s.status = .missing
            store(s)
        }
    }

    private func verifyFiles() {
        let items = byID.values.map { ($0.id, $0.path, $0.status) }
        ioQueue.async { [weak self] in
            let fm = FileManager.default
            let missing = items.filter { $0.2 != .missing && !fm.fileExists(atPath: $0.1) }.map(\.0)
            let back = items.filter { $0.2 == .missing && fm.fileExists(atPath: $0.1) }.map(\.0)
            DispatchQueue.main.async {
                for id in missing { self?.update(id) { $0.status = .missing } }
                for id in back { self?.update(id) { $0.status = .analyzed } }
            }
        }
    }

    private func autoTrashIfWanted() {
        let days = Prefs.autoTrashDays
        guard days > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        let old = byID.values.filter { $0.created < cutoff && !$0.favorite && $0.tags.isEmpty && $0.note.isEmpty && $0.status != .missing }
        // Not an undo step: ⌘Z shouldn't bring back a launch-time sweep.
        if !old.isEmpty { trash(old.map(\.id), undoable: false) }
    }

    // MARK: Publishing

    private func store(_ s: Shot) {
        byID[s.id] = s
        byPath[s.path] = s.id
        db.saveAsync(s)
        schedulePublish()
    }

    private func schedulePublish() {
        guard !publishScheduled else { return }
        publishScheduled = true
        // Calm while idle, slower while thousands are being sniffed.
        let delay = queued > 50 ? 0.8 : 0.25
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.publishScheduled = false
            self?.publishNow()
        }
    }

    func publishNowForBench() { publishNow() }

    private func publishNow() {
        Perf.measure("Library.publish") { publishBody() }
    }

    private func publishBody() {
        refreshRules()
        // Sort small (date, id) keys, not the big Shot structs (21 ms → ~2 ms at 5k shots).
        let visible: [Shot] = Perf.measure("publish.sort") {
            var keys: [(Double, Int64)] = []
            keys.reserveCapacity(byID.count)
            for (id, s) in byID where s.status != .missing { keys.append((s.created.timeIntervalSinceReferenceDate, id)) }
            keys.sort { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 > $1.1 }
            return keys.map { byID[$0.1]! }
        }
        Perf.measure("publish.assign") { shots = visible }
        var st = LibraryStats()
        st.total = visible.count
        let weekAgo = Date().addingTimeInterval(-7 * 86400)
        var apps: [String: (String, Int)] = [:]
        var tags: [String: Int] = [:]
        for s in visible {
            if s.created > weekAgo { st.recent += 1 }
            if s.favorite { st.favorites += 1 }
            if s.sensitive { st.sensitive += 1 }
            if !isTidy(s) { st.untidy += 1 }
            if s.status == .analyzed { st.byKind[s.category, default: 0] += 1 }
            if !s.app.isEmpty { apps[s.app] = (s.bundleID, (apps[s.app]?.1 ?? 0) + 1) }
            for t in s.tags { tags[t, default: 0] += 1 }
            for t in s.learned where !s.tags.contains(t) { tags[t, default: 0] += 1 }
        }
        st.byApp = apps.map { ($0.key, $0.value.0, $0.value.1) }.sorted { $0.2 > $1.2 }
        st.byTag = tags.map { ($0.key, $0.value) }.sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
        st.duplicateGroups = Perf.measure("Library.duplicates") { Self.duplicates(visible) }
        stats = st
    }

    /// Near-identical images: same size, difference hash within a few bits.
    static func duplicates(_ shots: [Shot]) -> [[Int64]] {
        let buckets = Dictionary(grouping: shots.filter { $0.dhash != 0 && $0.status == .analyzed }) { "\($0.width)x\($0.height)" }
        var groups: [[Int64]] = []
        for (_, items) in buckets where items.count > 1 {
            var used = Set<Int64>()
            for (i, a) in items.enumerated() where !used.contains(a.id) {
                var g = [a.id]
                for b in items[(i + 1)...] where !used.contains(b.id) && Analyzer.hamming(a.dhash, b.dhash) <= 3 {
                    // Same picture, same words: a true duplicate, not just a similar layout.
                    if a.text.count < 20 || abs(a.text.count - b.text.count) < max(8, a.text.count / 20) { g.append(b.id) }
                }
                if g.count > 1 { groups.append(g); used.formUnion(g) }
            }
        }
        return groups
    }
}

extension Notification.Name {
    static let woofStackFetched = Notification.Name("WoofStackFetched")
}

extension Library {
    /// For `--bench` only.
    func benchPublish() { publishNowForBench() }
}


/// Indexing progress, published separately from the library itself.
@MainActor
final class LibraryProgress: ObservableObject {
    static let shared = LibraryProgress()
    @Published var queued = 0            // waiting for analysis
    @Published var sessionTotal = 0      // analysed + queued this session
    @Published var scanning = false
}
