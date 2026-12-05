import AppKit
import Foundation

/// Builds names from the template and moves files into the library.
enum Namer {
    static let tokens: [(String, String)] = [
        ("{date}", "2026-12-05"), ("{time}", "14.32"), ("{app}", "Xcode"), ("{title}", "Build Failed"),
        ("{kind}", "Error"), ("{year}", "2026"), ("{month}", "12"), ("{day}", "05"), ("{original}", "Screenshot 2026-12-05 at 14.32.10"),
    ]

    static func name(for s: Shot, template: String = Prefs.template) -> String {
        let d = s.created
        let cal = Calendar.current
        func two(_ n: Int) -> String { String(format: "%02d", n) }
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        let date = "\(comps.year!)-\(two(comps.month!))-\(two(comps.day!))"
        let time = "\(two(comps.hour!)).\(two(comps.minute!))"
        var title = s.title
        if title.isEmpty { title = s.category == .other ? "" : s.category.singular }
        let values: [String: String] = [
            "{date}": date, "{time}": time, "{app}": s.app, "{title}": title,
            "{kind}": s.category == .other ? "" : s.category.singular, "{year}": "\(comps.year!)",
            "{month}": two(comps.month!), "{day}": two(comps.day!),
            "{original}": (s.originalName as NSString).deletingPathExtension,
        ]
        // An empty part takes its separator with it: "{date} {app} – {title}" without an
        // app is "2026-12-06 Shrink stuff", not "2026-12-06 – Shrink stuff".
        let gap = "\u{1}"
        var out = template
        for (k, v) in values { out = out.replacingOccurrences(of: k, with: v.isEmpty ? gap : v) }
        out = out.replacingOccurrences(of: gap + #"\s*[–—\-·|_]\s*"#, with: gap, options: .regularExpression)
        out = out.replacingOccurrences(of: #"\s*[–—\-·|_]\s*"# + gap, with: gap, options: .regularExpression)
        out = out.replacingOccurrences(of: gap, with: "")
        return tidy(out, fallback: "\(date) at \(time)")
    }

    /// Removes the gaps empty tokens leave behind and anything a file system dislikes.
    static func tidy(_ raw: String, fallback: String) -> String {
        var s = raw.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        s = s.replacingOccurrences(of: #"[\x00-\x1F\\]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        // "a –  – b" → "a – b", leading/trailing separators gone.
        s = s.replacingOccurrences(of: #"(\s*[–—\-·|_]\s*){2,}"#, with: " – ", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " –—-·|_."))
        if s.hasPrefix(".") { s.removeFirst() }
        if s.count > 120 { s = String(s.prefix(120)).trimmingCharacters(in: .whitespaces) }
        return s.isEmpty ? fallback : s
    }

    static func preview(template: String) -> String {
        var s = Shot(path: "/x/Screenshot.png", originalName: "Screenshot 2026-12-05 at 14.32.10.png", created: Date())
        s.app = "Xcode"; s.title = "Build Failed"; s.category = .error
        return name(for: s, template: template) + ".png"
    }
}

enum Organizer {
    /// Folder (inside the library) for a shot, per the chosen structure.
    static func folder(for s: Shot, structure: FolderStructure = Prefs.structure, root: URL = Prefs.library) -> URL {
        let cal = Calendar.current
        let y = cal.component(.year, from: s.created), m = cal.component(.month, from: s.created)
        let monthName = DateFormatter().monthSymbols[m - 1]
        let month = "\(y)/\(String(format: "%02d", m)) \(monthName)"
        let app = s.app.isEmpty ? "Unknown App" : Namer.tidy(s.app, fallback: "Unknown App")
        switch structure {
        case .month: return root.appendingPathComponent(month)
        case .kind: return root.appendingPathComponent(s.category.title)
        case .app: return root.appendingPathComponent(app)
        case .kindMonth: return root.appendingPathComponent(s.category.title).appendingPathComponent(month)
        case .flat: return root
        }
    }

    /// Where a shot should live given current settings. `rename`/`move` say what's allowed.
    static func target(for s: Shot, rename: Bool, move: Bool) -> URL {
        let ext = s.url.pathExtension
        let dir = move ? folder(for: s) : s.url.deletingLastPathComponent()
        let base = rename ? Namer.name(for: s) : (s.fileName as NSString).deletingPathExtension
        return URL(fileURLWithPath: dir.path).appendingPathComponent(base).appendingPathExtension(ext)
    }

    /// Picks "name 2.png", "name 3.png"… if taken (by someone else).
    static func unique(_ url: URL, ignoring current: URL) -> URL {
        let fm = FileManager.default
        if url.standardizedFileURL.path == current.standardizedFileURL.path { return url }
        if !fm.fileExists(atPath: url.path) { return url }
        let dir = url.deletingLastPathComponent(), ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        for i in 2...999 {
            let c = dir.appendingPathComponent("\(base) \(i)").appendingPathExtension(ext)
            if c.standardizedFileURL.path == current.standardizedFileURL.path || !fm.fileExists(atPath: c.path) { return c }
        }
        return dir.appendingPathComponent("\(base) \(UUID().uuidString.prefix(6))").appendingPathExtension(ext)
    }

    /// Moves/renames on disk. Returns the new URL (or nil when nothing changed / failed).
    static func move(_ from: URL, to wanted: URL) -> URL? {
        let fm = FileManager.default
        let to = unique(wanted, ignoring: from)
        guard to.standardizedFileURL.path != from.standardizedFileURL.path else { return nil }
        do {
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            if from.deletingLastPathComponent().path == to.deletingLastPathComponent().path,
               from.lastPathComponent.lowercased() == to.lastPathComponent.lowercased() {
                // Case-only rename on a case-insensitive volume needs a hop.
                let hop = from.deletingLastPathComponent().appendingPathComponent(".woofstack-\(UUID().uuidString)")
                try fm.moveItem(at: from, to: hop)
                try fm.moveItem(at: hop, to: to)
            } else {
                try fm.moveItem(at: from, to: to)
            }
            return to
        } catch {
            NSLog("WoofStack: move failed \(from.path) → \(to.path): \(error)")
            return nil
        }
    }

    /// Writes Finder tags so the hound's work shows up in Finder and Spotlight too.
    static func writeFinderTags(_ s: Shot) {
        let url = s.url
        var tags = (try? url.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
        var wanted = s.tags
        if s.category != .other { wanted.insert(s.category.singular, at: 0) }
        if !s.app.isEmpty { wanted.append(s.app) }
        if s.sensitive { wanted.append("Sensitive") }
        for t in wanted where !tags.contains(t) { tags.append(t) }
        try? (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }
}
