import AppKit
import Foundation
import NaturalLanguage

/// Turns raw pixels + text into meaning: what kind of screenshot, which app, a human
/// title, tags, links and whether it holds something sensitive.
struct Verdict {
    var category: ShotCategory
    var app: String
    var bundleID: String
    var title: String
    var autoTags: [String]
    var links: [String]
    var sensitive: Bool
}

enum Classifier {
    // MARK: Apps → kinds

    private static let appKinds: [(String, ShotCategory, Double)] = [
        ("com.apple.dt.Xcode", .code, 3), ("com.microsoft.VSCode", .code, 3), ("com.jetbrains", .code, 3),
        ("dev.zed.Zed", .code, 3), ("com.sublimetext", .code, 3), ("com.todesktop.230313mzl4w4u92", .code, 3),
        ("com.github.GitHubClient", .code, 2), ("com.apple.Terminal", .terminal, 4), ("com.googlecode.iterm2", .terminal, 4),
        ("dev.warp", .terminal, 4), ("com.mitchellh.ghostty", .terminal, 4), ("net.kovidgoyal.kitty", .terminal, 4),
        ("com.tinyspeck.slackmacgap", .chat, 3.5), ("com.apple.MobileSMS", .chat, 3.5), ("net.whatsapp", .chat, 3.5),
        ("com.hnc.Discord", .chat, 3.5), ("com.microsoft.teams", .chat, 2.5), ("ru.keepcoder.Telegram", .chat, 3.5),
        ("org.whispersystems.signal", .chat, 3.5), ("com.facebook.archon", .chat, 3.5),
        ("com.apple.mail", .email, 3.5), ("com.microsoft.Outlook", .email, 3.5), ("com.readdle.smartemail", .email, 3.5),
        ("com.superhuman", .email, 3.5), ("com.apple.Maps", .map, 4), ("com.figma.Desktop", .design, 3.5),
        ("com.bohemiancoding.sketch3", .design, 3.5), ("com.adobe.Photoshop", .design, 3.5), ("com.adobe.illustrator", .design, 3.5),
        ("com.pixelmatorteam", .design, 3), ("com.seriflabs", .design, 3), ("com.apple.iWork.Pages", .document, 3),
        ("com.microsoft.Word", .document, 3), ("com.apple.Preview", .document, 1.5), ("notion.id", .document, 2),
        ("md.obsidian", .document, 2), ("com.apple.Notes", .document, 2), ("com.apple.iWork.Numbers", .spreadsheet, 3.5),
        ("com.microsoft.Excel", .spreadsheet, 3.5), ("com.apple.iCal", .calendar, 4), ("com.flexibits.fantastical", .calendar, 4),
        ("us.zoom.xos", .meeting, 3.5), ("com.apple.FaceTime", .meeting, 3), ("com.apple.systempreferences", .settings, 4),
        ("com.apple.Photos", .photo, 2.5), ("com.apple.QuickTimePlayerX", .video, 3), ("com.apple.TV", .video, 3),
        ("com.colliderli.iina", .video, 3), ("org.videolan.vlc", .video, 3),
        ("com.apple.Safari", .web, 1.5), ("com.google.Chrome", .web, 1.5), ("company.thebrowser", .web, 1.5),
        ("org.mozilla.firefox", .web, 1.5), ("com.brave.Browser", .web, 1.5), ("com.microsoft.edgemac", .web, 1.5),
        ("com.operasoftware", .web, 1.5), ("com.vivaldi", .web, 1.5),
    ]

    static func kind(forBundle id: String) -> (ShotCategory, Double)? {
        guard !id.isEmpty else { return nil }
        return appKinds.first { id.hasPrefix($0.0) }.map { ($0.1, $0.2) }
    }

    // MARK: Text signals

    private struct Rule { let pattern: NSRegularExpression; let weight: Double }
    private static func rx(_ s: String, _ w: Double) -> Rule {
        Rule(pattern: try! NSRegularExpression(pattern: s, options: [.caseInsensitive, .anchorsMatchLines]), weight: w)
    }

    private static let rules: [ShotCategory: [Rule]] = [
        .error: [rx(#"\b(error|exception|fatal|traceback|panic|segfault|crash(ed)?|failed|failure)\b"#, 1.3),
                 rx(#"\b(not found|denied|unable to|couldn['’]t|can['’]t be opened|unexpectedly|is damaged|went wrong|try again)\b"#, 1.2),
                 rx(#"\b(fehler|fel|erreur|errore|virhe)\b"#, 1.2), rx(#"\b(4\d\d|5\d\d) (not found|error|forbidden|bad gateway|internal)"#, 2.5)],
        .code: [rx(#"\b(func|def|class|struct|enum|import|return|const|let|var|public|private|static|async|await)\b"#, 0.45),
                rx(#"(=>|->|::|\{\s*$|^\s*\}|;\s*$|\(\)|</?[a-z]+>|#include|//)"#, 0.45),
                rx(#"\b(if|else|for|while)\s*\(?.*\)?\s*\{"#, 0.6), rx(#"\.(swift|js|ts|tsx|py|rb|go|rs|java|kt|cpp|h|css|html|json|yml)\b"#, 0.8)],
        .terminal: [rx(#"^\s*([$%❯➜λ]|\w+@[\w.-]+\s?[~/][^\s]*\s?[$%#])\s*(sudo|cd|ls|git|npm|brew|swift|python3?|node|make|cat|echo|curl|ssh|docker|kubectl|yarn|pnpm|cargo|go|rm|mv|cp|mkdir|open|vim?|nano|export)\b"#, 1.6), rx(#"\b(sudo|brew|npm|yarn|pnpm|git|cd|ls|ssh|docker|kubectl|pip|cargo)\s"#, 0.9),
                    rx(#"~/|Last login:|zsh|bash:|command not found"#, 1.4)],
        .ticket: [rx(#"\b[A-Z][A-Z0-9]{1,15}-\d{1,6}\b"#, 1.1),
                  rx(#"\b(assignee|reporter|sprint|story points|priority|backlog|epic|subtask|sub-task|jira|youtrack|linear|in progress|to do|in review|acceptance criteria|original estimate|time tracking|resolution|fix versions?)\b"#, 0.9)],
        .chat: [rx(#"^\s*\d{1,2}[:.]\d{2}(\s?[AP]M)?\s*$"#, 0.6), rx(#"^[\p{Lu}][\p{L}.'’-]+( [\p{Lu}][\p{L}.'’-]+){0,2}\s+\d{1,2}[:.]\d{2}(\s?[AP]M)?$"#, 1.0), rx(#"\b(reply in thread|replied|typing|delivered|read \d|iMessage|message #|new messages|reactions?)\b"#, 1.5),
                rx(#"\b(today at|yesterday at)\b"#, 1.2), rx(#"^@?\w+\s+\d{1,2}:\d{2}"#, 0.8)],
        .email: [rx(#"^\s*(from|to|cc|subject|ämne|från|till|von|an|betreff)\s*:"#, 1.6),
                 rx(#"\b(reply all|forward|inbox|unsubscribe|sent from my|archive|svara alla)\b"#, 1.0), rx(#"\b[\w.+-]+@[\w-]+\.[\w.]+\b"#, 0.6)],
        .social: [rx(#"\b(retweet|repost|reposts|likes|followers|following|quote|liked by|views|follow|subscribe)\b"#, 1.0),
                  rx(#"(^|\s)@[A-Za-z0-9_]{2,}"#, 0.6), rx(#"·\s*\d+[smhd]\b"#, 1.5), rx(#"\b(twitter|instagram|tiktok|linkedin|bluesky|threads|mastodon|reddit|upvote)\b"#, 1.2)],
        .web: [rx(#"https?://|www\.|\.(com|org|net|io|dev|se|de|co\.uk|app)\b"#, 0.6), rx(#"\b(sign in|log in|cookies|accept all|search|menu|home)\b"#, 0.3)],
        .receipt: [rx(#"\b(total|subtotal|sub-total|tax|vat|moms|summa|att betala|receipt|kvitto|invoice|faktura|rechnung|quittung|amount paid|order (no|number|#)|payment)\b"#, 1.3),
                   rx(#"(\$|€|£|kr|SEK|USD|EUR)\s?\d+[.,]\d{2}|\d+[.,]\d{2}\s?(kr|SEK|€|USD|EUR)"#, 0.6)],
        .shopping: [rx(#"\b(add to (cart|bag|basket)|buy now|in stock|out of stock|free shipping|free delivery|lägg i varukorgen|in den warenkorb|checkout|wishlist)\b"#, 1.8),
                    rx(#"\b(reviews?|ratings?|★|size|color|quantity)\b"#, 0.4)],
        .map: [rx(#"\b(directions|route|drive|walk|transit|arrive|eta|\d+\s?(min|km|mi)\b)"#, 0.7), rx(#"\b(street|st\.|ave|road|gatan|vägen|straße)\b"#, 0.5)],
        .design: [rx(#"\b(layers|frame|auto layout|fill|stroke|opacity|export|constraints|artboard|prototype|components?|blend)\b"#, 0.8)],
        .spreadsheet: [rx(#"^\s*[A-Z]\s+[A-Z]\s+[A-Z]\s+[A-Z]"#, 2), rx(#"=SUM|=AVERAGE|=IF\(|=VLOOKUP"#, 2.5)],
        .calendar: [rx(#"\b(mon|tue|wed|thu|fri|sat|sun|mån|tis|ons|tor|fre|lör|sön)\b"#, 0.4), rx(#"\b(all-day|heldag|week \d+|vecka \d+|today)\b"#, 1.0),
                    rx(#"\b\d{1,2}\s?(AM|PM)\b"#, 0.3)],
        .meeting: [rx(#"\b(unmute|share screen|participants|leave meeting|end meeting|end call|raise hand|breakout rooms?|you're muted|waiting room)\b"#, 1.4), rx(#"\b(zoom|google meet|webex|teams meeting)\b"#, 1.5)],
        .settings: [rx(#"\b(privacy & security|wi-?fi|bluetooth|general|appearance|notifications|control center|desktop & dock|login items|accessibility)\b"#, 0.8)],
        .video: [rx(#"\b(youtube|netflix|subscribe|views|watch later|playlist|\d+:\d{2}\s*/\s*\d+:\d{2})\b"#, 1.0)],
    ]

    private static func score(_ text: String, _ rules: [Rule]) -> Double {
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        var s = 0.0
        for r in rules {
            let n = r.pattern.numberOfMatches(in: text, range: range)
            // Diminishing returns: the 10th "error" says less than the first.
            if n > 0 { s += r.weight * (1 + log(Double(n))) }
        }
        return s
    }

    // MARK: Main entry

    static func classify(_ a: Analysis, fileName: String, appHint: (name: String, bundleID: String)?) -> Verdict {
        let text = a.text
        let words = text.split(whereSeparator: { $0.isWhitespace }).count

        // 1. Which app? Live capture hint wins; otherwise read the menu bar.
        var app = appHint?.name ?? ""
        var bundleID = appHint?.bundleID ?? ""
        if app.isEmpty, let found = AppCatalog.shared.appFromMenuBar(a) {
            app = found.name; bundleID = found.bundleID
        }
        if app.isEmpty, let found = AppCatalog.shared.appFromFileName(fileName) {
            app = found.name; bundleID = found.bundleID
        }

        // 2. Score kinds.
        var scores: [ShotCategory: Double] = [:]
        for (cat, rs) in rules { scores[cat] = score(text, rs) }
        if let (cat, w) = kind(forBundle: bundleID) { scores[cat, default: 0] += w }
        let labelSet = Set(a.labels.map { $0.lowercased() })
        if labelSet.contains("map") || labelSet.contains("diagram map") { scores[.map, default: 0] += 2.5 }
        if labelSet.contains("receipt") { scores[.receipt, default: 0] += 2 }
        let avgWordsPerLine = a.boxes.isEmpty ? 0 : Double(words) / Double(a.boxes.count)
        if words > 120 && avgWordsPerLine > 5 { scores[.document, default: 0] += 1.5 + Double(words) / 400 }
        let numericBoxes = a.boxes.filter { $0.text.range(of: #"^[\d\s.,%$€£:-]+$"#, options: .regularExpression) != nil }.count
        if a.boxes.count > 20, Double(numericBoxes) / Double(a.boxes.count) > 0.45 { scores[.spreadsheet, default: 0] += 2.2 }
        // Errors only count when they're prominent, not one word in a log.
        if let e = scores[.error], e > 0, words > 300 { scores[.error] = e * 0.5 }
        // Code and terminal share vocabulary; let the app decide when it can.
        if (scores[.terminal] ?? 0) > 2.5 { scores[.code, default: 0] *= 0.6 }

        var category: ShotCategory = .other
        if let best = scores.max(by: { $0.value < $1.value }), best.value >= 1.6 { category = best.key }
        if category == .other {
            let looksLikeUI = labelSet.contains("screenshot") || labelSet.contains("document") || words >= 6
            if let (cat, _) = kind(forBundle: bundleID) { category = cat }
            else if words < 4 && !labelSet.contains("screenshot") { category = .photo }
            else if words > 120 && avgWordsPerLine > 5 { category = .document }
            else if looksLikeUI { category = .interface }
        }

        // 3. Links (data detectors + QR codes).
        var links: [String] = []
        if let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let joined = a.boxes.map(\.text).joined(separator: " ")
            for m in det.matches(in: joined, range: NSRange(joined.startIndex..., in: joined)) {
                if let u = m.url?.absoluteString, !u.hasPrefix("mailto:"), !links.contains(u) { links.append(u) }
                if links.count >= 12 { break }
            }
        }
        for b in a.barcodes where !links.contains(b) { links.insert(b, at: 0) }

        // 4. Sensitive?
        let sensitive = Sensitive.check(text)

        // 5. Tags
        var tags: [String] = []
        if !app.isEmpty { tags.append(app) }
        let shape = Shape.of(a)
        tags.append(shape.rawValue)
        if !a.barcodes.isEmpty { tags.append("qr") }
        if a.meanLuminance < 0.32 { tags.append("dark") }
        if sensitive { tags.append("sensitive") }
        if let lang = Language.detect(text) { tags.append(lang) }

        let title = Titler.title(for: a, category: category, app: app)
        return Verdict(category: category, app: app, bundleID: bundleID, title: title,
                       autoTags: tags, links: links, sensitive: sensitive)
    }
}

// MARK: - Shape of the capture

enum Shape: String {
    case fullScreen = "full-screen", window, selection, mobile, scrolling

    static func of(_ a: Analysis) -> Shape {
        if Devices.isPhoneScreen(a.width, a.height) { return .mobile }
        if a.hasTransparentCorners { return .window }
        if a.height > a.width * 3 && a.width < 1600 { return .scrolling }
        if Devices.isMacScreen(a.width, a.height) { return .fullScreen }
        return .selection
    }
}

enum Devices {
    static func isMacScreen(_ w: Int, _ h: Int) -> Bool {
        for s in NSScreen.screens {
            let f = s.frame.size, k = s.backingScaleFactor
            if Int(f.width * k) == w && Int(f.height * k) == h { return true }
            if Int(f.width) == w && Int(f.height) == h { return true }
        }
        let common: Set<String> = ["2560x1600", "2880x1800", "3024x1964", "3456x2234", "2940x1912", "3420x2224", "2560x1664",
                                   "1440x900", "1680x1050", "1920x1080", "1920x1200", "2560x1440", "3840x2160", "5120x2880",
                                   "6016x3384", "3360x2100", "1512x982", "1728x1117", "1470x956", "1710x1112", "2048x1280"]
        return common.contains("\(w)x\(h)")
    }

    static func isPhoneScreen(_ w: Int, _ h: Int) -> Bool {
        let phones: Set<String> = ["1170x2532", "1179x2556", "1284x2778", "1290x2796", "1125x2436", "1242x2688", "828x1792",
                                   "750x1334", "1242x2208", "1080x2340", "1206x2622", "1320x2868", "640x1136", "1080x1920",
                                   "1440x3120", "1080x2400", "1440x3200", "2048x2732", "1668x2388", "1640x2360", "1488x2266", "2064x2752"]
        return phones.contains("\(w)x\(h)") || phones.contains("\(h)x\(w)")
    }
}

// MARK: - Title

enum Titler {
    private static let junk = try! NSRegularExpression(
        pattern: #"^(\d{1,2}[:.]\d{2}(\s?[AP]M)?|[\d\s.,:/%-]+|https?://\S+|www\.\S+|[^\p{L}]*|(file|edit|view|window|help|go|history|bookmarks|format|tools)( |$).*)$"#,
        options: [.caseInsensitive])

    /// Picks the most prominent, readable line: big type near the top wins.
    static func title(for a: Analysis, category: ShotCategory, app: String) -> String {
        let menuBarCut = Devices.isMacScreen(a.width, a.height) ? 0.965 : 1.01
        var best: (String, Double)?
        for b in a.boxes {
            if b.y + b.h > menuBarCut { continue }
            let t = clean(b.text)
            let len = t.count
            guard len >= 4, len <= 90 else { continue }
            let ns = t as NSString
            if junk.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) != nil { continue }
            let letters = t.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
            guard Double(letters) / Double(len) > 0.55 else { continue }
            if !app.isEmpty, t.caseInsensitiveCompare(app) == .orderedSame { continue }
            if t.range(of: #"\.(png|jpe?g|heic|gif|pdf|mov|mp4|zip|docx?|xlsx?|pptx?)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            if Detector.looksLikeScreenshotName(t) { continue }

            var s = b.h * 100                                  // font size
            s *= 0.65 + 0.55 * (b.y + b.h)                     // nearer the top
            let wordsCount = t.split(separator: " ").count
            s *= wordsCount >= 2 ? 1.2 : 0.75                  // phrases beat single words
            if len > 60 { s *= 0.75 }
            if t == t.uppercased() && len > 8 { s *= 0.8 }
            if category == .error, t.range(of: #"error|fail|exception|crash|can.t|couldn.t|unable|denied|not found"#, options: [.regularExpression, .caseInsensitive]) != nil { s *= 2.2 }
            if category == .ticket, t.range(of: #"\b[A-Z][A-Z0-9]{1,15}-\d+\b"#, options: .regularExpression) != nil, wordsCount >= 3 { s *= 1.8 }
            if category == .receipt, t.range(of: #"total|summa|order|receipt|kvitto|invoice"#, options: [.regularExpression, .caseInsensitive]) != nil { s *= 1.6 }
            if best == nil || s > best!.1 { best = (t, s) }
        }
        var title = best?.0 ?? ""
        if title.count > 64 {
            let cut = title.prefix(64)
            title = (cut.range(of: " ", options: .backwards).map { String(cut[..<$0.lowerBound]) } ?? String(cut)) + "…"
        }
        return title
    }

    static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).subtracting(CharacterSet(charactersIn: "?!)…\"”'")))
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return t
    }
}

// MARK: - Sensitive content

enum Sensitive {
    private static let patterns: [NSRegularExpression] = [
        #"\b(sk|pk|rk)[-_](live|test|proj)?[-_]?[A-Za-z0-9]{20,}"#,       // Stripe / OpenAI-style keys
        #"\bAKIA[0-9A-Z]{16}\b"#,                                          // AWS
        #"\bgh[pousr]_[A-Za-z0-9]{30,}"#,                                  // GitHub
        #"\bxox[abpr]-[A-Za-z0-9-]{10,}"#,                                 // Slack
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
        #"\b(password|passwd|passcode|lösenord|passwort|mot de passe|contraseña|recovery code|seed phrase|secret key|api key|2fa|one-time code|verification code)\b\s*[:=]?"#,
        #"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,7}\b"#,                       // IBAN
        #"\b(19|20)?\d{6}[-+]\d{4}\b"#,                                    // Swedish personnummer
        #"\b\d{3}-\d{2}-\d{4}\b"#,                                         // US SSN
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    static func check(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        if patterns.contains(where: { $0.firstMatch(in: text, range: range) != nil }) { return true }
        return containsCardNumber(text)
    }

    /// 13–19 digit runs that pass the Luhn check.
    static func containsCardNumber(_ text: String) -> Bool {
        let rx = try! NSRegularExpression(pattern: #"\b(?:\d[ -]?){13,19}\b"#)
        for m in rx.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            let digits = text[r].compactMap(\.wholeNumberValue)
            guard (13...19).contains(digits.count) else { continue }
            var sum = 0
            for (i, d) in digits.reversed().enumerated() {
                if i % 2 == 1 { let x = d * 2; sum += x > 9 ? x - 9 : x } else { sum += d }
            }
            if sum % 10 == 0 && Set(digits).count > 2 { return true }
        }
        return false
    }
}

// MARK: - Language


enum Language {
    static func detect(_ text: String) -> String? {
        guard text.count > 60 else { return nil }
        let r = NLLanguageRecognizer()
        r.processString(String(text.prefix(2000)))
        guard let (lang, p) = r.languageHypotheses(withMaximum: 1).first, p > 0.75 else { return nil }
        // English is the default; only tag the interesting ones.
        if lang == .english { return nil }
        return Locale(identifier: "en").localizedString(forLanguageCode: lang.rawValue)?.lowercased()
    }
}
