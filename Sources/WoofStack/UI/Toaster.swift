import AppKit
import SwiftUI

/// The little card that slides in at the top right when the hound fetches a fresh
/// screenshot: what it's called now, what kind it is, and a one-click copy.
@MainActor
final class Toaster {
    static let shared = Toaster()

    enum Message {
        case fetched(FetchEvent)
        case tidied(Int)
        case copied(String)
        /// A color picked from the screen, as `#RRGGBB` (already on the clipboard).
        case color(String)
    }

    private var panel: NSPanel?
    var panelForTesting: NSPanel? { panel }
    private var hideWork: DispatchWorkItem?
    private var hovering = false

    func show(_ m: Message) {
        if case .fetched = m, !Prefs.defaults.bool(forKey: Prefs.Key.toast) { return }
        if case .fetched = m, Prefs.defaults.bool(forKey: Prefs.Key.sound) { NSSound(named: "Pop")?.play() }
        let view = ToastView(message: m,
                             onHover: { [weak self] h in self?.hovering = h; if !h { self?.scheduleHide(2) } },
                             close: { [weak self] in self?.hide() })
        // The panel is sized here, to the content's natural size. As the panel's content
        // view, SwiftUI would resize the window itself, down towards the content's
        // minimum size, and the text got cut off. Inside a plain view it can't.
        let host = NSHostingView(rootView: view)
        host.sizingOptions = [.intrinsicContentSize]
        let fit = NSHostingController(rootView: view).sizeThatFits(in: NSSize(width: 10_000, height: 10_000))
        let size = NSSize(width: fit.width.rounded(.up) + 1, height: fit.height.rounded(.up))   // +1: text measures a half point short
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        let panel = self.panel ?? makePanel()
        panel.contentView = container
        panel.setContentSize(size)
        position(panel)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            let end = panel.frame
            panel.setFrame(end.offsetBy(dx: 30, dy: 0), display: false)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.32
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.1)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(end, display: true)
            }
        }
        self.panel = panel
        scheduleHide(4.5)
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .statusBar
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.hidesOnDeactivate = false
        return p
    }

    private func position(_ p: NSPanel) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let v = screen.visibleFrame
        // The card sits ToastView.margin in from the panel's edges; keep it 28 pt from the
        // screen's right edge and 24 pt below the menu bar.
        p.setFrameOrigin(NSPoint(x: v.maxX - p.frame.width - (28 - ToastView.margin),
                                 y: v.maxY - p.frame.height - (24 - ToastView.margin)))
    }

    private func scheduleHide(_ after: Double) {
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in if self?.hovering == false { self?.hide() } }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: w)
    }

    func hide() {
        guard let p = panel, p.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            p.animator().alphaValue = 0
            p.animator().setFrame(p.frame.offsetBy(dx: 24, dy: 0), display: true)
        }, completionHandler: { p.orderOut(nil) })
    }
}

struct ToastView: View {
    /// Clear space around the card for its shadow (radius 14, 6 pt down) to fade out in.
    static let margin: CGFloat = 28
    let message: Toaster.Message
    let onHover: (Bool) -> Void
    let close: () -> Void
    @State private var copied = false

    var body: some View {
        HStack(spacing: 12) {
            switch message {
            case .fetched(let e):
                ThumbImage(shot: e.shot)
                    .frame(width: 64, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.15)))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        GlitchText(text: copied ? "Copied!" : "Fetched!", size: 14, weight: .heavy, offset: 0.8)
                        KindChip(kind: e.shot.category, compact: true)
                    }
                    Text(e.shot.fileName)
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 230, alignment: .leading)
                }
                VStack(spacing: 4) {
                    Button("Show") {
                        AppDelegate.shared?.showMain(select: e.shot.id); close()
                    }
                    .buttonStyle(SoftButtonStyle(compact: true))
                    Button(copied ? "Copied" : "Copy") {
                        AppModel.shared.copyImages([e.shot])
                        withAnimation(.snappy) { copied = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { close() }
                    }
                    .buttonStyle(SoftButtonStyle(prominent: true, compact: true))
                    .help("Copy the screenshot, ready to paste")
                }
                .controlSize(.small)
            case .tidied(let n):
                HoundGlyph(size: 34, mood: .happy)
                VStack(alignment: .leading, spacing: 2) {
                    GlitchText(text: "OK, nice!", size: 14, weight: .heavy, offset: 0.8)
                    Text("Tidied \(n) screenshot\(n == 1 ? "" : "s"). ⌘Z to undo.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                }
            case .copied(let what):
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Brand.lime, Brand.night)
                Text(what).font(.system(size: 12, weight: .semibold)).fixedSize()
            case .color(let hex):
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(nsColor: ToastView.nsColor(hex)))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5))
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(hex).font(.system(size: 13, weight: .semibold, design: .monospaced)).textSelection(.enabled).fixedSize()
                    Text("Copied, ready to paste").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                }
            }
        }
        .padding(12)
        .glass(corner: 16, material: .hudWindow)
        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
        .padding(Self.margin)
        .onHover(perform: onHover)
    }

    static func nsColor(_ hex: String) -> NSColor {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
