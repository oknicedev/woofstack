import Foundation

/// `WoofStack --analyze <files…>` prints what the hound sees. Handy for tuning.
enum CLI {
    /// `WoofStack --bench`: times the hot paths against the real library, no UI.
    @MainActor static func bench() {
        func time(_ label: String, _ n: Int = 20, _ work: () -> Void) {
            let t0 = Date(); for _ in 0..<n { work() }
            print(String(format: "%-28@ %8.2f ms", label as NSString, Date().timeIntervalSince(t0) * 1000 / Double(n)))
        }
        let lib = Library.shared
        let shots = lib.shots
        print("library: \(shots.count) shots · Shot is \(MemoryLayout<Shot>.size) bytes")
        time("Library.duplicates") { _ = Library.duplicates(shots) }
        time("Library.publish (stats)") { lib.benchPublish() }
        time("AppModel.group by day") { _ = AppModel.group(shots) }
        for q in ["error", "receipt last week", "app:safari", "kind:code", "the"] {
            let query = Query.parse(q)
            time("search \"\(q)\"") { _ = shots.compactMap { query.score($0) } }
        }
        time("Prefs.library ×n", 1) { for _ in shots { _ = Prefs.library.standardizedFileURL.path } }
        time("isTidy ×n", 1) { for s in shots { _ = lib.isTidy(s) } }
        time("AppCatalog.icon ×100", 1) { for s in shots.prefix(100) { _ = AppCatalog.shared.icon(forBundle: s.bundleID.isEmpty ? "com.apple.Safari" : s.bundleID) } }
        time("db.save ×50", 1) { for s in shots.prefix(50) { lib.db.save(s) } }
        Perf.flush()
    }

    static func analyze(_ paths: [String]) {
        AppCatalog.shared.load()
        for p in paths {
            let url = URL(fileURLWithPath: p)
            let t0 = Date()
            guard let a = Analyzer.analyze(url, accuracy: Prefs.accuracy) else { print("✗ \(p)"); continue }
            let v = Classifier.classify(a, fileName: url.lastPathComponent, appHint: nil)
            var s = Shot(path: p, originalName: url.lastPathComponent, created: Date())
            s.title = v.title; s.app = v.app; s.category = v.category
            print("""
            ── \(url.lastPathComponent)  (\(String(format: "%.2fs", Date().timeIntervalSince(t0))))
               screenshot? \(Detector.isScreenshot(url, strictness: .smart))  \(a.width)×\(a.height)
               kind: \(v.category.title)   app: \(v.app.isEmpty ? "?" : v.app)   sensitive: \(v.sensitive)
               title: \(v.title)
               tags: \(v.autoTags.joined(separator: ", "))   labels: \(a.labels.prefix(4).joined(separator: ", "))
               links: \(v.links.prefix(3).joined(separator: " "))
               → \(Namer.name(for: s)).\(url.pathExtension)
               text: \(a.text.prefix(160).replacingOccurrences(of: "\n", with: " ⏎ "))
            """)
        }
    }
}
