import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A system-wide hotkey (Carbon, no permissions needed).
final class Hotkey {
    static let shared = Hotkey()
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var action: (() -> Void)?

    func register(_ choice: HotkeyChoice) {
        unregister()
        let combo: (UInt32, UInt32)?
        switch choice {
        case .shiftCmd2: combo = (UInt32(kVK_ANSI_2), UInt32(cmdKey | shiftKey))
        case .ctrlOptS: combo = (UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey))
        case .optCmdS: combo = (UInt32(kVK_ANSI_S), UInt32(cmdKey | optionKey))
        case .off: combo = nil
        }
        guard let (key, mods) = combo else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { Hotkey.shared.action?() }
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x534E4150), id: 1)   // 'SNAP'
        RegisterEventHotKey(key, mods, id, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil; handler = nil
    }
}

/// ⇧⌘2 from anywhere: a Spotlight-style finder for your screenshots. Type, pick,
/// Return copies it, ready to paste into whatever you were doing.
@MainActor
final class QuickFindController: NSObject, NSWindowDelegate {
    static let shared = QuickFindController()
    private var panel: QuickPanel?

    func toggle() {
        if let p = panel, p.isVisible { close(); return }
        show()
    }

    func show() {
        let p = panel ?? makePanel()
        p.contentView = NSHostingView(rootView: QuickFindView(close: { [weak self] in self?.close() })
            .environmentObject(Library.shared))
        guard let screen = NSScreen.main else { return }
        let size = NSSize(width: 760, height: 520)
        let f = screen.visibleFrame
        p.setFrame(NSRect(x: f.midX - size.width / 2, y: f.minY + f.height * 0.62 - size.height / 2, width: size.width, height: size.height), display: true)
        p.alphaValue = 0
        panel = p
        // A non-activating panel (like Spotlight) takes keystrokes straight away, without
        // waiting for WoofStack to come forward, and the app you were in stays active.
        p.makeKeyAndOrderFront(nil)
        focusSearchField()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.16; p.animator().alphaValue = 1 }
    }

    /// Puts the cursor in the search field. SwiftUI's own focus request runs before the
    /// panel is key and gets lost, so this is done again once the panel is key.
    func focusSearchField() {
        guard let p = panel, let content = p.contentView else { return }
        func field(in v: NSView) -> NSTextField? {
            if let f = v as? NSTextField, f.isEditable { return f }
            for sub in v.subviews { if let f = field(in: sub) { return f } }
            return nil
        }
        content.layoutSubtreeIfNeeded()
        if let f = field(in: content), f.currentEditor() == nil { p.makeFirstResponder(f) }
    }

    var isSearchFieldFocused: Bool {
        guard let p = panel, let tv = p.firstResponder as? NSTextView else { return false }
        return tv.delegate is NSTextField && p.isKeyWindow
    }

    func close() {
        guard let p = panel else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; p.animator().alphaValue = 0 }, completionHandler: {
            p.orderOut(nil)
        })
    }

    private func makePanel() -> QuickPanel {
        let p = QuickPanel(contentRect: .zero, styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = false
        p.level = .floating
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isMovable = false                     // dragging is for screenshots, not the panel
        p.isMovableByWindowBackground = false
        p.delegate = self
        return p
    }

    nonisolated func windowDidBecomeKey(_ notification: Notification) {
        Task { @MainActor in self.focusSearchField() }
    }

    nonisolated func windowDidResignKey(_ notification: Notification) {
        Task { @MainActor in self.close() }
    }
}

final class QuickPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

struct QuickFindView: View {
    let close: () -> Void
    @EnvironmentObject var library: Library
    @State private var text = ""
    @State private var index = 0
    @State private var results: [Shot] = []
    @State private var matches = 0
    @State private var searching = false
    @State private var generation = 0
    @State private var hovered: Int64?
    @FocusState private var focus: Bool

    private static let limit = 60

    var body: some View {
        let terms = Query.parse(text).highlightTerms
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                HoundGlyph(size: 30, mood: searching ? .sniffing : .idle)
                TextField("Fetch a screenshot…", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .medium))
                    .focused($focus)
                    .onSubmit { copy() }
                    .onChange(of: text) { _, t in search(t) }
                Text(status).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            Divider()
            if results.isEmpty && !text.isEmpty && !searching {
                VStack(spacing: 8) {
                    HoundGlyph(size: 48)
                    Text("Nothing sniffed out for “\(text)”").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { i, s in
                                VStack(spacing: 5) {
                                    ThumbImage(shot: s)
                                        .overlay(HighlightOverlay(boxes: s.boxes, terms: terms))
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                        .frame(height: 96)
                                    Text(s.displayTitle).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                }
                                .padding(7)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(i == index ? Brand.cobalt.opacity(0.22) : hovered == s.id ? Color.primary.opacity(0.08) : .clear))
                                .onHover { inside in if inside { hovered = s.id } else if hovered == s.id { hovered = nil } }
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(i == index ? Brand.cobalt : .clear, lineWidth: 2))
                                .id(s.id)
                                .onTapGesture { index = i; copy() }
                                .onDrag { NSItemProvider(object: s.url as NSURL) }
                            }
                        }
                        .padding(14)
                    }
                    .onChange(of: index) { _, i in
                        if let id = results[safe: i]?.id { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) } }
                    }
                }
            }
            Divider()
            HStack(spacing: 14) {
                hint("⏎", "copy"); hint("⌘⏎", "show in Finder"); hint("⌥⏎", "copy text"); hint("drag", "use anywhere")
                Spacer()
                Text("app:  kind:  last week  #tag").font(.caption2).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .glass(corner: 18, material: .hudWindow)
        .onAppear { focus = true; search("") }
        .onKeyPress(.escape) { close(); return .handled }
        .onKeyPress(.leftArrow) { index = max(0, index - 1); return .handled }
        .onKeyPress(.rightArrow) { index = min(max(0, results.count - 1), index + 1); return .handled }
        .onKeyPress(.upArrow) { index = max(0, index - 4); return .handled }
        .onKeyPress(.downArrow) { index = min(max(0, results.count - 1), index + 4); return .handled }
        .onKeyPress(.return) {
            let mods = NSEvent.modifierFlags
            guard let shot = results[safe: index] else { return .handled }
            if mods.contains(.command) { AppModel.shared.reveal([shot]); close(); return .handled }
            if mods.contains(.option) {
                AppModel.shared.copyText([shot]); Toaster.shared.show(.copied("Text copied")); close(); return .handled
            }
            copy(); return .handled
        }
    }

    private var status: String {
        if text.isEmpty { return "Latest of \(library.shots.count.formatted())" }
        if searching && results.isEmpty { return "Sniffing…" }
        return matches > results.count ? "Top \(results.count) of \(matches.formatted())" : "\(matches.formatted()) found"
    }

    private func hint(_ key: String, _ what: String) -> some View {
        HStack(spacing: 4) {
            Text(key).font(.caption2.weight(.semibold)).padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
            Text(what).font(.caption2).foregroundStyle(.secondary)
        }
    }

    /// Searches every screenshot on each keystroke, off the main thread. A newer
    /// keystroke makes older results irrelevant, so stale searches are dropped.
    private func search(_ t: String) {
        generation += 1
        let gen = generation
        let all = library.shots
        let q = Query.parse(t)
        searching = true
        DispatchQueue.global(qos: .userInteractive).async {
            let found: [Shot], count: Int
            if q.isEmpty {
                found = Array(all.prefix(Self.limit)); count = all.count
            } else {
                let scored = all.compactMap { s in q.score(s).map { (s, $0) } }
                count = scored.count
                found = scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.created > $1.0.created }.prefix(Self.limit).map(\.0)
            }
            DispatchQueue.main.async {
                guard gen == generation else { return }
                results = found; matches = count; index = 0; searching = false
            }
        }
    }

    private func copy() {
        guard let shot = results[safe: index] else { return }
        AppModel.shared.copyImages([shot])
        Toaster.shared.show(.copied("Copied — paste it anywhere"))
        close()
    }
}
