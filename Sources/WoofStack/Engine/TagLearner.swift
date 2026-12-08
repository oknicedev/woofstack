import Foundation

/// Learns what your tags mean from the screenshots you tag, then suggests them or
/// applies them to screenshots from similar places.
///
/// Each screenshot becomes a sparse TF-IDF vector of features: the app it came from,
/// its kind, link domains, ticket project keys (CUSTSUPP-123 → CUSTSUPP), distinctive
/// words in its title and text, and its shape. A tag's profile is the centroid of the
/// vectors you tagged by hand. Similarity is cosine. Rejections are remembered.
@MainActor
final class TagLearner: ObservableObject {
    static let shared = TagLearner()

    typealias Vec = [String: Float]

    struct Profile { var centroid: Vec; var examples: Int }

    /// Bumped when profiles change, so suggestion UI refreshes.
    @Published private(set) var version = 0
    @Published private(set) var ready = false

    private var raw: [Int64: Vec] = [:]       // un-weighted features
    private var df: [String: Int] = [:]       // document frequency
    private var docs = 0
    private var profiles: [String: Profile] = [:]
    private var rejected: Set<String> = []    // "id|tag"
    private var vectorCache: [Int64: Vec] = [:]

    static let suggestThreshold: Float = 0.30
    static let autoThreshold: Float = 0.52

    private static var rejectedURL: URL { Library.supportDir.appendingPathComponent("rejected-tags.json") }

    private init() {
        if let d = try? Data(contentsOf: Self.rejectedURL), let list = try? JSONDecoder().decode([String].self, from: d) {
            rejected = Set(list)
        }
    }

    var enabled: Bool { Prefs.defaults.bool(forKey: Prefs.Key.learnTags) }

    // MARK: Building

    /// Extracts features for the whole library in the background.
    func rebuild(from shots: [Shot]) {
        let analyzed = shots.filter { $0.status == .analyzed }
        DispatchQueue.global(qos: .utility).async {
            let t0 = Date()
            var raw: [Int64: Vec] = [:]
            var df: [String: Int] = [:]
            raw.reserveCapacity(analyzed.count)
            for s in analyzed {
                let f = Self.features(s)
                raw[s.id] = f
                for k in f.keys { df[k, default: 0] += 1 }
            }
            Perf.record("TagLearner.rebuild (bg)", Date().timeIntervalSince(t0) * 1000)
            DispatchQueue.main.async {
                self.raw = raw; self.df = df; self.docs = analyzed.count
                self.vectorCache = [:]
                self.rebuildProfiles(shots)
                self.ready = true
            }
        }
    }

    /// A shot was analysed or edited: refresh its features.
    func update(_ s: Shot) {
        guard s.status == .analyzed else { return }
        let f = Self.features(s)
        if let old = raw[s.id] { for k in old.keys { df[k, default: 1] -= 1 } } else { docs += 1 }
        for k in f.keys { df[k, default: 0] += 1 }
        raw[s.id] = f
        vectorCache[s.id] = nil
    }

    func forget(_ id: Int64) {
        if let old = raw.removeValue(forKey: id) { for k in old.keys { df[k, default: 1] -= 1 }; docs -= 1 }
        vectorCache[id] = nil
    }

    /// Recomputes every tag's profile from the hand-tagged examples.
    func rebuildProfiles(_ shots: [Shot]) {
        var byTag: [String: [Int64]] = [:]
        for s in shots { for t in s.tags { byTag[t, default: []].append(s.id) } }
        profiles = [:]
        for (tag, ids) in byTag { if let p = profile(ids) { profiles[tag] = p } }
        version += 1
    }

    /// Re-learns one tag (after you add or remove it somewhere).
    func learn(_ tag: String, shots: [Shot]) {
        let ids = shots.filter { $0.tags.contains(tag) }.map(\.id)
        profiles[tag] = profile(ids)
        version += 1
    }

    private func profile(_ ids: [Int64]) -> Profile? {
        var sum: Vec = [:]
        var n = 0
        for id in ids { guard let v = vector(id) else { continue }; n += 1; for (k, w) in v { sum[k, default: 0] += w } }
        guard n > 0 else { return nil }
        return Profile(centroid: Self.normalized(sum), examples: n)
    }

    // MARK: Scoring

    private func idf(_ k: String) -> Float {
        let d = Float(df[k] ?? 0)
        return log((Float(docs) + 1) / (d + 1)) + 1
    }

    private func vector(_ id: Int64) -> Vec? {
        if let v = vectorCache[id] { return v }
        guard let r = raw[id] else { return nil }
        var v: Vec = [:]
        for (k, w) in r {
            // Features on nearly every screenshot say nothing; drop them.
            if docs > 50, Float(df[k] ?? 0) / Float(docs) > 0.4 { continue }
            v[k] = w * idf(k)
        }
        let n = Self.normalized(v)
        vectorCache[id] = n
        return n
    }

    func score(_ s: Shot, tag: String) -> Float {
        guard let p = profiles[tag], let v = vector(s.id) else { return 0 }
        return Self.cosine(v, p.centroid)
    }

    /// Tags worth suggesting for this shot, best first.
    func suggestions(for s: Shot, limit: Int = 3) -> [(tag: String, score: Float)] {
        guard enabled, let v = vector(s.id) else { return [] }
        var out: [(String, Float)] = []
        for (tag, p) in profiles where !s.tags.contains(tag) && !rejected.contains("\(s.id)|\(tag)") {
            let sc = Self.cosine(v, p.centroid)
            // One example is a weak signal: ask for a stronger match.
            let need = p.examples == 1 ? Self.suggestThreshold + 0.15 : Self.suggestThreshold
            if sc >= need { out.append((tag, sc)) }
        }
        return out.sorted { $0.1 > $1.1 }.prefix(limit).map { ($0.0, $0.1) }
    }

    /// Tags to apply on their own: strong matches for tags with 2+ examples.
    func autoTags(for s: Shot) -> [String] {
        guard enabled, let v = vector(s.id) else { return [] }
        return profiles.compactMap { tag, p in
            guard p.examples >= 2, !s.tags.contains(tag), !rejected.contains("\(s.id)|\(tag)") else { return nil }
            let need = Self.autoThreshold + (p.examples == 2 ? 0.08 : 0)
            return Self.cosine(v, p.centroid) >= need ? tag : nil
        }.sorted()
    }

    /// Screenshots that look like they belong under `tag` but don't have it yet.
    /// `strict` uses the auto-tag bar (and needs 2+ examples).
    func lookalikes(for tag: String, among shots: [Shot], strict: Bool = false, completion: @escaping ([Int64]) -> Void) {
        guard let p = profiles[tag], !strict || p.examples >= 2 else { completion([]); return }
        // Vectors are value types: hand a snapshot to a background thread.
        let candidates: [(Int64, Vec)] = shots.compactMap { s in
            guard !s.tags.contains(tag), !(strict && s.learned.contains(tag)), !rejected.contains("\(s.id)|\(tag)"), let v = vector(s.id) else { return nil }
            return (s.id, v)
        }
        let need = strict ? Self.autoThreshold + (p.examples == 2 ? 0.08 : 0)
            : p.examples == 1 ? Self.suggestThreshold + 0.15 : Self.suggestThreshold + 0.05
        DispatchQueue.global(qos: .userInitiated).async {
            let hits = candidates.compactMap { id, v -> (Int64, Float)? in
                let s = Self.cosine(v, p.centroid); return s >= need ? (id, s) : nil
            }.sorted { $0.1 > $1.1 }.map(\.0)
            DispatchQueue.main.async { completion(hits) }
        }
    }

    func reject(_ tag: String, for id: Int64) { reject(tag, for: [id]) }

    func reject(_ tag: String, for ids: [Int64]) {
        guard !ids.isEmpty else { return }
        for id in ids { rejected.insert("\(id)|\(tag)") }
        if let d = try? JSONEncoder().encode(Array(rejected)) { try? d.write(to: Self.rejectedURL) }
        version += 1
    }

    func examples(of tag: String) -> Int { profiles[tag]?.examples ?? 0 }

    // MARK: Features

    nonisolated private static let stopwords: Set<String> = [
        "the", "and", "for", "you", "your", "with", "this", "that", "are", "was", "from", "have", "has", "not", "but", "all",
        "can", "will", "new", "more", "about", "into", "out", "our", "its", "one", "get", "use", "any", "see", "how", "now",
        "file", "edit", "view", "window", "help", "history", "bookmarks", "format", "tools", "go", "search", "home", "menu",
        "today", "yesterday", "settings", "share", "close", "cancel", "done", "back", "next", "open", "save", "more",
        "och", "att", "det", "som", "för", "med", "har", "inte", "den", "till", "kan", "ett", "der", "die", "und", "das",
        "png", "jpg", "screenshot", "skärmavbild", "http", "https", "www", "com",
    ]

    nonisolated(unsafe) private static let ticketKey = try! NSRegularExpression(pattern: #"\b([A-Z][A-Z0-9]{1,15})-\d{1,6}\b"#)

    nonisolated static func features(_ s: Shot) -> Vec {
        var f: Vec = [:]
        if !s.bundleID.isEmpty { f["a:" + s.bundleID] = 2.0 } else if !s.app.isEmpty { f["a:" + s.app.lowercased()] = 2.0 }
        f["k:" + s.category.rawValue] = 1.0
        for l in s.links.prefix(6) {
            if let host = URL(string: l)?.host?.lowercased() {
                let h = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                f["h:" + h] = 1.6
            }
        }
        let ns = s.text as NSString
        for m in ticketKey.matches(in: s.text, range: NSRange(location: 0, length: ns.length)).prefix(5) {
            f["t:" + ns.substring(with: m.range(at: 1))] = 1.6
        }
        for w in tokens(s.title) { f["w:" + w] = max(f["w:" + w] ?? 0, 1.3) }
        var count = 0
        for w in tokens(s.text) {
            let k = "w:" + w
            if f[k] == nil { f[k] = 1.0; count += 1 } else { f[k]! = min(f[k]! + 0.25, 2.0) }
            if count >= 80 { break }
        }
        for t in s.autoTags where ["window", "mobile", "full-screen", "selection", "scrolling", "dark"].contains(t) {
            f["s:" + t] = 0.4
        }
        return f
    }

    nonisolated static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .compactMap { sub -> String? in
                guard sub.count >= 3, sub.count <= 24, sub.contains(where: \.isLetter) else { return nil }
                let w = String(sub)
                return stopwords.contains(w) ? nil : w
            }
    }

    nonisolated static func normalized(_ v: Vec) -> Vec {
        let n = sqrt(v.values.reduce(0) { $0 + $1 * $1 })
        guard n > 0 else { return v }
        return v.mapValues { $0 / n }
    }

    nonisolated static func cosine(_ a: Vec, _ b: Vec) -> Float {
        let (small, big) = a.count < b.count ? (a, b) : (b, a)
        var dot: Float = 0
        for (k, w) in small { if let x = big[k] { dot += w * x } }
        return dot
    }
}
