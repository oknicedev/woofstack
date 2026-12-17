import SwiftUI

struct MainView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel
    /// The shot the preview shows. Outlives `previewID` while the preview fades out, so
    /// the fading overlay can stop taking clicks the moment it closes: a view leaving
    /// through a transition keeps its last state, hit-testing included, and swallowed
    /// clicks on the grid for half a second.
    @State private var previewShot: Int64?

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            GridView()
                .safeAreaInset(edge: .top, spacing: 0) {
                    if case .lookalikes(let tag, let ids) = model.sidebar { LookalikeReviewBar(tag: tag, ids: ids) }
                }
                // An overlay, not a ZStack sibling: the preview takes the grid's size and
                // never asks for more, so opening it can't squeeze the inspector (and make
                // the grid re-lay itself out when the inspector widens again on close).
                .overlay {
                    if let id = model.previewID ?? previewShot, let shot = library.shot(id) {
                        let open = model.previewID != nil
                        PreviewOverlay(shot: shot)
                            .opacity(open ? 1 : 0)
                            .scaleEffect(open ? 1 : 0.98)
                            .allowsHitTesting(open)
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    }
                }
            // Only opening and closing animate; stepping between shots swaps in place (no cross-fade).
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: model.previewID != nil)
            .onChange(of: model.previewID) { _, id in
                if let id { previewShot = id; return }
                // Closed: drop the faded-out overlay once the spring has settled.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if model.previewID == nil { previewShot = nil }
                }
            }
            .inspector(isPresented: $model.showInspector) {
                Inspector()
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
            }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Search text, apps, kinds…")
        .searchSuggestions { SearchSuggestions() }
        .navigationTitle(model.sidebar?.title ?? "WoofStack")
        .navigationSubtitle(subtitle)
        .toolbar { MainToolbar() }
        .frame(minWidth: 820, minHeight: 520)
    }

    private var subtitle: String {
        let n = model.results.count
        return "\(n.formatted()) screenshot\(n == 1 ? "" : "s")"
    }
}

// MARK: - Toolbar

struct MainToolbar: ToolbarContent {
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Slider(value: $model.gridSize, in: 130...380)
                .frame(width: 90)
                .help("Thumbnail size")
            TidyButton()
            ColorPickerButton()
            Button {
                withAnimation { model.showInspector.toggle() }
            } label: { Label("Inspector", systemImage: "sidebar.trailing") }
                .help("Show or hide the inspector (⌥⌘I)")
        }
    }
}

struct TidyButton: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel
    @State private var bounce = 0

    var body: some View {
        Button {
            let ids = model.selection.isEmpty ? library.untidyIDs : Array(model.selection)
            let n = library.tidy(ids)
            if n > 0 { bounce += 1; Toaster.shared.show(.tidied(n)) }
        } label: {
            Label(model.selection.isEmpty ? "Tidy Up" : "Tidy Selection", systemImage: "wand.and.sparkles")
                .symbolEffect(.bounce, value: bounce)
                .labelStyle(.titleAndIcon)
        }
        .disabled(model.selection.isEmpty && library.stats.untidy == 0)
        .instantTip {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.selection.isEmpty ? "Tidy Up · ⌘T" : "Tidy Selection · ⌘T").font(.callout.weight(.semibold))
                Text(model.selection.isEmpty
                     ? (library.stats.untidy == 0 ? "Everything is already named and filed."
                        : "Gives \(library.stats.untidy.formatted()) screenshot\(library.stats.untidy == 1 ? "" : "s") a readable name and moves them into your library folders.")
                     : "Gives the selected screenshots a readable name and moves them into your library folders.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("⌘Z undoes it.").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(10).frame(width: 240, alignment: .leading)
        }
    }
}

struct SearchSuggestions: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel

    var body: some View {
        let term = model.search.split(separator: " ").last.map { String($0).lowercased() } ?? ""
        let base = model.search.split(separator: " ").dropLast().joined(separator: " ")
        let prefix = base.isEmpty ? "" : base + " "
        if term.count >= 1 {
            ForEach(ShotCategory.allCases.filter { $0 != .other && $0.title.lowercased().hasPrefix(term) && (library.stats.byKind[$0] ?? 0) > 0 }) { k in
                Label(k.title, systemImage: k.symbol).searchCompletion(prefix + "kind:\(k.rawValue) ")
            }
            ForEach(library.stats.byApp.filter { $0.0.lowercased().hasPrefix(term) }.prefix(4), id: \.0) { app in
                Label { Text(app.0) } icon: { AppIconView(bundleID: app.1) }
                    .searchCompletion(prefix + "app:\(app.0.replacingOccurrences(of: " ", with: "").lowercased()) ")
            }
            ForEach(library.stats.byTag.filter { $0.0.lowercased().hasPrefix(term) }.prefix(4), id: \.0) { tag in
                Label("#\(tag.0)", systemImage: "tag").searchCompletion(prefix + "tag:\(tag.0) ")
            }
        } else if model.search.isEmpty {
            Label("today · yesterday · last week", systemImage: "calendar").searchCompletion("last week ")
            Label("has:link · has:qr · is:fav", systemImage: "line.3.horizontal.decrease").searchCompletion("has:link ")
            Label("\"exact phrase\"", systemImage: "quote.opening").searchCompletion("\"")
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel

    var body: some View {
        let _ = Perf.tick("Sidebar.body")
        let st = library.stats
        List(selection: Binding(get: { model.sidebar }, set: { item in
            // Picking something in the sidebar leaves the search behind.
            if !model.search.isEmpty { model.search = "" }
            model.sidebar = item
        })) {
            PinnedSection()
            Section {
                row(.all, "photo.stack", st.total, tint: Brand.cobalt)
                row(.recent, "clock", st.recent, tint: .orange)
                if st.favorites > 0 { row(.favorites, "star.fill", st.favorites, tint: .yellow) }
                if st.untidy > 0 { row(.untidy, "wand.and.sparkles", st.untidy, tint: Brand.limeText, highlight: true) }
            }
            let kinds = ShotCategory.allCases.filter { (st.byKind[$0] ?? 0) > 0 }
            if !kinds.isEmpty {
                Section("Kinds") {
                    ForEach(kinds) { k in row(.kind(k), k.symbol, st.byKind[k] ?? 0, tint: k.color) }
                }
            }
            if !st.byApp.isEmpty {
                Section("Apps") {
                    ForEach(st.byApp.prefix(12), id: \.0) { app in
                        HStack {
                            AppIconView(bundleID: app.1, size: 16)
                            Text(app.0).lineLimit(1)
                            Spacer()
                            Text(app.2.formatted()).foregroundStyle(.secondary).monospacedDigit().font(.callout)
                        }
                        .sidebarHover()
                        .pinMenu(.app(app.0))
                        .tag(SidebarItem.app(app.0))
                    }
                }
            }
            Section("Tags") {
                ForEach(st.byTag, id: \.0) { tag in TagRow(tag: tag.0, count: tag.1).tag(SidebarItem.tag(tag.0)) }
                Button { if let t = ShotMenu.promptForTag() { library.addTag(t, to: Array(model.selection)) } } label: {
                    Label(st.byTag.isEmpty ? "Tag a screenshot…" : "New Tag…", systemImage: "plus")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(model.selection.isEmpty)
                .help(model.selection.isEmpty ? "Select screenshots first, then tag them here, in the inspector or by right-clicking" : "Tag the selected screenshots")
                .sidebarHover()
            }
            if st.duplicateCount > 0 || st.sensitive > 0 {
                Section("Clean Up") {
                    if st.duplicateCount > 0 { row(.duplicates, "square.on.square", st.duplicateCount, tint: .purple) }
                    if st.sensitive > 0 { row(.sensitive, "lock.fill", st.sensitive, tint: .red) }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SniffStatus()
                .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 10)
                // Rows scrolling under the card fade out instead of showing through.
                .background(alignment: .top) {
                    LinearGradient(colors: [Color(nsColor: .windowBackgroundColor).opacity(0), Color(nsColor: .windowBackgroundColor).opacity(0.9)],
                                   startPoint: .top, endPoint: .init(x: 0.5, y: 0.35))
                        .padding(.top, -14)
                        .allowsHitTesting(false)
                }
        }
        .dropDestination(for: URL.self) { urls, _ in
            library.discover(urls, live: false, trusted: true); return true
        }
    }

    private func row(_ item: SidebarItem, _ symbol: String, _ count: Int, tint: Color, highlight: Bool = false) -> some View {
        HStack {
            Label { Text(item.title) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
            Spacer()
            Text(count.formatted())
                .font(.callout).monospacedDigit()
                .foregroundStyle(highlight ? Brand.limeInk : .secondary)
                .padding(.horizontal, highlight ? 6 : 0).padding(.vertical, highlight ? 1 : 0)
                .background { if highlight { Capsule().fill(Brand.lime) } }
        }
        .sidebarHover()
        .pinMenu(item)
        .tag(item)
    }
}

/// Bottom of the sidebar: the hound at work.
struct SniffStatus: View {
    @ObservedObject private var progress = LibraryProgress.shared
    @State private var showFolders = false
    @State private var hoverFolders = false

    var body: some View {
        let busy = progress.queued > 0 || progress.scanning
        HStack(spacing: 10) {
            HoundGlyph(size: 30, mood: busy ? .sniffing : .idle)
            VStack(alignment: .leading, spacing: 3) {
                if progress.queued > 0 {
                    Text("Sniffing \(progress.queued.formatted()) left…").font(.caption.weight(.semibold))
                    let total = max(1, progress.sessionTotal)
                    ProgressView(value: Double(total - progress.queued), total: Double(total))
                        .progressViewStyle(.linear).tint(Brand.cobalt).controlSize(.mini)
                } else if progress.scanning {
                    Text("Looking for screenshots…").font(.caption.weight(.semibold))
                } else {
                    Text("All sorted").font(.caption.weight(.semibold))
                    Button { showFolders.toggle() } label: {
                        HStack(spacing: 2) {
                            Text("Watching \(Prefs.allWatchRoots.count) folders")
                            Image(systemName: "chevron.up").font(.system(size: 7, weight: .bold))
                        }
                        .font(.caption2).foregroundStyle(hoverFolders ? Brand.cobalt : .secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hoverFolders = $0 }
                    .help("Show the folders WoofStack watches")
                    .popover(isPresented: $showFolders, arrowEdge: .top) { WatchedFolders() }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        // Solid, not a material: a live blur here would redraw on every sidebar scroll frame.
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.cobalt.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
        .animation(.easeInOut(duration: 0.25), value: busy)
    }
}

/// The folders the hound watches, each one click from Finder.
struct WatchedFolders: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Watching").font(.headline)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Prefs.allWatchRoots, id: \.self) { url in FolderRow(url: url) }
            }
            Divider()
            HStack {
                Text("New screenshots in these folders are named, tagged and filed.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Change…") { openSettings() }.buttonStyle(SoftButtonStyle(compact: true))
            }
        }
        .padding(14)
        .frame(width: 340)
    }
}

private struct FolderRow: View {
    let url: URL
    @State private var hover = false

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 0) {
                    Text(note.map { "\(url.lastPathComponent) · \($0)" } ?? url.lastPathComponent).font(.callout)
                    Text((url.path as NSString).abbreviatingWithTildeInPath).font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Image(systemName: "arrow.up.forward").font(.caption).foregroundStyle(.secondary).opacity(hover ? 1 : 0)
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Color.primary.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Open in Finder")
    }

    private var note: String? {
        if url.standardizedFileURL == Prefs.library.standardizedFileURL { return "your library" }
        if url.standardizedFileURL == Detector.systemScreenshotFolder.standardizedFileURL { return "where macOS saves screenshots" }
        return nil
    }
}

/// A tag in the sidebar: its colour, a count, right-click to recolour, rename or delete,
/// and drop screenshots on it to tag them.
struct TagRow: View {
    let tag: String
    let count: Int
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel
    @ObservedObject private var colors = TagColors.shared
    @State private var dropping = false

    var body: some View {
        let c = colors.color(tag)
        HStack {
            Label {
                Text(tag)
            } icon: {
                Circle().fill(c.color).frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
            }
            Spacer()
            Text(count.formatted()).font(.callout).monospacedDigit().foregroundStyle(.secondary)
        }
        .sidebarHover(active: dropping)
        .dropDestination(for: URL.self) { urls, _ in
            let paths = Set(urls.map(\.standardizedFileURL.path))
            let ids = library.shots.filter { paths.contains($0.url.standardizedFileURL.path) }.map(\.id)
            guard !ids.isEmpty else { return false }
            library.addTag(tag, to: ids)
            Toaster.shared.show(.copied("Tagged \(ids.count) as #\(tag)"))
            return true
        } isTargeted: { dropping = $0 }
        .contextMenu {
            Picker("Color", selection: Binding(get: { colors.color(tag) }, set: { colors.set($0, for: tag) })) {
                ForEach(TagColor.allCases) { tc in
                    Label { Text(tc.title) } icon: { Image(nsImage: tc.swatch) }.tag(tc)
                }
            }
            .pickerStyle(.inline)
            Divider()
            PinButton(item: .tag(tag))
            if !model.selection.isEmpty {
                Button("Tag \(model.selection.count == 1 ? "Selected Screenshot" : "\(model.selection.count) Selected")") {
                    library.addTag(tag, to: Array(model.selection))
                }
            }
            Button("Rename…") {
                if let n = promptText(title: "Rename #\(tag)", info: "Renames it on all \(count) screenshots.", value: tag) {
                    library.renameTag(tag, to: n)
                    Pins.shared.rename(.tag(tag), to: .tag(n))
                    if model.sidebar == .tag(tag) { model.sidebar = .tag(n) }
                }
            }
            Button("Delete Tag…", role: .destructive) {
                let a = NSAlert()
                a.messageText = "Delete #\(tag)?"
                a.informativeText = "Removes the tag from \(count) screenshot\(count == 1 ? "" : "s"). The screenshots stay."
                a.addButton(withTitle: "Delete Tag"); a.addButton(withTitle: "Cancel")
                a.buttons.first?.hasDestructiveAction = true
                if a.runModal() == .alertFirstButtonReturn {
                    if model.sidebar == .tag(tag) { model.sidebar = .all }
                    library.deleteTag(tag)
                    Pins.shared.remove(.tag(tag))
                }
            }
        }
    }
}

@MainActor func promptText(title: String, info: String, value: String = "") -> String? {
    let a = NSAlert()
    a.messageText = title
    a.informativeText = info
    let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
    f.stringValue = value
    a.accessoryView = f
    a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
    a.window.initialFirstResponder = f
    guard a.runModal() == .alertFirstButtonReturn else { return nil }
    let t = f.stringValue.trimmingCharacters(in: .whitespaces)
    return t.isEmpty ? nil : t
}

/// A soft highlight under the pointer for sidebar rows (the selected row keeps the
/// system highlight).
private struct SidebarHover: ViewModifier {
    var active: Bool
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(active ? Brand.cobalt.opacity(0.18) : Color.primary.opacity(hover ? 0.07 : 0))
                    .overlay { if active { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Brand.cobalt, lineWidth: 1.5) } }
                    .padding(.horizontal, -8).padding(.vertical, -3)
            }
            .onHover { hover = $0 }
    }
}

extension View {
    func sidebarHover(active: Bool = false) -> some View { modifier(SidebarHover(active: active)) }
}

/// A tooltip that shows the moment the pointer arrives (system tooltips wait ~1 s).
private struct InstantTip<Tip: View>: ViewModifier {
    @ViewBuilder var tip: () -> Tip
    @State private var shown = false
    @State private var pending: DispatchWorkItem?

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                pending?.cancel()
                // A beat before hiding, so moving across the button doesn't flicker it.
                let work = DispatchWorkItem { shown = inside }
                pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + (inside ? 0.05 : 0.12), execute: work)
            }
            .popover(isPresented: $shown, arrowEdge: .bottom) { tip().interactiveDismissDisabled() }
    }
}

extension View {
    func instantTip<Tip: View>(@ViewBuilder _ tip: @escaping () -> Tip) -> some View { modifier(InstantTip(tip: tip)) }
}

// MARK: - Pinned

/// The top of the sidebar: the places you pinned, in your order (drag to reorder).
/// While you're searching, it offers to pin the search.
struct PinnedSection: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel
    @ObservedObject private var pins = Pins.shared

    var body: some View {
        let search = model.search.trimmingCharacters(in: .whitespaces)
        let canPinSearch = !search.isEmpty && !pins.isPinned(.saved(search))
        if !pins.items.isEmpty || canPinSearch {
            Section("Pinned") {
                ForEach(pins.items, id: \.self) { item in
                    PinnedRow(item: item).tag(item)
                }
                .onMove { pins.move(from: $0, to: $1) }
                if canPinSearch {
                    Button {
                        withAnimation(.snappy) { pins.toggle(.saved(search)) }
                        model.search = ""
                        model.sidebar = .saved(search)
                    } label: {
                        Label { Text("Pin “\(search)”").lineLimit(1) } icon: { Image(systemName: "pin").foregroundStyle(Brand.cobalt) }
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Keep this search one click away")
                    .sidebarHover()
                }
            }
        } else {
            Section("Pinned") {
                Label("Right-click a tag, app or kind to pin it here", systemImage: "pin")
                    .font(.callout).foregroundStyle(.tertiary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .selectionDisabled()
            }
        }
    }
}

private struct PinnedRow: View {
    let item: SidebarItem
    @EnvironmentObject var library: Library
    @ObservedObject private var colors = TagColors.shared

    var body: some View {
        let st = library.stats
        HStack {
            Label {
                Text(item.title).lineLimit(1)
            } icon: { icon(st) }
            Spacer()
            if let n = count(st) {
                Text(n.formatted()).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .sidebarHover()
        .pinMenu(item)
    }

    @ViewBuilder private func icon(_ st: LibraryStats) -> some View {
        switch item {
        case .all: Image(systemName: "photo.stack").foregroundStyle(Brand.cobalt)
        case .recent: Image(systemName: "clock").foregroundStyle(.orange)
        case .favorites: Image(systemName: "star.fill").foregroundStyle(.yellow)
        case .untidy: Image(systemName: "wand.and.sparkles").foregroundStyle(Brand.limeText)
        case .duplicates: Image(systemName: "square.on.square").foregroundStyle(.purple)
        case .sensitive: Image(systemName: "lock.fill").foregroundStyle(.red)
        case .kind(let k): Image(systemName: k.symbol).foregroundStyle(k.color)
        case .app(let a): AppIconView(bundleID: st.byApp.first { $0.0 == a }?.1 ?? "", size: 16)
        case .tag(let t):
            Circle().fill(colors.color(t).color).frame(width: 10, height: 10)
                .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
        case .saved: Image(systemName: "magnifyingglass").foregroundStyle(Brand.cobalt)
        case .lookalikes: Image(systemName: "sparkles")
        }
    }

    private func count(_ st: LibraryStats) -> Int? {
        switch item {
        case .all: return st.total
        case .recent: return st.recent
        case .favorites: return st.favorites
        case .untidy: return st.untidy
        case .duplicates: return st.duplicateCount
        case .sensitive: return st.sensitive
        case .kind(let k): return st.byKind[k] ?? 0
        case .app(let a): return st.byApp.first { $0.0 == a }?.2 ?? 0
        case .tag(let t): return st.byTag.first { $0.0 == t }?.1 ?? 0
        case .saved, .lookalikes: return nil   // counting a search on every redraw isn't free
        }
    }
}

/// "Pin to Top" / "Unpin" for a sidebar row's context menu.
struct PinButton: View {
    let item: SidebarItem
    @ObservedObject private var pins = Pins.shared
    var body: some View {
        if item.pinKey != nil {
            Button(pins.isPinned(item) ? "Unpin" : "Pin to Top") { withAnimation(.snappy) { pins.toggle(item) } }
        }
    }
}

extension View {
    /// Right-click → Pin to Top / Unpin.
    func pinMenu(_ item: SidebarItem) -> some View { contextMenu { PinButton(item: item) } }
}

// MARK: - Look-alike review

/// Shown above the grid while reviewing "Looks like #tag": pick the ones that belong,
/// tag just those, or tell the hound which ones don't. Handled screenshots leave the
/// list, so what's left is what still needs a decision.
struct LookalikeReviewBar: View {
    let tag: String
    let ids: [Int64]
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel

    var body: some View {
        let picked = ids.filter { model.selection.contains($0) }
        HStack(spacing: 10) {
            HoundGlyph(size: 26, mood: .happy)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(ids.count) look like #\(tag)").font(.callout.weight(.semibold))
                Text(picked.isEmpty ? "Select the ones that belong (⌘-click, ⇧-click or ⌘A), then tag them."
                     : "\(picked.count) selected")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { reject(picked) } label: { Label("Not These", systemImage: "hand.thumbsdown") }
                .buttonStyle(SoftButtonStyle(compact: true))
                .disabled(picked.isEmpty)
                .help("The selected ones aren't #\(tag); the hound learns from that")
            Button { tag(ids) } label: { Text("Tag All \(ids.count)") }
                .buttonStyle(SoftButtonStyle(compact: true))
                .help("Add #\(tag) to every screenshot in this list")
            Button { tag(picked) } label: {
                Label(picked.isEmpty ? "Tag Selected" : "Tag \(picked.count) Selected", systemImage: "tag.fill")
            }
            .buttonStyle(SoftButtonStyle(prominent: true, compact: true))
            .disabled(picked.isEmpty)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Add #\(tag) to the selected screenshots (⌘↩)")
            Button { model.sidebar = .tag(tag) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                .buttonStyle(IconButtonStyle(size: 24))
                .help("Done reviewing")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Brand.cobalt.opacity(0.08))
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
    }

    private func tag(_ chosen: [Int64]) {
        guard !chosen.isEmpty else { return }
        library.addTag(tag, to: chosen)
        Toaster.shared.show(.copied("Tagged \(chosen.count) as #\(tag)"))
        remove(chosen)
    }

    private func reject(_ chosen: [Int64]) {
        guard !chosen.isEmpty else { return }
        for id in chosen { TagLearner.shared.reject(tag, for: id) }
        remove(chosen)
    }

    private func remove(_ done: [Int64]) {
        let rest = ids.filter { !done.contains($0) }
        model.selection = []
        withAnimation(.snappy) { model.sidebar = rest.isEmpty ? .tag(tag) : .lookalikes(tag, rest) }
    }
}
