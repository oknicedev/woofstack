import SwiftUI

struct Inspector: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel

    var body: some View {
        let shots = model.selectedShots
        Group {
            if shots.count > 1 {
                MultiInspector(shots: shots)
            } else if let s = shots.first ?? model.focused {
                SingleInspector(shot: library.shot(s.id) ?? s).id(s.id)
            } else {
                VStack(spacing: 12) {
                    HoundGlyph(size: 64)
                    Text("Pick a screenshot").font(.headline)
                    Text("Space to preview · ⌘C to copy\nDrag it straight into any app")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct SingleInspector: View {
    let shot: Shot
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel
    @State private var title = ""
    @StateObject private var completer = TagCompleter()
    @State private var copied: String?
    @ObservedObject private var learner = TagLearner.shared
    @ObservedObject private var colors = TagColors.shared
    @State private var lookalikes: (tag: String, ids: [Int64])?
    @FocusState private var titleFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                stage
                titleBlock
                if shot.sensitive {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lock.fill").foregroundStyle(.red)
                        Text("Looks like it contains a password, key or card number. Think twice before sharing.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.callout)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.red.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.red.opacity(0.25), lineWidth: 0.5))
                }
                tagsCard
                if !shot.text.isEmpty { textCard }
                if !shot.links.isEmpty {
                    // http and https, or www and not, of the same page show once.
                    let links = shot.links.reduce(into: [String]()) { acc, l in
                        let k = LinkRow.short(URL(string: l), l)
                        if !acc.contains(where: { LinkRow.short(URL(string: $0), $0) == k }) { acc.append(l) }
                    }
                    InspectorCard(title: "Links", detail: "\(links.count)") {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(links.prefix(6), id: \.self) { l in LinkRow(link: l) }
                        }
                    }
                }
                detailsCard
            }
            .padding(14)
        }
        .onAppear { title = shot.displayTitle }
        .onChange(of: shot.title) { _, _ in if !titleFocused { title = shot.displayTitle } }
    }

    // MARK: Stage: the screenshot, with its actions floating on the bottom edge

    private var stage: some View {
        Button { model.previewID = shot.id } label: {
            ThumbImage(shot: shot)
                .overlay(HighlightOverlay(boxes: shot.boxes, terms: model.query.highlightTerms))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                // Shadow from a shape (a path), not from the image's pixels: an image
                // shadow is re-rendered offscreen on every scroll frame.
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2))
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 30)
                .frame(maxWidth: .infinity, minHeight: 150, maxHeight: 250)
        }
        .buttonStyle(HeroStyle())
        .help("Preview (Space) · drag into any app")
        .onDrag { NSItemProvider(object: shot.url as NSURL) }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
        .overlay(alignment: .bottom) {
            // A narrow inspector (e.g. first launch, before the columns settle) can't fit
            // the titled Copy button: drop its title rather than let it wrap.
            ViewThatFits(in: .horizontal) { actionBar(compact: false); actionBar(compact: true) }
                .offset(y: 16)
        }
        .padding(.bottom, 16)
    }

    private func actionBar(compact: Bool) -> some View {
        HStack(spacing: 2) {
            Button { model.copyImages([shot]); flash("img") } label: {
                Label(copied == "img" ? "Copied" : "Copy", systemImage: copied == "img" ? "checkmark" : "doc.on.doc")
                    .labelStyle(TitleIconOrIcon(compact: compact))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(BarButtonStyle(prominent: true)).help("Copy the image (⌘C)")
            Button { model.openInPreview([shot]) } label: { Image(systemName: "pencil.tip.crop.circle") }
                .buttonStyle(BarButtonStyle()).help("Open in Preview to mark up or crop (⌘O)")
            ShareLink(item: shot.url) { Image(systemName: "square.and.arrow.up") }
                .buttonStyle(BarButtonStyle()).help("Share")
            Button { model.reveal([shot]) } label: { Image(systemName: "folder") }
                .buttonStyle(BarButtonStyle()).help("Show in Finder (⇧⌘R)")
            Button { library.toggleFavorite([shot.id]) } label: {
                Image(systemName: shot.favorite ? "star.fill" : "star")
                    .foregroundStyle(shot.favorite ? AnyShapeStyle(.yellow) : AnyShapeStyle(.primary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(BarButtonStyle()).help(shot.favorite ? "Unfavorite (⌘L)" : "Favorite (⌘L)")
            Menu {
                Button("Open with Default App") { model.open([shot]) }
                Button("Copy Text") { model.copyText([shot]) }.disabled(shot.text.isEmpty)
                Button("Copy File Path") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(shot.url.path, forType: .string)
                }
                Divider()
                Button("Tidy Up") { let n = library.tidy([shot.id]); if n > 0 { Toaster.shared.show(.tidied(n)) } }
                Button("Sniff Again") { library.reanalyze([shot.id]) }
                Divider()
                Button(shot.sensitive ? "Mark as Not Sensitive" : "Mark as Sensitive") { library.setSensitive(!shot.sensitive, for: [shot.id]) }
                Divider()
                Button("Move to Trash", role: .destructive) { model.selection = [shot.id]; model.trashSelection() }
            } label: {
                Image(systemName: "ellipsis").frame(width: 30, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .hoverHighlight(corner: 8, inset: 0)
            .help("More")
        }
        .padding(3)
        // Solid, not a material: this sits inside a scroll view (see SniffStatus).
        .background(Capsule().fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    // MARK: Title

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextField("Title", text: $title, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 18, weight: .semibold))
                .focused($titleFocused)
                .onSubmit(commitTitle)
                .onChange(of: titleFocused) { _, f in if !f { commitTitle() } }
                .help("Click to rename")
            HStack(spacing: 6) {
                if !shot.app.isEmpty {
                    AppIconView(bundleID: shot.bundleID, size: 14)
                    Text(shot.app)
                    Text("·").foregroundStyle(.tertiary)
                }
                Text(shot.created.formatted(.relative(presentation: .named)).capitalizedFirst)
                    .help(shot.created.formatted(date: .complete, time: .shortened))
            }
            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 6) {
                Menu {
                    ForEach(ShotCategory.allCases) { k in
                        Button { library.setCategory(k, for: [shot.id]) } label: { Label(k.title, systemImage: k.symbol) }
                    }
                } label: { KindChip(kind: shot.category) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .hoverHighlight(corner: 8, inset: 2)
                    .help("Change the kind")
                Pill(text: shot.pixelSize)
                Pill(text: ByteCountFormatter.string(fromByteCount: shot.bytes, countStyle: .file))
            }
        }
    }

    // MARK: Cards

    private var tagsCard: some View {
        InspectorCard(title: "Tags", detail: shot.tags.isEmpty ? nil : "\(shot.tags.count)") {
            FlowLayout(spacing: 6) {
                ForEach(shot.tags, id: \.self) { t in tagChip(t, user: true) }
                ForEach(shot.learned.filter { !shot.tags.contains($0) }, id: \.self) { t in learnedChip(t) }
                ForEach(shot.autoTags.filter { !shot.tags.contains($0) && !shot.learned.contains($0) }, id: \.self) { t in tagChip(t, user: false) }
                AddTagField(completer: completer, exclude: Set(shot.tags)) { addTag($0) }
            }
            TagCompletionList(completer: completer, exclude: Set(shot.tags)) { addTag($0) }
            let _ = learner.version
            let sugg = learner.suggestions(for: shot).filter { !shot.learned.contains($0.tag) }
            if !sugg.isEmpty {
                Divider().padding(.vertical, 2)
                HStack(spacing: 6) {
                    Label("Suggested", systemImage: "sparkles").font(.caption).foregroundStyle(.secondary)
                    ForEach(sugg, id: \.tag) { s in suggestionChip(s.tag) }
                }
            }
            if let la = lookalikes, !la.ids.isEmpty {
                lookalikeCard(la.tag, la.ids)
            }
        }
    }

    @State private var textExpanded = false

    private var textCard: some View {
        let words = shot.text.split(whereSeparator: \.isWhitespace).count
        let long = shot.text.count > 360 || shot.text.filter { $0 == "\n" }.count > 7
        return InspectorCard(title: "Text", detail: "\(words.formatted()) word\(words == 1 ? "" : "s")", trailing: {
            Button { model.copyText([shot]); flash("text") } label: {
                Image(systemName: copied == "text" ? "checkmark" : "doc.on.doc").font(.system(size: 11, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(IconButtonStyle(size: 22, tint: Brand.cobalt)).help("Copy all the text (⇧⌘C)")
        }) {
            Text(shot.text)
                .font(.system(size: 12))
                .lineSpacing(2)
                .lineLimit(textExpanded ? nil : 7)
                .copyable(shot.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .mask {
                    if long && !textExpanded {
                        LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .black.opacity(0.05), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    } else { Color.black }
                }
            if long {
                Button(textExpanded ? "Show less" : "Show all") { withAnimation(.snappy) { textExpanded.toggle() } }
                    .buttonStyle(LinkTextStyle()).font(.caption.weight(.medium))
            }
        }
    }

    private var detailsCard: some View {
        InspectorCard(title: "Details") {
            VStack(spacing: 0) {
                detail("Taken", shot.created.formatted(date: .abbreviated, time: .shortened))
                detail("Dimensions", shot.pixelSize)
                detail("Size", ByteCountFormatter.string(fromByteCount: shot.bytes, countStyle: .file))
                detail("File", shot.fileName)
                if shot.renamed && shot.originalName != shot.fileName { detail("Was", shot.originalName) }
                HStack(alignment: .firstTextBaseline) {
                    Text("Folder").foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
                    Button((shot.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath) { model.reveal([shot]) }
                        .buttonStyle(LinkTextStyle()).lineLimit(1).truncationMode(.head).help("Show in Finder")
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
            }
            .font(.callout)
        }
    }

    private func detail(_ k: String, _ v: String) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(k).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
                Text(v).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).copyable(v)
            }
            .padding(.vertical, 6)
            Divider().opacity(0.6)
        }
    }

    /// A tag the hound applied because this looks like others you tagged.
    /// Click to keep it; ✕ teaches it not to.
    private func learnedChip(_ t: String) -> some View {
        TagChip(text: t, style: .learned(colors.color(t)),
                tap: { library.confirmLearned(t, on: shot.id) },
                remove: { library.removeTag(t, from: shot.id) },
                removeHelp: "Not this one — the hound will learn")
            .help("Learned from your other #\(t) screenshots. Click to keep it.")
    }

    private func suggestionChip(_ t: String) -> some View {
        TagChip(text: t, style: .suggestion, tap: { addTag(t) })
            .help("Looks like your other #\(t) screenshots. Click to add it.")
    }

    private func lookalikeCard(_ tag: String, _ ids: [Int64]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HoundGlyph(size: 18, mood: .happy)
                Text("\(ids.count) more look like #\(tag)").font(.callout.weight(.semibold))
                Spacer()
                Button { lookalikes = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 20)).help("Dismiss")
            }
            HStack {
                Button("Tag them all") {
                    library.addTag(tag, to: ids)
                    Toaster.shared.show(.copied("Tagged \(ids.count) as #\(tag)"))
                    lookalikes = nil
                }
                .buttonStyle(SoftButtonStyle(prominent: true, compact: true))
                Button("Review") { model.sidebar = .lookalikes(tag, ids); lookalikes = nil }
                    .buttonStyle(SoftButtonStyle(compact: true))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.cobalt.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Brand.cobalt.opacity(0.35)))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// Adding a tag teaches the hound; then it looks for others that match.
    private func addTag(_ raw: String) {
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        library.addTag(t, to: [shot.id])
        guard learner.enabled else { return }
        learner.lookalikes(for: t, among: library.shots) { ids in
            let rest = ids.filter { $0 != shot.id }
            withAnimation(.snappy) { lookalikes = rest.isEmpty ? nil : (t, Array(rest.prefix(200))) }
        }
    }

    private func tagChip(_ t: String, user: Bool) -> some View {
        TagChip(text: t, style: user ? .user(colors.color(t)) : .auto,
                tap: { if user { model.sidebar = .tag(t) } else { model.search = "tag:\(t) " } },
                remove: { library.removeTag(t, from: shot.id) },
                removeHelp: "Remove #\(t)")
            .contextMenu { if user { tagColorMenu(t) } }
            .help(user ? "Show all #\(t) · right-click for colour" : "Detected automatically · click to search")
    }

    @ViewBuilder private func tagColorMenu(_ t: String) -> some View {
        Picker("Color", selection: Binding(get: { colors.color(t) }, set: { colors.set($0, for: t) })) {
            ForEach(TagColor.allCases) { tc in Label { Text(tc.title) } icon: { Image(nsImage: tc.swatch) }.tag(tc) }
        }
        .pickerStyle(.inline)
        Divider()
        Button("Remove from This Screenshot") { library.removeTag(t, from: shot.id) }
    }

    private func commitTitle() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != shot.displayTitle else { return }
        library.setTitle(shot.id, t)
    }

    private func flash(_ what: String) {
        withAnimation { copied = what }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation { if copied == what { copied = nil } } }
    }
}

struct MultiInspector: View {
    let shots: [Shot]
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel
    @ObservedObject private var colors = TagColors.shared
    @StateObject private var completer = TagCompleter()

    var body: some View {
        let ids = shots.map(\.id)
        let bytes = shots.reduce(Int64(0)) { $0 + $1.bytes }
        // Your tags across the selection (✨ learned ones too), with how many have each.
        let counts = shots.reduce(into: [String: Int]()) { c, s in for t in Set(s.tags + s.learned) { c[t, default: 0] += 1 } }
        let common = Set(counts.filter { $0.value == shots.count }.keys)
        let partial = counts.filter { $0.value < shots.count }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // A fanned stack of the first few.
                ZStack {
                    ForEach(Array(shots.prefix(4).enumerated().reversed()), id: \.element.id) { i, s in
                        ThumbImage(shot: s)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color(nsColor: .windowBackgroundColor)).shadow(color: .black.opacity(0.18), radius: 5, y: 2))
                            .frame(maxWidth: 190, maxHeight: 130)
                            .rotationEffect(.degrees(Double(i) * 4 - 4))
                            .offset(x: CGFloat(i) * 7, y: CGFloat(i) * -5)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 190)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))

                VStack(alignment: .leading, spacing: 6) {
                    Text("\(shots.count) screenshots").font(.system(size: 18, weight: .semibold))
                    HStack(spacing: 6) {
                        Pill(text: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                        if let first = shots.map(\.created).min(), let last = shots.map(\.created).max() {
                            Pill(text: first.formatted(date: .abbreviated, time: .omitted) == last.formatted(date: .abbreviated, time: .omitted)
                                 ? first.formatted(date: .abbreviated, time: .omitted)
                                 : "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day()))")
                        }
                    }
                }

                InspectorCard(title: "Actions") {
                    Button { let n = library.tidy(ids); if n > 0 { Toaster.shared.show(.tidied(n)) } } label: {
                        Label("Tidy Up All", systemImage: "wand.and.sparkles")
                    }
                    .buttonStyle(SoftButtonStyle(prominent: true, fill: true))
                    Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow {
                            Button { model.copyImages(shots); Toaster.shared.show(.copied("Copied \(shots.count)")) } label: { Label("Copy", systemImage: "doc.on.doc") }
                                .buttonStyle(SoftButtonStyle(compact: true, fill: true))
                            Button { model.openInPreview(shots) } label: { Label("Preview", systemImage: "pencil.tip.crop.circle") }
                                .buttonStyle(SoftButtonStyle(compact: true, fill: true))
                        }
                        GridRow {
                            Button { library.toggleFavorite(ids) } label: {
                                Label(shots.allSatisfy(\.favorite) ? "Unfavorite" : "Favorite", systemImage: "star")
                            }
                            .buttonStyle(SoftButtonStyle(compact: true, fill: true))
                            Button { model.reveal(shots) } label: { Label("Finder", systemImage: "folder") }
                                .buttonStyle(SoftButtonStyle(compact: true, fill: true))
                        }
                        GridRow {
                            // A plain button that pops the menu, so it looks and hovers like its neighbours
                            // (a SwiftUI Menu ignores the button style and doesn't fill its column).
                            Button {
                                let menu = NSMenu()
                                for k in ShotCategory.allCases {
                                    let item = menu.add(k.title) { library.setCategory(k, for: ids) }
                                    item.image = NSImage(systemSymbolName: k.symbol, accessibilityDescription: nil)
                                    item.state = shots.allSatisfy({ $0.category == k }) ? .on : .off
                                }
                                menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                            } label: { Label("Set Kind", systemImage: "square.grid.2x2") }
                                .buttonStyle(SoftButtonStyle(compact: true, fill: true))
                            Button(role: .destructive) { model.trashSelection() } label: { Label("Trash", systemImage: "trash") }
                                .buttonStyle(SoftButtonStyle(compact: true, fill: true))
                        }
                    }
                }

                InspectorCard(title: "Tags", detail: partial.isEmpty ? (common.isEmpty ? nil : "on all \(shots.count)") : "number = how many have it") {
                    FlowLayout(spacing: 6) {
                        ForEach(common.sorted(), id: \.self) { t in
                            TagChip(text: t, style: .user(colors.color(t)),
                                    tap: { model.sidebar = .tag(t) },
                                    remove: { library.removeTag(t, from: ids) },
                                    removeHelp: "Remove #\(t) from all \(shots.count)")
                                .help("On all \(shots.count) · click to show all #\(t)")
                        }
                        ForEach(partial, id: \.key) { t, n in
                            let having = shots.filter { $0.tags.contains(t) || $0.learned.contains(t) }.map(\.id)
                            TagChip(text: "\(t) · \(n)", style: .auto,
                                    tap: { library.addTag(t, to: ids) },
                                    remove: { library.removeTag(t, from: having) },
                                    removeHelp: "Remove #\(t) from the \(n) that have it")
                                .help("On \(n) of \(shots.count) · click to add #\(t) to all \(shots.count)")
                        }
                        AddTagField(completer: completer, exclude: common) { library.addTag($0, to: ids) }
                    }
                    TagCompletionList(completer: completer, exclude: common) { library.addTag($0, to: ids) }
                }
            }
            .padding(14)
        }
    }
}

extension View {
    /// Right-click → Copy. Used instead of `.textSelection(.enabled)` in scrolling
    /// panes: selectable text registers I-beam cursor rects, and every one that slides
    /// under the pointer while scrolling costs a window-server round trip.
    func copyable(_ text: String) -> some View {
        contextMenu {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
    }
}

/// The big thumbnail: lifts a little and shows an eye under the pointer.
private struct HeroStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Hero(configuration: configuration) }
    private struct Hero: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        var body: some View {
            configuration.label
                .overlay(alignment: .bottomTrailing) {
                    Label("Preview", systemImage: "eye").font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.6), in: Capsule()).foregroundStyle(.white)
                        .padding(8).opacity(hover ? 1 : 0)
                }
                .scaleEffect(configuration.isPressed ? 0.98 : hover ? 1.01 : 1)
                .onHover { hover = $0 }
                .animation(.easeOut(duration: 0.15), value: hover)
        }
    }
}

/// A tag pill. Darkens a touch under the pointer; its ✕ gets its own round highlight.
struct TagChip: View {
    enum Style { case user(TagColor), auto, learned(TagColor), suggestion }
    let text: String
    let style: Style
    var tap: () -> Void = {}
    var remove: (() -> Void)? = nil
    var removeHelp = "Remove"
    @State private var hover = false
    @State private var hoverX = false

    static let height: CGFloat = 22

    var body: some View {
        HStack(spacing: 3) {
            switch style {
            case .learned: Image(systemName: "sparkles").font(.system(size: 8, weight: .bold))
            case .suggestion: Image(systemName: "plus").font(.system(size: 8, weight: .bold))
            default: EmptyView()
            }
            Text(text).font(.system(size: 11, weight: .medium)).lineLimit(1)
            if let remove {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 7, weight: .heavy))
                        .frame(width: 15, height: 15)
                        .background(Circle().fill(fg.opacity(hoverX ? 0.22 : 0)))
                        .opacity(hoverX ? 1 : hover ? 0.75 : 0.5)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { hoverX = $0 }
                .help(removeHelp)
                .padding(.trailing, -4)
            }
        }
        .padding(.leading, 8).padding(.trailing, remove == nil ? 8 : 6)
        .frame(height: Self.height)
        .foregroundStyle(fg)
        .background(Capsule().fill(bg))
        .overlay(border)
        .overlay(Capsule().fill(Color.black.opacity(hover && !hoverX ? 0.07 : 0)).allowsHitTesting(false))
        .contentShape(Capsule())
        .onHover { hover = $0 }
        .onTapGesture(perform: tap)
        .animation(.easeOut(duration: 0.12), value: hover)
        .animation(.easeOut(duration: 0.12), value: hoverX)
    }

    private var fg: Color {
        switch style {
        case .user(let c): return c.ink
        case .auto: return .primary
        case .learned(let c): return c == .none ? Brand.limeText : c.color
        case .suggestion: return hover ? Brand.cobalt : .secondary
        }
    }

    private var bg: AnyShapeStyle {
        switch style {
        case .user(let c): return AnyShapeStyle(c.color)
        case .auto: return AnyShapeStyle(Color.primary.opacity(hover ? 0.12 : 0.08))
        case .learned(let c): return AnyShapeStyle(c.color.opacity(hover ? 0.22 : 0.12))
        case .suggestion: return AnyShapeStyle(Brand.cobalt.opacity(hover ? 0.1 : 0))
        }
    }

    @ViewBuilder private var border: some View {
        switch style {
        case .learned(let c): Capsule().strokeBorder(c.color.opacity(0.8), lineWidth: 1)
        case .suggestion: Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2])).foregroundStyle(hover ? Brand.cobalt : .secondary)
        default: EmptyView()
        }
    }
}

/// "Add tag", shaped like a tag so it lines up with them.
/// Shared by an Add tag field and its suggestion list: what's typed, which
/// suggestion is highlighted, and the matches from your existing tags.
@MainActor
final class TagCompleter: ObservableObject {
    @Published var text = "" { didSet { if text != oldValue { highlight = 0 } } }
    @Published var highlight = 0
    @Published var focused = false

    enum Option: Hashable { case tag(String, Int), create(String) }

    /// Existing tags that match, best first (starts-with before contains, then most
    /// used), then "Create …" when what you typed is new.
    func options(exclude: Set<String>) -> [Option] {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let lq = q.lowercased()
        let all = Library.shared.stats.byTag.filter { !exclude.contains($0.0) }
        let starts = all.filter { $0.0.lowercased().hasPrefix(lq) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        let inside = all.filter { !$0.0.lowercased().hasPrefix(lq) && $0.0.lowercased().contains(lq) }.sorted { $0.1 > $1.1 }
        var out = (starts + inside).prefix(6).map { Option.tag($0.0, $0.1) }
        let exists = Library.shared.stats.byTag.contains { $0.0.lowercased() == lq }
        if !exists { out.append(.create(q)) }
        return out
    }

    /// Grey text after the caret: the rest of the highlighted tag, if it starts with
    /// what you typed.
    func ghost(exclude: Set<String>) -> String {
        let opts = options(exclude: exclude)
        guard case .tag(let name, _)? = opts[safe: highlight] else { return "" }
        let q = text.trimmingCharacters(in: .whitespaces)
        guard name.lowercased().hasPrefix(q.lowercased()), name.count > q.count else { return "" }
        return String(name.dropFirst(q.count))
    }

    func move(_ d: Int, exclude: Set<String>) {
        let n = options(exclude: exclude).count
        guard n > 0 else { return }
        highlight = (highlight + d + n) % n
    }

    /// The name Return should add: the highlighted suggestion, or what was typed.
    func chosen(exclude: Set<String>) -> String {
        switch options(exclude: exclude)[safe: highlight] {
        case .tag(let name, _)?: return name
        case .create(let name)?: return name
        case nil: return text.trimmingCharacters(in: .whitespaces)
        }
    }
}

/// "Add tag", shaped like a tag so it lines up with them. Suggests your existing
/// tags as you type: Tab completes, ↑↓ pick, Return adds.
struct AddTagField: View {
    @ObservedObject var completer: TagCompleter
    var exclude: Set<String> = []
    let submit: (String) -> Void
    @FocusState private var focused: Bool
    @State private var hover = false

    var body: some View {
        let ghost = focused ? completer.ghost(exclude: exclude) : ""
        HStack(spacing: 3) {
            Image(systemName: "plus").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            TextField("Add tag", text: $completer.text)
                .textFieldStyle(.plain).font(.system(size: 11, weight: .medium))
                .focused($focused)
                .overlay(alignment: .leading) {
                    // The typed text, invisible, pushes the grey completion to the caret.
                    if !ghost.isEmpty {
                        (Text(completer.text).foregroundColor(.clear) + Text(ghost).foregroundColor(.secondary))
                            .font(.system(size: 11, weight: .medium)).lineLimit(1)
                            .allowsHitTesting(false)
                    }
                }
                .onSubmit { accept() }
                .onKeyPress(.tab) {
                    guard !ghost.isEmpty else { return .ignored }
                    completer.text += ghost; return .handled
                }
                .onKeyPress(.downArrow) { completer.move(1, exclude: exclude); return .handled }
                .onKeyPress(.upArrow) { completer.move(-1, exclude: exclude); return .handled }
                .onKeyPress(.escape) {
                    guard !completer.text.isEmpty else { return .ignored }
                    completer.text = ""; return .handled
                }
        }
        .padding(.horizontal, 8)
        .frame(width: focused || !completer.text.isEmpty ? 140 : 82, height: TagChip.height)
        .background(Capsule().fill(Color.primary.opacity(focused ? 0.06 : hover ? 0.05 : 0)))
        .overlay(Capsule().strokeBorder(focused ? Brand.cobalt : Color.secondary.opacity(hover ? 0.7 : 0.4),
                                        style: StrokeStyle(lineWidth: 1, dash: focused ? [] : [3, 2])))
        .contentShape(Capsule())
        .onHover { hover = $0 }
        .onTapGesture { focused = true }
        .onChange(of: focused) { _, f in completer.focused = f }
        .animation(.easeOut(duration: 0.15), value: focused)
        .help("Type a tag · Tab completes · ↑↓ pick · Return adds")
    }

    private func accept() {
        let name = completer.chosen(exclude: exclude)
        guard !name.isEmpty else { return }
        submit(name)
        completer.text = ""
        focused = true      // keep typing the next one
    }
}

/// The suggestions under an Add tag field while you type.
struct TagCompletionList: View {
    @ObservedObject var completer: TagCompleter
    var exclude: Set<String> = []
    let pick: (String) -> Void
    @ObservedObject private var colors = TagColors.shared

    var body: some View {
        let opts = completer.focused ? completer.options(exclude: exclude) : []
        if !opts.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(opts.enumerated()), id: \.element) { i, o in
                    row(o, on: i == completer.highlight)
                        .onTapGesture {
                            switch o { case .tag(let n, _): pick(n); case .create(let n): pick(n) }
                            completer.text = ""
                        }
                        .onHover { if $0 { completer.highlight = i } }
                }
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    @ViewBuilder private func row(_ o: TagCompleter.Option, on: Bool) -> some View {
        HStack(spacing: 7) {
            switch o {
            case .tag(let name, let count):
                Circle().fill(colors.color(name).color).frame(width: 8, height: 8)
                highlighted(name)
                Spacer(minLength: 4)
                Text(count.formatted()).font(.caption).monospacedDigit().foregroundStyle(on ? .white.opacity(0.8) : .secondary)
            case .create(let name):
                Image(systemName: "plus.circle.fill").font(.system(size: 10))
                Text("Create “\(name)”").lineLimit(1)
                Spacer(minLength: 4)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(on ? .white : .primary)
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? Brand.cobalt : .clear))
        .contentShape(Rectangle())
    }

    /// The tag name with the typed part in bold.
    private func highlighted(_ name: String) -> Text {
        let q = completer.text.trimmingCharacters(in: .whitespaces)
        guard let r = name.range(of: q, options: .caseInsensitive) else { return Text(name) }
        return Text(name[..<r.lowerBound]) + Text(name[r]).bold() + Text(name[r.upperBound...])
    }
}

/// A link in the inspector. Under the pointer: an underline and a copy button.
struct LinkRow: View {
    let link: String
    @State private var hover = false
    @State private var copied = false

    /// "hallmarkplus.com/shows/123" — the host alone hides which page it is.
    static func short(_ url: URL?, _ fallback: String) -> String {
        guard let url, var host = url.host else { return fallback }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let path = url.path == "/" ? "" : url.path
        return host + path
    }

    var body: some View {
        let url = URL(string: link)
        let web = url?.scheme?.hasPrefix("http") == true
        HStack(spacing: 6) {
            Button {
                if let url { NSWorkspace.shared.open(url) }
            } label: {
                Label(web ? Self.short(url, link) : link, systemImage: web ? "link" : "doc")
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(LinkTextStyle())
            .disabled(url == nil)
            .help(web ? "Open \(link)" : "Open")
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link, forType: .string)
                withAnimation(.snappy) { copied = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation { copied = false } }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(IconButtonStyle(size: 22, tint: Brand.cobalt))
            .opacity(hover || copied ? 1 : 0)
            .help("Copy link")
        }
        .font(.callout)
        .padding(.vertical, 1).padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hover ? 0.05 : 0)))
        .padding(.horizontal, -4)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .contextMenu { Button("Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link, forType: .string) } }
    }
}

/// A rounded card for one inspector section: a sentence-case title with an optional
/// count, an optional trailing control, then the content.
struct InspectorCard<Content: View, Trailing: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(title).font(.subheadline.weight(.semibold))
                if let detail { Text(detail).font(.caption).foregroundStyle(.tertiary).monospacedDigit() }
                Spacer(minLength: 0)
                trailing()
            }
            .frame(minHeight: 20)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
    }
}

extension InspectorCard where Trailing == EmptyView {
    init(title: String, detail: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, detail: detail, trailing: { EmptyView() }, content: content)
    }
}

/// A small grey capsule for a fact (dimensions, file size).
struct Pill: View {
    let text: String
    var body: some View {
        Text(text).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
    }
}

/// An icon button in the inspector's floating action bar; `prominent` is the cobalt Copy.
struct BarButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View { Bar(configuration: configuration, prominent: prominent) }

    private struct Bar: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        @State private var hover = false
        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, prominent ? 12 : 0)
                .frame(minWidth: 30, minHeight: 28)
                .foregroundStyle(prominent ? .white : hover ? Brand.cobalt : .primary)
                .background(Capsule().fill(prominent
                    ? Brand.cobalt.opacity(configuration.isPressed ? 0.8 : hover ? 0.9 : 1)
                    : Color.primary.opacity(configuration.isPressed ? 0.14 : hover ? 0.08 : 0)))
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed ? 0.95 : 1)
                .onHover { hover = $0 }
                .animation(.easeOut(duration: 0.12), value: hover)
        }
    }
}

/// Title and icon, or the icon alone when `compact`.
private struct TitleIconOrIcon: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        if compact { configuration.icon } else { HStack(spacing: 6) { configuration.icon; configuration.title } }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
