import Foundation

/// A parsed search: free words plus filters.
///   invoice app:safari kind:receipt tag:taxes has:link is:fav before:2026-06 after:2025 today / yesterday / "last week"
struct Query: Equatable {
    var words: [String] = []           // folded
    var phrases: [String] = []         // "exact phrase", folded
    var apps: [String] = []
    var kinds: [ShotCategory] = []
    var tags: [String] = []
    var hasLink = false, hasQR = false, favorite = false, sensitive = false
    var after: Date?
    var before: Date?

    var isEmpty: Bool { self == Query() }

    /// Terms to highlight inside images.
    var highlightTerms: [String] { (words + phrases).filter { $0.count >= 2 } }

    static func parse(_ raw: String) -> Query {
        var q = Query()
        let cal = Calendar.current
        var text = raw

        // Quoted phrases
        let quote = try! NSRegularExpression(pattern: #""([^"]+)""#)
        for m in quote.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            if let r = Range(m.range(at: 1), in: text) { q.phrases.append(String(text[r]).folded) }
            if let r = Range(m.range, in: text) { text.removeSubrange(r) }
        }

        // Relative dates in plain language
        let lower = text.lowercased()
        let now = Date()
        func strip(_ s: String) { text = text.replacingOccurrences(of: s, with: " ", options: .caseInsensitive) }
        if lower.contains("last week") { q.after = cal.date(byAdding: .day, value: -7, to: now); strip("last week") }
        if lower.contains("last month") { q.after = cal.date(byAdding: .month, value: -1, to: now); strip("last month") }
        if lower.contains("this week") { q.after = cal.dateInterval(of: .weekOfYear, for: now)?.start; strip("this week") }
        if lower.contains("this month") { q.after = cal.dateInterval(of: .month, for: now)?.start; strip("this month") }

        for token in text.split(separator: " ").map(String.init) {
            let t = token.lowercased()
            if let v = value(t, "app:") { q.apps.append(v.folded); continue }
            if let v = value(t, "kind:") ?? value(t, "in:") {
                if let k = ShotCategory.allCases.first(where: { $0.rawValue.hasPrefix(v) || $0.title.lowercased().hasPrefix(v) }) { q.kinds.append(k) }
                continue
            }
            if let v = value(t, "tag:") ?? (t.hasPrefix("#") && t.count > 1 ? String(t.dropFirst()) : nil) { q.tags.append(v.folded); continue }
            if t == "has:link" || t == "has:url" { q.hasLink = true; continue }
            if t == "has:qr" { q.hasQR = true; continue }
            if t == "is:fav" || t == "is:favorite" || t == "is:starred" { q.favorite = true; continue }
            if t == "is:sensitive" { q.sensitive = true; continue }
            if let v = value(t, "before:"), let d = date(v) { q.before = d; continue }
            if let v = value(t, "after:"), let d = date(v) { q.after = d; continue }
            if t == "today" { q.after = cal.startOfDay(for: now); continue }
            if t == "yesterday" {
                let start = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))!
                q.after = start; q.before = cal.startOfDay(for: now); continue
            }
            // A bare kind name ("receipts", "errors") works too.
            if let k = ShotCategory.allCases.first(where: { $0 != .other && ($0.title.lowercased() == t || $0.singular.lowercased() == t) }) {
                q.kinds.append(k); continue
            }
            if !t.isEmpty { q.words.append(t.folded) }
        }
        return q
    }

    private static func value(_ t: String, _ prefix: String) -> String? {
        t.hasPrefix(prefix) && t.count > prefix.count ? String(t.dropFirst(prefix.count)) : nil
    }

    private static func date(_ s: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["yyyy-MM-dd", "yyyy-MM", "yyyy"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    /// Relevance score; nil means no match.
    func score(_ s: Shot) -> Double? {
        if favorite && !s.favorite { return nil }
        if sensitive && !s.sensitive { return nil }
        if hasLink && s.links.isEmpty { return nil }
        if hasQR && !s.autoTags.contains("qr") { return nil }
        if let after, s.created < after { return nil }
        if let before, s.created >= before { return nil }
        if !kinds.isEmpty && !kinds.contains(s.category) { return nil }
        if !apps.isEmpty && !apps.contains(where: { s.foldedApp.contains($0) }) { return nil }
        if !tags.isEmpty {
            let mine = s.foldedTags
            if !tags.allSatisfy({ t in mine.contains(where: { $0.hasPrefix(t) }) }) { return nil }
        }
        var score = 1.0
        let title = s.foldedTitle, name = s.foldedName
        for p in phrases {
            guard s.blobContains(p) else { return nil }
            score += title.contains(p) ? 6 : 3
        }
        for w in words {
            guard s.blobContains(w) else { return nil }
            if title.contains(w) { score += 5 }
            if name.contains(w) { score += 3 }
            if s.foldedApp.contains(w) { score += 3 }
            if s.foldedTags.contains(where: { $0.hasPrefix(w) }) { score += 3 }
            score += 1
        }
        return score
    }
}
