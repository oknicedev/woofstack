import AppKit
import SwiftUI

/// Debug hook: clicks, double-clicks and right-clicks the first visible grid cell with
/// synthesized events sent through the window (so the real hit-testing path runs),
/// and logs who received them.
///
///   swift scripts/clicktest.swift     asks a running --perf instance
@MainActor
enum ClickTest {
    static let notification = Notification.Name("dev.oknice.woofstack.perf.clicktest")
    static var log: [String] = []

    static func install() {
        guard Perf.enabled else { return }
        DistributedNotificationCenter.default().addObserver(forName: notification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { switch note.object as? String {
                case "snapshot": snapshot()
                case "glyphs": glyphs()
                case "controls": controls()
                case "panes": panes()
                case "about": about()
                case "update": update()
                case "quickfind": quickFind()
                case "toast": toast()
                case "search": searchReset()
                case "previewclose": previewClose()
                case "toastwindow": toastWindow()
                case "trashundo": trashUndo()
                case "previewkeys": previewKeys()
                case "multitags": multiTags()
                case "sensitive": sensitiveMark()
                default: run()
                } }
        }
    }

    /// Writes the main window, as drawn, to ~/Library/Logs/WoofStack/window.png.
    static func snapshot() {
        guard let v = ScrollTest.scrollView?.window?.contentView?.superview ?? ScrollTest.scrollView?.window?.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WoofStack/window.png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        Perf.log("clicktest: snapshot → \(url.path)")
    }

    /// Renders the hound at its UI sizes, light and dark, plus the menu-bar icon,
    /// to ~/Library/Logs/WoofStack/glyphs.png.
    static func glyphs() {
        let row = { (scheme: ColorScheme) in
            HStack(alignment: .bottom, spacing: 18) {
                HoundGlyph(size: 96); HoundGlyph(size: 64, mood: .happy); HoundGlyph(size: 48); HoundGlyph(size: 30); HoundGlyph(size: 18)
                Image(nsImage: MenuBarIcon.image).renderingMode(.template).foregroundStyle(.primary)
                Image(nsImage: MenuBarIcon.image).renderingMode(.template).foregroundStyle(.primary).scaleEffect(3).frame(width: 66, height: 54)
            }
            .padding(20).background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.95))
            .environment(\.colorScheme, scheme)
        }
        let r = ImageRenderer(content: VStack(spacing: 0) { row(.light); row(.dark) })
        r.scale = 2
        guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WoofStack/glyphs.png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        Perf.log("clicktest: glyphs → \(url.path)")
    }

    /// Renders tag chips, the Add tag field and the button styles, light and dark,
    /// to ~/Library/Logs/WoofStack/controls.png (checks alignment; hover needs a pointer).
    static func controls() {
        let row = { (scheme: ColorScheme) in
            VStack(alignment: .leading, spacing: 14) {
                FlowLayout(spacing: 6) {
                    TagChip(text: "invoices", style: .user(.none), remove: {})
                    TagChip(text: "client", style: .user(.blue), remove: {})
                    TagChip(text: "ShrinkTank", style: .auto, remove: {})
                    TagChip(text: "selection", style: .auto, remove: {})
                    TagChip(text: "design", style: .learned(.none), remove: {})
                    AddTagField(completer: TagCompleter(), submit: { _ in })
                }
                HStack(spacing: 6) { TagChip(text: "bugs", style: .suggestion); TagChip(text: "ui", style: .suggestion) }
                let comp: TagCompleter = {
                    let c = TagCompleter()
                    c.text = String(Library.shared.stats.byTag.first?.0.prefix(2) ?? "in")
                    c.focused = true
                    return c
                }()
                TagCompletionList(completer: comp) { _ in }.frame(width: 260)
                    .environmentObject(Library.shared)
                LookalikeReviewBar(tag: "invoices", ids: Array(AppModel.shared.results.prefix(14).map(\.id)))
                    .environmentObject(Library.shared).environmentObject(AppModel.shared)
                HStack {
                    Button {} label: { Label("Text", systemImage: "text.viewfinder") }.buttonStyle(SoftButtonStyle(selected: true))
                    Button {} label: { Label("Copy", systemImage: "doc.on.doc") }.buttonStyle(SoftButtonStyle())
                    Button {} label: { Label("Open in Preview", systemImage: "pencil.tip.crop.circle") }.buttonStyle(SoftButtonStyle())
                    Button {} label: { Image(systemName: "xmark") }.buttonStyle(IconButtonStyle(size: 30))
                }
                HStack {
                    Button("Tag them all") {}.buttonStyle(SoftButtonStyle(prominent: true, compact: true))
                    Button("Review") {}.buttonStyle(SoftButtonStyle(compact: true))
                    Button("Trash", role: .destructive) {}.buttonStyle(SoftButtonStyle(compact: true))
                    Button("Show in Finder") {}.buttonStyle(LinkTextStyle())
                }
            }
            .frame(width: 720, alignment: .leading)
            .padding(20).background(scheme == .dark ? Color(white: 0.14) : Color(white: 0.96))
            .environment(\.colorScheme, scheme)
        }
        let r = ImageRenderer(content: VStack(spacing: 0) { row(.light); row(.dark) })
        r.scale = 2
        guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WoofStack/controls.png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        Perf.log("clicktest: controls → \(url.path)")
    }

    /// Draws the real sidebar and inspector offscreen (for the shot with the most going
    /// on: tags, links, text), light and dark, to ~/Library/Logs/WoofStack/panes.png.
    static func panes() {
        let lib = Library.shared, model = AppModel.shared
        let pick = model.results.prefix(300).max { a, b in
            func score(_ s: Shot) -> Int { (s.tags.count + s.autoTags.count) * 3 + s.links.count * 4 + min(s.text.count, 400) / 100 }
            return score(a) < score(b)
        }
        if let pick { model.selection = [pick.id]; model.anchor = pick.id }
        if ProcessInfo.processInfo.environment["WS_MULTI"] != nil { model.selection = Set(model.results.prefix(4).map(\.id)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            func shot(_ v: some View, _ size: NSSize, _ dark: Bool) -> NSBitmapImageRep? {
                let host = NSHostingView(rootView: v.environmentObject(lib).environmentObject(model)
                    .frame(width: size.width, height: size.height)
                    .background(Color(nsColor: .windowBackgroundColor)))
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = NSRect(origin: .zero, size: size)
                let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                win.contentView = host
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
                host.cacheDisplay(in: host.bounds, to: rep)
                return rep
            }
            let size = NSSize(width: 300, height: 1150)
            let reps = [shot(Sidebar(), NSSize(width: 250, height: 1150), false), shot(Inspector(), size, false), shot(Inspector(), size, true)].compactMap { $0 }
            let total = NSSize(width: reps.reduce(0) { $0 + CGFloat($1.pixelsWide) / 2 } + 20, height: 1150)
            let img = NSImage(size: total, flipped: false) { _ in
                var x: CGFloat = 0
                for r in reps { let w = CGFloat(r.pixelsWide) / 2; r.draw(in: NSRect(x: x, y: 0, width: w, height: 1150)); x += w + 10 }
                return true
            }
            guard let tiff = img.tiffRepresentation, let out = NSBitmapImageRep(data: tiff) else { return }
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WoofStack/panes.png")
            try? out.representation(using: .png, properties: [:])?.write(to: url)
            Perf.log("clicktest: panes → \(url.path) (shot \(pick?.id ?? 0))")
        }
    }

    /// Draws Settings › About, light and dark, to ~/Library/Logs/WoofStack/about.png.
    static func about() {
        func draw(_ dark: Bool) -> NSBitmapImageRep? {
            let host = NSHostingView(rootView: AboutSettings().environmentObject(Library.shared)
                .frame(width: 580).background(Color(nsColor: .windowBackgroundColor)))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = NSRect(x: 0, y: 0, width: 580, height: 540)
            let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            win.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep
        }
        let reps = [draw(false), draw(true)].compactMap { $0 }
        let img = NSImage(size: NSSize(width: 1170, height: 540), flipped: false) { _ in
            for (i, r) in reps.enumerated() { r.draw(in: NSRect(x: CGFloat(i) * 590, y: 0, width: 580, height: 540)) }
            return true
        }
        guard let tiff = img.tiffRepresentation, let out = NSBitmapImageRep(data: tiff) else { return }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WoofStack/about.png")
        try? out.representation(using: .png, properties: [:])?.write(to: url)
        Perf.log("clicktest: about → \(url.path)")
    }

    /// Draws the "update available" banner (Settings), menu bar card and icon, light and
    /// dark, to ~/Library/Logs/WoofStack/update.png. Debug builds only.
    static func update() {
        #if DEBUG
        let fake = URL(string: "https://github.com/oknicedev/woofstack/releases")!
        Updater.shared.debugSetAvailable(AvailableUpdate(version: "1.1", notesURL: fake, archiveURL: fake, checksumURL: nil, archiveSize: nil))
        let size = NSSize(width: 960, height: 560)
        func draw(_ dark: Bool) -> NSBitmapImageRep? {
            let view = HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 12) {
                    MenuBarView().environmentObject(Library.shared)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
                    HStack(spacing: 14) {
                        Image(nsImage: MenuBarIcon.image).renderingMode(.template)
                        Image(nsImage: MenuBarIcon.withDot)
                        Image(nsImage: MenuBarIcon.withDot).scaleEffect(3).frame(width: 66, height: 54)
                    }
                }
                Form { UpdateBanner(); Section { UpdateStatusRow() } }
                    .formStyle(.grouped).frame(width: 580, height: 260)
                    .buttonStyle(SoftButtonStyle(compact: true))
            }
            .padding(16).frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color(nsColor: .underPageBackgroundColor))
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = NSRect(origin: .zero, size: size)
            let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            win.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep
        }
        let reps = [draw(false), draw(true)].compactMap { $0 }
        let img = NSImage(size: NSSize(width: size.width, height: size.height * 2 + 10), flipped: false) { _ in
            for (i, r) in reps.enumerated() { r.draw(in: NSRect(x: 0, y: CGFloat(1 - i) * (size.height + 10), width: size.width, height: size.height)) }
            return true
        }
        guard let tiff = img.tiffRepresentation, let out = NSBitmapImageRep(data: tiff) else { return }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WoofStack/update.png")
        try? out.representation(using: .png, properties: [:])?.write(to: url)
        Perf.log("clicktest: update → \(url.path)")
        Updater.shared.debugSetAvailable(nil)
        #endif
    }

    /// Opens Quick Find the way the hotkey does (WoofStack in the background) and logs
    /// whether the search field has the cursor and receives typed keys.
    static func quickFind() {
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        let activeBefore = NSApp.isActive
        QuickFindController.shared.show()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let qf = QuickFindController.shared
            let key = NSApp.keyWindow is QuickPanel
            var typed = "?"
            if let p = NSApp.windows.first(where: { $0 is QuickPanel }) {
                for ch in ["d", "o", "g"] {
                    for type in [NSEvent.EventType.keyDown, .keyUp] {
                        if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: p.windowNumber,
                                                    context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: 0) { p.sendEvent(e) }
                    }
                }
                typed = (p.firstResponder as? NSTextView)?.string ?? "nil"
            }
            Perf.log("clicktest: quickfind movable=\(NSApp.windows.first(where: { $0 is QuickPanel })?.isMovable ?? true) front-before=\(front) activeBefore=\(activeBefore) panelKey=\(key) fieldFocused=\(qf.isSearchFieldFocused) appActive=\(NSApp.isActive) typed=\(typed)")
            qf.close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                Perf.log("clicktest: quickfind after close: appActive=\(NSApp.isActive) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")
            }
        }
    }

    /// Trashes a test screenshot the way ⌘⌫ does, then undoes it the way ⌘Z does, and logs
    /// whether it came back with its id and tags. Only touches a file named WoofStack-trashtest*.
    static func trashUndo() {
        let lib = Library.shared, model = AppModel.shared
        guard let s = lib.shots.first(where: { $0.fileName.hasPrefix("WoofStack-trashtest") || $0.originalName.hasPrefix("WoofStack-trashtest") }) else {
            note("trashundo: no WoofStack-trashtest* screenshot in the library"); return
        }
        let path = s.path
        lib.addTag("trashtest", to: [s.id])
        model.selection = [s.id]
        model.trashSelection()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            let fm = FileManager.default
            note("trashundo: after trash — in library \(lib.shot(s.id) != nil), file at original \(fm.fileExists(atPath: path)), canUndo \(lib.canUndo)")
            lib.undoLast()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let back = lib.shot(s.id)
                note("trashundo: after undo — in library \(back != nil), shown \(lib.shots.contains { $0.id == s.id }), same path \(back?.path == path), file at original \(fm.fileExists(atPath: path)), tags \(back?.tags ?? [])")
            }
        }
    }

    /// Opens the preview with Space, sends real ← → ↑ ↓ key events, closes it, and logs
    /// which result is shown after each key, whether its full image was ready (no
    /// thumbnail stand-in), and the grid's width before, during and after (the inspector
    /// must not change size).
    static func previewKeys() {
        guard let scroll = ScrollTest.scrollView, let cv = scroll.documentView as? KeyCollectionView,
              let window = cv.window else { note("previewkeys: no grid"); return }
        let model = AppModel.shared
        func key(_ code: UInt16, _ scalar: Int) -> NSEvent {
            let c = String(UnicodeScalar(UInt16(scalar)).map(Character.init) ?? " ")
            return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: scalar == 32 ? [] : [.numericPad, .function],
                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                    characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!
        }
        let right = (UInt16(124), NSRightArrowFunctionKey), left = (UInt16(123), NSLeftArrowFunctionKey)
        let down = (UInt16(125), NSDownArrowFunctionKey), up = (UInt16(126), NSUpArrowFunctionKey)
        func where_() -> String {
            let i = model.previewID.flatMap { id in model.results.firstIndex { $0.id == id } }
            let ready = model.previewID.flatMap { Library.shared.shot($0) }.map { PreviewImages.shared.cached($0) != nil } ?? false
            return "index \(i.map(String.init) ?? "nil"), full image ready \(ready)"
        }
        guard let first = model.results.first else { return }
        model.selection = [first.id]; model.anchor = first.id
        window.makeFirstResponder(cv)
        note("previewkeys: grid width before \(scroll.frame.width)")
        window.sendEvent(key(49, 32))
        var steps: [(String, (UInt16, Int))] = []
        for _ in 0..<8 { steps.append(("→", right)) }
        steps += [("↓", down), ("↑", up), ("←", left), ("←", left), ("←", left)]
        var t = 1.0
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { note("previewkeys: open, grid width \(scroll.frame.width), \(where_())") }
        for (name, k) in steps {
            t += 0.4
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                window.sendEvent(key(k.0, k.1))
                note("previewkeys: \(name) → \(where_())")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.5) {
            window.sendEvent(key(49, 32))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                note("previewkeys: closed (previewID \(model.previewID.map(String.init) ?? "nil")), grid width after \(scroll.frame.width)")
            }
        }
    }

    /// Tags three shots with throwaway wstest-* tags (one on all, one on two), draws the
    /// multi-selection inspector to ~/Library/Logs/WoofStack/multitags.png, removes both
    /// tags the way the chips' ✕ does, and logs what's left. Leaves no wstest tags behind.
    static func multiTags() {
        let lib = Library.shared, model = AppModel.shared
        let shots = Array(model.results.prefix(3))
        guard shots.count == 3 else { note("multitags: need 3 shots"); return }
        let ids = shots.map(\.id)
        lib.addTag("wstest-common", to: ids)
        lib.addTag("wstest-part", to: Array(ids.prefix(2)))
        model.selection = Set(ids)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let host = NSHostingView(rootView: Inspector().environmentObject(lib).environmentObject(model)
                .frame(width: 300, height: 760).background(Color(nsColor: .windowBackgroundColor)))
            host.frame = NSRect(x: 0, y: 0, width: 300, height: 760)
            let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            win.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WoofStack/multitags.png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
            @MainActor func tags() -> String { ids.map { id in (lib.shot(id)?.tags ?? []).filter { $0.hasPrefix("wstest") }.description }.joined(separator: " ") }
            note("multitags: before \(tags())")
            let having = ids.filter { lib.shot($0)?.tags.contains("wstest-part") == true }
            lib.removeTag("wstest-part", from: having)
            note("multitags: after removing partial (from \(having.count)) \(tags())")
            lib.removeTag("wstest-common", from: ids)
            note("multitags: after removing common \(tags())")
        }
    }

    /// Flips the first result's sensitive mark by hand, sniffs it again, and logs whether
    /// the mark stuck; then puts the shot back as it was.
    static func sensitiveMark() {
        let lib = Library.shared
        guard let s = AppModel.shared.results.first(where: { $0.status == .analyzed }) else { return }
        let was = (s.sensitive, s.sensitiveChoice)
        lib.setSensitive(!s.sensitive, for: [s.id])
        note("sensitive: shot \(s.id) was \(was.0), marked \(lib.shot(s.id)?.sensitive ?? was.0)")
        lib.reanalyze([s.id])
        func check(_ tries: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard let now = lib.shot(s.id) else { return }
                if now.status != .analyzed && tries > 0 { check(tries - 1); return }
                note("sensitive: after sniffing again \(now.sensitive) (choice \(now.sensitiveChoice.map(String.init) ?? "nil")), stuck \(now.sensitive == !was.0)")
                lib.update(s.id) { $0.sensitiveChoice = was.1; $0.sensitive = was.0
                    $0.autoTags = $0.autoTags.filter { $0 != "sensitive" } + (was.0 ? ["sensitive"] : []) }
                note("sensitive: restored to \(lib.shot(s.id)?.sensitive ?? false) (choice \(lib.shot(s.id)?.sensitiveChoice.map(String.init) ?? "nil"))")
            }
        }
        check(40)
    }

    /// Draws the "Fetched!" toast, light and dark, to ~/Library/Logs/WoofStack/toast.png.
    static func toast() {
        guard let shot = Library.shared.shots.first else { return }
        let e = FetchEvent(shot: shot, oldName: shot.originalName, batch: nil)
        func draw(_ dark: Bool) -> NSBitmapImageRep? {
            let host = NSHostingView(rootView: ToastView(message: .fetched(e), onHover: { _ in }, close: {})
                .padding(20).background(Color(nsColor: .underPageBackgroundColor)))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            win.contentView = host
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep
        }
        let reps = [draw(false), draw(true)].compactMap { $0 }
        guard let first = reps.first else { return }
        let w = CGFloat(first.pixelsWide) / 2, h = CGFloat(first.pixelsHigh) / 2
        let img = NSImage(size: NSSize(width: w, height: h * 2), flipped: false) { _ in
            for (i, r) in reps.enumerated() { r.draw(in: NSRect(x: 0, y: CGFloat(1 - i) * h, width: w, height: h)) }
            return true
        }
        guard let tiff = img.tiffRepresentation, let out = NSBitmapImageRep(data: tiff) else { return }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WoofStack/toast.png")
        try? out.representation(using: .png, properties: [:])?.write(to: url)
        Perf.log("clicktest: toast → \(url.path)")
    }

    /// A new search should start from All Screenshots; narrowing during a search sticks.
    static func searchReset() {
        let m = AppModel.shared
        m.search = ""; m.sidebar = .favorites
        m.search = "s"
        let afterNew = m.sidebar == .all
        m.sidebar = .favorites; m.search = "sl"
        let keptWhileSearching = m.sidebar == .favorites
        m.search = ""; m.search = "x"
        let resetAgain = m.sidebar == .all
        m.search = ""
        Perf.log("clicktest: search newSearchResets=\(afterNew) narrowingSticks=\(keptWhileSearching) nextSearchResets=\(resetAgain)")
    }

    static func note(_ s: String) { log.append(s); Perf.log("clicktest: \(s)") }

    /// Opens the preview on the first cell, closes it with Space, then logs which view
    /// a click on the second cell would reach over the next second.
    static func previewClose() {
        guard let scroll = ScrollTest.scrollView, let cv = scroll.documentView as? KeyCollectionView,
              let window = cv.window else { Perf.log("clicktest: no grid"); return }
        let ips = cv.indexPathsForVisibleItems().sorted()
        guard ips.count > 1, let b = cv.item(at: ips[1]),
              let content = window.contentView else { Perf.log("clicktest: need 2 cells"); return }
        let p = content.convert(NSPoint(x: b.view.bounds.midX, y: b.view.bounds.midY), from: b.view)
        func space() -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                             windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ",
                             isARepeat: false, keyCode: 49)!
        }
        cv.selectionIndexPaths = [ips[0]]
        AppModel.shared.selection = [AppModel.shared.results.first!.id]
        AppModel.shared.anchor = AppModel.shared.results.first!.id
        window.makeFirstResponder(cv)
        cv.keyDown(with: space())
        note("opened: previewID=\(AppModel.shared.previewID.map(String.init) ?? "nil")")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            note("first responder before close: \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")")
            window.sendEvent(space())
            note("closed: previewID=\(AppModel.shared.previewID.map(String.init) ?? "nil")")
            for ms in stride(from: 0, through: 1500, by: 100) {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms)) {
                    let hit = content.hitTest(p)
                    note("+\(ms)ms hit: \(hit.map { String(describing: type(of: $0)) } ?? "nil"), fr: \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")")
                }
            }
        }
    }

    /// Shows the real Copied and Fetched toasts and saves each panel, as drawn, to
    /// ~/Library/Logs/WoofStack/toast-*.png, logging the panel and content sizes.
    static func toastWindow() {
        func capture(_ name: String) {
            guard let panel = Toaster.shared.panelForTesting, let v = panel.contentView?.subviews.first else { return }
            note("toast \(name): panel \(panel.frame.size), content wants \((v as? NSHostingView<ToastView>).map { NSHostingController(rootView: $0.rootView).sizeThatFits(in: NSSize(width: 10_000, height: 10_000)) } ?? .zero)")
            guard let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(panel.windowNumber), [.boundsIgnoreFraming]) else { return }
            let rep = NSBitmapImageRep(cgImage: cg)
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WoofStack/toast-\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        Toaster.shared.show(.copied("Copied — paste it anywhere"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            capture("copied")
            if let s = Library.shared.shots.first { Toaster.shared.show(.fetched(FetchEvent(shot: s, oldName: s.originalName, batch: nil))) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { capture("fetched"); Toaster.shared.hide() }
        }
    }

    static func run() {
        guard let scroll = ScrollTest.scrollView, let cv = scroll.documentView as? NSCollectionView,
              let window = cv.window, let ip = cv.indexPathsForVisibleItems().sorted().first,
              let item = cv.item(at: ip) else { Perf.log("clicktest: no grid"); return }
        AppModel.shared.previewID = nil
        let p = window.contentView!.convert(NSPoint(x: item.view.bounds.midX, y: item.view.bounds.midY), from: item.view)
        let pw = window.contentView!.convert(p, to: nil)
        let hit = window.contentView!.hitTest(p)
        note("hit view: \(hit.map { String(describing: type(of: $0)) } ?? "nil")")
        func send(_ type: NSEvent.EventType, _ count: Int) {
            let e = NSEvent.mouseEvent(with: type, location: pw, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
            window.sendEvent(e)
        }
        // mouseDown runs a tracking loop until mouseUp: queue the up first.
        window.postEvent(NSEvent.mouseEvent(with: .leftMouseUp, location: pw, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!, atStart: false)
        send(.leftMouseDown, 1)
        window.postEvent(NSEvent.mouseEvent(with: .leftMouseUp, location: pw, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 0)!, atStart: false)
        send(.leftMouseDown, 2)
        note("after double-click: previewID=\(AppModel.shared.previewID.map(String.init) ?? "nil")")
        AppModel.shared.previewID = nil
        // A context menu tracks modally; close it right after it opens.
        RunLoop.main.perform(inModes: [.eventTracking]) {
            note("menu open: \(ShotMenu.last?.items.count ?? 0) items")
            ShotMenu.last?.cancelTracking()
        }
        ShotMenu.last = nil
        send(.rightMouseDown, 1)
        note("after right-click: menu=\(ShotMenu.last != nil)")
    }
}
