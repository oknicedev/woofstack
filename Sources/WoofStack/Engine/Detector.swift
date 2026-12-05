import Foundation

/// Decides whether a file is a screenshot. Layered: the system's own marker first,
/// then names in every macOS language and popular capture tools, then pixel clues.
enum Detector {
    enum Strictness: String, CaseIterable, Identifiable {
        case strict, smart, everything
        var id: String { rawValue }
        var title: String {
            switch self {
            case .strict: return "Only certain screenshots"
            case .smart: return "Smart (recommended)"
            case .everything: return "Every image in watched folders"
            }
        }
        var blurb: String {
            switch self {
            case .strict: return "Files macOS marked as screenshots, or named like one."
            case .smart: return "Also catches iPhone screenshots, CleanShot, Shottr and screen-sized images without camera data."
            case .everything: return "Treats any PNG, JPEG, HEIC, WebP or TIFF in your watched folders as a screenshot."
            }
        }
    }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "webp", "gif", "bmp"]

    /// Default screenshot names across macOS languages, plus third-party tools.
    private static let namePattern = try! NSRegularExpression(pattern: """
    ^(screen ?shot|screen ?capture|bildschirmfoto|skärmavbild|skjermbilde|skærmbillede|näyttökuva|skjámynd|\
    capture d.écran|captura de pantalla|captura de ecrã|captura de tela|schermata|istantanea|schermafbeelding|\
    zrzut ekranu|snímek obrazovky|snímka obrazovky|képernyőkép|captură de ecran|ekran resmi|στιγμιότυπο|\
    снимок экрана|знімок екрана|צילום מסך|لقطة شاشة|스크린샷|スクリーンショット|截屏|屏幕快照|截圖|螢幕截圖|螢幕快照|\
    ảnh chụp màn hình|ภาพหน้าจอ|tangkapan layar|cleanshot|shottr|scr-\\d|xnapper|snagit|snip|screencast|\
    simulator screen ?shot|img_\\d{4}.*screenshot|screenshot_\\d)
    """, options: [.caseInsensitive])

    static func looksLikeScreenshotName(_ name: String) -> Bool {
        namePattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    /// macOS tags its own screenshots with this extended attribute.
    static func hasScreenCaptureMarker(_ url: URL) -> Bool {
        let name = "com.apple.metadata:kMDItemIsScreenCapture"
        return getxattr(url.path, name, nil, 0, 0, 0) > 0
    }

    /// Was this captured on this Mac (so the app in front at that moment is where it was
    /// taken)? iPhone screenshots that arrive by AirDrop, Photos or Image Capture look
    /// brand new, but whatever is in front on the Mac has nothing to do with them.
    /// `originalName` is the name it arrived with (WoofStack's own renames don't count).
    static func takenOnThisMac(_ url: URL, originalName: String, width: Int, height: Int) -> Bool {
        let name = originalName.lowercased()
        if name.contains("simulator") { return true }          // Xcode's Simulator: phone-sized, but on the Mac
        if Devices.isPhoneScreen(width, height) { return false }
        return hasScreenCaptureMarker(url) || looksLikeScreenshotName(name)
    }

    /// "Screenshot 2026-12-05 at 14.32.10" → that moment. File dates change when files
    /// are copied; the name doesn't.
    static func dateFromName(_ name: String) -> Date? {
        let rx = try! NSRegularExpression(pattern: #"(20\d{2})[-_.]?(\d{2})[-_.]?(\d{2})(?:\D{1,6}(\d{1,2})[.:_-]?(\d{2})[.:_-]?(\d{2})?(?:\s?([AaPp])\.?[Mm])?)?"#)
        guard let m = rx.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) else { return nil }
        func g(_ i: Int) -> Int? { Range(m.range(at: i), in: name).flatMap { Int(name[$0]) } }
        guard let y = g(1), let mo = g(2), let d = g(3), (1...12).contains(mo), (1...31).contains(d) else { return nil }
        var c = DateComponents(year: y, month: mo, day: d, hour: g(4) ?? 0, minute: g(5) ?? 0, second: g(6) ?? 0)
        if let r = Range(m.range(at: 7), in: name), let h = c.hour {
            let pm = name[r].lowercased() == "p"
            c.hour = pm ? (h % 12) + 12 : h % 12
        }
        guard (c.hour ?? 0) < 24, (c.minute ?? 0) < 60 else { return nil }
        return Calendar.current.date(from: c)
    }

    static func isImage(_ url: URL) -> Bool { imageExtensions.contains(url.pathExtension.lowercased()) }

    static func isScreenshot(_ url: URL, strictness: Strictness) -> Bool {
        guard isImage(url) else { return false }
        let name = url.lastPathComponent
        if name.hasPrefix(".") { return false }
        if hasScreenCaptureMarker(url) || looksLikeScreenshotName(name) { return true }
        if strictness == .strict { return false }
        if strictness == .everything { return true }
        // Smart: screen-shaped and not from a camera.
        let ext = url.pathExtension.lowercased()
        guard ["png", "jpg", "jpeg", "heic", "webp"].contains(ext),
              let info = Analyzer.quickInfo(url) else { return false }
        if Analyzer.hasCameraMetadata(url) { return false }
        if Devices.isPhoneScreen(info.width, info.height) && ext == "png" { return true }
        if Devices.isMacScreen(info.width, info.height) { return true }
        return false
    }

    /// Where macOS saves new screenshots (`defaults read com.apple.screencapture location`).
    static var systemScreenshotFolder: URL {
        if let loc = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !loc.isEmpty {
            let path = (loc as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue { return URL(fileURLWithPath: path) }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    }

    /// Points macOS at a new screenshot folder, the same way the Screenshot app does.
    static func setSystemScreenshotFolder(_ url: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        p.arguments = ["write", "com.apple.screencapture", "location", url.path]
        try? p.run(); p.waitUntilExit()
        let k = Process()
        k.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        k.arguments = ["SystemUIServer"]
        try? k.run(); k.waitUntilExit()
    }
}
