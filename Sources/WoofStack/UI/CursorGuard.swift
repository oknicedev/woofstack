import AppKit
import ObjectiveC

/// While anything scrolls, AppKit recomputes tracking regions every frame and calls
/// `NSCursor.set` again, even when the cursor hasn't changed. Each call re-registers
/// the cursor image with the window server, and with Accessibility pointer settings
/// (size, colour) it also re-renders it, blur included. That alone cost more than half
/// of each frame in the sidebar, grid and inspector.
///
/// So: during a scroll (scroll events in the last 0.4 s), cursor changes are held and
/// the latest one is applied the moment scrolling stops. A cursor flickering between
/// arrow and I-beam as text fields slide past was never useful anyway. Outside
/// scrolling nothing changes, so the cursor is always right between windows and apps.
enum CursorGuard {
    nonisolated(unsafe) static var lastScroll: CFTimeInterval = 0
    nonisolated(unsafe) private static var installed = false
    nonisolated(unsafe) static var pending: NSCursor?
    nonisolated(unsafe) private static var flushScheduled = false

    /// Applies the cursor that was asked for during the scroll, once it has settled.
    static func scheduleFlush() {
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) {
            flushScheduled = false
            if scrolling { scheduleFlush(); return }
            if let c = pending { pending = nil; if NSCursor.current !== c { c.sh_guardedSet() } }
        }
    }

    @MainActor static func install() {
        guard !installed else { return }
        installed = true
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            lastScroll = CACurrentMediaTime(); return e
        }
        guard let original = class_getInstanceMethod(NSCursor.self, #selector(NSCursor.set)),
              let replacement = class_getInstanceMethod(NSCursor.self, #selector(NSCursor.sh_guardedSet)) else { return }
        method_exchangeImplementations(original, replacement)
    }

    static var scrolling: Bool { CACurrentMediaTime() - lastScroll < 0.4 }
}

extension NSCursor {
    @objc func sh_guardedSet() {
        if CursorGuard.scrolling {
            if NSCursor.current !== self { CursorGuard.pending = self; CursorGuard.scheduleFlush() }
            return
        }
        CursorGuard.pending = nil
        sh_guardedSet()   // swapped: calls the original -set
    }
}
