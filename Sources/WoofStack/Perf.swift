import AppKit
import Foundation
import QuartzCore
import os

/// Debug hooks for measuring WoofStack.
///
/// Turn on with `--perf`, `WOOFSTACK_PERF=1`, or `defaults write dev.oknice.woofstack debugPerf -bool YES`.
/// When on:
///   • every `Perf.measure` / `Perf.begin…end` is timed and summarised every 2 s
///     (count, avg, p95-ish max) to stderr and ~/Library/Logs/WoofStack/perf.log
///   • `Perf.tick("View.body")` counts how often a view body runs
///   • a watchdog reports every main-thread stall over 50 ms
/// Signposts are always emitted (category "perf"), so Instruments → Points of Interest
/// shows them even when logging is off.
enum Perf {
    static let enabled: Bool = {
        let env = ProcessInfo.processInfo.environment["WOOFSTACK_PERF"] == "1"
        return env || CommandLine.arguments.contains("--perf") || UserDefaults.standard.bool(forKey: "debugPerf")
    }()

    private static let signposter = OSSignposter(subsystem: "dev.oknice.woofstack", category: "perf")
    private static let lock = NSLock()
    private static var stats: [String: (count: Int, total: Double, max: Double)] = [:]
    private static var ticks: [String: Int] = [:]
    private static var started = false

    @discardableResult
    static func measure<T>(_ name: StaticString, _ work: () throws -> T) rethrows -> T {
        let state = signposter.beginInterval(name)
        let t0 = DispatchTime.now().uptimeNanoseconds
        defer {
            signposter.endInterval(name, state)
            if enabled { record("\(name)", Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6) }
        }
        return try work()
    }

    static func record(_ name: String, _ ms: Double) {
        guard enabled else { return }
        lock.lock()
        var s = stats[name] ?? (0, 0, 0)
        s.count += 1; s.total += ms; s.max = max(s.max, ms)
        stats[name] = s
        lock.unlock()
    }

    static func tick(_ name: String) {
        guard enabled else { return }
        lock.lock(); ticks[name, default: 0] += 1; lock.unlock()
    }

    static func log(_ message: String) {
        guard enabled else { return }
        let line = "[perf \(String(format: "%.3f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)))] \(message)\n"
        FileHandle.standardError.write(line.data(using: .utf8)!)
        logFile?.write(line.data(using: .utf8)!)
    }

    private static let logFile: FileHandle? = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WoofStack")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("perf.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try? FileHandle(forWritingTo: url)
    }()

    /// Starts the periodic summary and the main-thread watchdog.
    static func start() {
        guard enabled, !started else { return }
        started = true
        log("perf logging on → ~/Library/Logs/WoofStack/perf.log")
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in flush() }
        startWatchdog()
    }

    static func flush() {
        lock.lock()
        let s = stats, t = ticks
        stats = [:]; ticks = [:]
        lock.unlock()
        guard !s.isEmpty || !t.isEmpty else { return }
        var parts: [String] = []
        for (k, v) in s.sorted(by: { $0.value.total > $1.value.total }) {
            parts.append(String(format: "%@ ×%d avg %.1fms max %.1fms Σ%.0fms", k, v.count, v.total / Double(v.count), v.max, v.total))
        }
        for (k, v) in t.sorted(by: { $0.value > $1.value }) { parts.append("\(k) ×\(v)") }
        log(parts.joined(separator: " | "))
    }

    // MARK: Scroll FPS

    private static var scrollLink: CADisplayLink?
    private static var lastScroll: CFTimeInterval = 0
    private static var frameTimes: [CFTimeInterval] = []
    private static let frameTarget = FrameTarget()

    /// Call on every scroll (bounds change). While scrolling, a display link timestamps
    /// each frame the main thread delivers; when scrolling stops we log fps, dropped
    /// frames (gaps over 1.5× the refresh interval) and the worst gap.
    @MainActor static func scrolled() {
        guard enabled else { return }
        lastScroll = CACurrentMediaTime()
        if scrollLink == nil, let screen = NSScreen.main {
            frameTimes = []
            let link = screen.displayLink(target: frameTarget, selector: #selector(FrameTarget.frame(_:)))
            let maxFPS = Float(screen.maximumFramesPerSecond)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: maxFPS / 2, maximum: maxFPS, preferred: maxFPS)
            link.add(to: .main, forMode: .common)
            scrollLink = link
        }
    }

    @MainActor fileprivate static func frame(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        frameTimes.append(now)
        guard now - lastScroll > 0.25 else { return }
        link.invalidate(); scrollLink = nil
        let times = frameTimes.filter { $0 <= lastScroll + 0.02 }
        guard times.count > 4 else { return }
        let refresh = 1.0 / Double(NSScreen.main?.maximumFramesPerSecond ?? 60)
        var dropped = 0, worst = 0.0
        for i in 1..<times.count {
            let gap = times[i] - times[i - 1]
            worst = max(worst, gap)
            if gap > refresh * 1.5 { dropped += Int((gap / refresh).rounded()) - 1 }
        }
        let span = times.last! - times.first!
        log(String(format: "🖱 scroll %.1fs: %.0f fps (display %.0f), %d dropped frames, worst gap %.0f ms",
                   span, Double(times.count - 1) / max(span, 0.001), 1 / refresh, dropped, worst * 1000))
    }

    /// Pings the main thread every 25 ms from a background thread; reports stalls.
    private static func startWatchdog() {
        let thread = Thread {
            while true {
                let sent = DispatchTime.now().uptimeNanoseconds
                let sem = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { sem.signal() }
                if sem.wait(timeout: .now() + 0.05) == .timedOut {
                    sem.wait()
                    let ms = Double(DispatchTime.now().uptimeNanoseconds - sent) / 1e6
                    log(String(format: "⚠️ main thread stalled %.0f ms", ms))
                }
                Thread.sleep(forTimeInterval: 0.025)
            }
        }
        thread.name = "WoofStack watchdog"
        thread.qualityOfService = .utility
        thread.start()
    }
}

private final class FrameTarget: NSObject {
    @MainActor @objc func frame(_ link: CADisplayLink) { Perf.frame(link) }
}
