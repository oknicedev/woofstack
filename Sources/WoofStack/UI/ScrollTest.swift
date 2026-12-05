import AppKit
import QuartzCore

/// Debug hook: scrolls the grid by itself at a steady speed, frame by frame, and logs
/// fps plus how busy the main thread was. Tells main-thread cost apart from render cost.
///
///   WoofStack --perf --scrolltest [grid|sidebar|inspector]   runs once, 3 s after launch
///   swift scripts/scrolltest.swift [grid|sidebar|inspector]  asks a running --perf instance
///
/// The pointer is parked over the scrolled column (real scrolls happen under it, and
/// cursor updates matter), then put back.
@MainActor
enum ScrollTest {
    static let notification = Notification.Name("dev.oknice.woofstack.perf.scrolltest")
    weak static var scrollView: NSScrollView?

    private static var link: CADisplayLink?
    private static var target = Target()
    private static var start: CFTimeInterval = 0
    private static var last: CFTimeInterval = 0
    private static var direction: CGFloat = 1
    private static var gaps: [Double] = []
    private static var cpuStart: Double = 0
    private static let duration: CFTimeInterval = 6
    private static let speed: CGFloat = 1800      // points per second

    static func install() {
        guard Perf.enabled else { return }
        DistributedNotificationCenter.default().addObserver(forName: notification, object: nil, queue: .main) { note in
            let target = (note.userInfo?["target"] as? String) ?? (note.object as? String) ?? "grid"
            MainActor.assumeIsolated { run(target) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--scrolltest") {
            let next = CommandLine.arguments.dropFirst(i + 1).first ?? "grid"
            let target = ["grid", "sidebar", "inspector"].contains(next) ? next : "grid"
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { run(target) }
        }
    }

    private weak static var active: NSScrollView?
    private static var label = "grid"
    private static var savedMouse: CGPoint?
    private static var retried = false
    private static var savedFrame: NSRect?

    private static func restoreWindow() {
        if let f = savedFrame { scrollView?.window?.setFrame(f, display: true); savedFrame = nil }
    }

    /// grid, sidebar (leftmost scroll view) or inspector (rightmost).
    static func run(_ target: String = "grid") {
        guard link == nil, let grid = scrollView, let window = grid.window else { Perf.log("scrolltest: no window"); return }
        if target == "inspector", !retried, AppModel.shared.selection.count != 1 || (AppModel.shared.focused?.text.count ?? 0) < 1500,
           let first = AppModel.shared.results.prefix(400).max(by: { $0.text.count < $1.text.count }) {
            AppModel.shared.selection = [first.id]; AppModel.shared.anchor = first.id
            AppModel.shared.showInspector = true
            retried = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { run(target); retried = false }   // let it render
            return
        }
        var all: [NSScrollView] = []
        func walk(_ v: NSView) { if let s = v as? NSScrollView, s.frame.height > 150, s.frame.width > 120 { all.append(s) }; v.subviews.forEach(walk) }
        walk(window.contentView!.superview ?? window.contentView!)
        let byX = all.sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        let sv: NSScrollView?
        switch target {
        case "sidebar": sv = byX.first { $0 !== grid }
        case "inspector":
            let gx = grid.convert(grid.bounds, to: nil).maxX
            sv = byX.filter { $0 !== grid && $0.convert($0.bounds, to: nil).minX >= gx - 1 }
                .max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
        default: sv = grid
        }
        guard let sv, let screen = window.screen ?? NSScreen.main else { Perf.log("scrolltest: no \(target) scroll view"); return }
        active = sv; label = target
        // Real scrolling happens under the pointer, and that matters (cursor updates).
        savedMouse = CGEvent(source: nil)?.location
        let r = sv.convert(sv.bounds, to: nil)
        let onScreen = window.convertToScreen(r)
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        CGWarpMouseCursorPosition(CGPoint(x: onScreen.midX, y: mainH - onScreen.midY))
        let room = (sv.documentView?.frame.height ?? 0) - sv.contentView.bounds.height
        if room < 50 {
            // Short content (the inspector on a tall window): shrink the window so it scrolls.
            if savedFrame == nil, target != "grid" {
                savedFrame = window.frame
                var f = window.frame; let cut = min(f.height - 320, 50 - room + 250)
                f.origin.y += cut; f.size.height -= cut
                window.setFrame(f, display: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { run(target) }
                return
            }
            Perf.log("scrolltest: \(target) has nothing to scroll (\(Int(room)) pt)"); restoreWindow(); return
        }
        sv.window?.makeKeyAndOrderFront(nil)
        let l = screen.displayLink(target: Self.target, selector: #selector(Target.frame(_:)))
        let fps = Float(screen.maximumFramesPerSecond)
        l.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
        l.add(to: .main, forMode: .common)
        link = l
        start = CACurrentMediaTime(); last = start; gaps = []; direction = 1
        cpuStart = threadCPU()
        Perf.log("scrolltest \(label): start (\(Int(speed)) pt/s for \(Int(duration)) s)")
    }

    fileprivate static func frame(_ l: CADisplayLink) {
        guard let sv = active, let doc = sv.documentView else { stop(); return }
        let now = CACurrentMediaTime()
        CursorGuard.lastScroll = now
        let dt = now - last
        if last != start { gaps.append(dt) }
        last = now
        let clip = sv.contentView
        let maxY = max(0, doc.frame.height - clip.bounds.height)
        let v = label == "grid" ? speed : 700
        var y = clip.bounds.origin.y + direction * v * CGFloat(dt)
        if y >= maxY { y = maxY; direction = -1 } else if y <= 0 { y = 0; direction = 1 }
        clip.scroll(to: NSPoint(x: 0, y: y))
        sv.reflectScrolledClipView(clip)
        if now - start > duration { stop() }
    }

    private static func stop() {
        link?.invalidate(); link = nil
        if let p = savedMouse { CGWarpMouseCursorPosition(p); savedMouse = nil }
        restoreWindow()
        guard gaps.count > 4, let screen = NSScreen.main else { return }
        let refresh = 1.0 / Double(screen.maximumFramesPerSecond)
        let total = gaps.reduce(0, +)
        let fps = Double(gaps.count) / total
        let dropped = gaps.reduce(0) { $0 + max(0, Int(($1 / refresh).rounded()) - 1) }
        let sorted = gaps.sorted()
        let p95 = sorted[Int(Double(sorted.count) * 0.95)] * 1000
        let busy = (threadCPU() - cpuStart) / total * 100
        Perf.log(String(format: "scrolltest \(label): %.0f fps (display %d) · %d dropped · p95 frame %.1f ms · worst %.1f ms · main thread busy %.0f%%",
                        fps, screen.maximumFramesPerSecond, dropped, p95, sorted.last! * 1000, busy))
    }

    /// CPU time used by the calling (main) thread, in seconds.
    private static func threadCPU() -> Double {
        var ts = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &ts)
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
    }

    final class Target: NSObject {
        @objc func frame(_ l: CADisplayLink) { MainActor.assumeIsolated { ScrollTest.frame(l) } }
    }
}
