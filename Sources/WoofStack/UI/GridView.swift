import AppKit
import SwiftUI

/// The library grid. SwiftUI hosts it; AppKit's NSCollectionView does the heavy
/// lifting: reused cells, GPU-scaled thumbnails, native selection and keyboard
/// handling, and smooth scrolling through thousands of screenshots.
struct GridView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let _ = Perf.tick("GridView.body")
        if model.results.isEmpty {
            ScrollView { EmptyState().frame(maxWidth: .infinity).padding(.top, 80) }
        } else {
            ShotCollection(model: model, version: model.resultsVersion, selection: model.selection,
                           terms: model.query.highlightTerms, gridSize: model.gridSize, anchor: model.anchor)
        }
    }
}

// MARK: - Representable

struct ShotCollection: NSViewRepresentable {
    let model: AppModel
    let version: Int
    let selection: Set<Int64>
    let terms: [String]
    let gridSize: Double
    let anchor: Int64?

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator
        let scroll = HoverScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        let layout = GridLayout()
        let cv = KeyCollectionView()
        cv.collectionViewLayout = layout
        cv.backgroundColors = [.clear]
        cv.isSelectable = true
        cv.allowsMultipleSelection = true
        cv.allowsEmptySelection = true
        cv.delegate = c
        cv.register(ShotItem.self, forItemWithIdentifier: ShotItem.id)
        cv.register(DayHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, withIdentifier: DayHeader.id)
        cv.setDraggingSourceOperationMask(.copy, forLocal: false)
        cv.coordinator = c
        scroll.documentView = cv
        ScrollTest.scrollView = scroll
        c.collectionView = cv
        c.layout = layout
        c.makeDataSource()

        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.didScroll), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: scroll, queue: .main) { _ in
            MainActor.assumeIsolated { scroll.setHovered(nil); scroll.live = true }
        }
        NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: scroll, queue: .main) { _ in
            MainActor.assumeIsolated { scroll.live = false; scroll.updateHover() }
        }
        NotificationCenter.default.addObserver(forName: .woofStackTagColorsChanged, object: nil, queue: .main) { [weak c] _ in
            MainActor.assumeIsolated { c?.refreshVisible() }
        }
        DispatchQueue.main.async { cv.window?.makeFirstResponder(cv) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.layout?.target = CGFloat(gridSize)
        c.apply(version: version, sections: model.sections, terms: terms)
        c.syncSelection(selection, anchor: anchor)
    }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDelegate {
        let model: AppModel
        weak var collectionView: KeyCollectionView?
        weak var layout: GridLayout?
        private var dataSource: NSCollectionViewDiffableDataSource<Date, Int64>?
        private var shots: [Int64: Shot] = [:]
        private var titles: [Date: (String, Int)] = [:]
        private var sectionIDs: [Date] = []
        private var appliedVersion = -1
        private var terms: [String] = []
        private var syncing = false
        private var lastAnchor: Int64?

        init(model: AppModel) { self.model = model }

        func makeDataSource() {
            guard let cv = collectionView else { return }
            let ds = NSCollectionViewDiffableDataSource<Date, Int64>(collectionView: cv) { [weak self] cv, ip, id in
                let item = cv.makeItem(withIdentifier: ShotItem.id, for: ip) as! ShotItem
                if let self, let s = self.shots[id] { item.configure(s, terms: self.terms) }
                return item
            }
            ds.supplementaryViewProvider = { [weak self] cv, kind, ip in
                let h = cv.makeSupplementaryView(ofKind: kind, withIdentifier: DayHeader.id, for: ip) as! DayHeader
                if let self, let sid = self.sectionIDs[safe: ip.section], let t = self.titles[sid] { h.set(title: t.0, count: t.1) }
                return h
            }
            dataSource = ds
        }

        func apply(version: Int, sections: [DaySection], terms newTerms: [String]) {
            let termsChanged = newTerms != terms
            terms = newTerms
            guard version != appliedVersion else {
                if termsChanged { refreshVisible() }
                return
            }
            appliedVersion = version
            Perf.measure("Grid.apply") {
                let old = shots
                var map: [Int64: Shot] = [:]
                map.reserveCapacity(old.count + 16)
                var snap = NSDiffableDataSourceSnapshot<Date, Int64>()
                titles = [:]
                for sec in sections {
                    snap.appendSections([sec.id])
                    snap.appendItems(sec.shots.map(\.id), toSection: sec.id)
                    titles[sec.id] = (sec.title, sec.shots.count)
                    for s in sec.shots { map[s.id] = s }
                }
                shots = map
                sectionIDs = sections.map(\.id)
                let before = dataSource?.snapshot().numberOfItems ?? 0
                let small = before > 0 && abs(before - snap.numberOfItems) <= 12
                dataSource?.apply(snap, animatingDifferences: small)
                // Same ids, new content (finished sniffing, renamed…): update visible cells in place.
                for item in collectionView?.visibleItems() ?? [] {
                    guard let item = item as? ShotItem, let id = item.shotID, let s = map[id] else { continue }
                    if old[id] != s || termsChanged { item.configure(s, terms: terms) }
                }
                refreshHeaders()
            }
        }

        func refreshVisible() {
            for item in collectionView?.visibleItems() ?? [] {
                guard let item = item as? ShotItem, let id = item.shotID, let s = shots[id] else { continue }
                item.configure(s, terms: terms)
            }
        }

        private func refreshHeaders() {
            guard let cv = collectionView else { return }
            let kind = NSCollectionView.elementKindSectionHeader
            for ip in cv.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
                guard let h = cv.supplementaryView(forElementKind: kind, at: ip) as? DayHeader,
                      let sid = sectionIDs[safe: ip.section], let t = titles[sid] else { continue }
                h.set(title: t.0, count: t.1)
            }
        }

        // Selection: model → view
        func syncSelection(_ wanted: Set<Int64>, anchor: Int64?) {
            guard let cv = collectionView, let ds = dataSource else { return }
            let current = Set(cv.selectionIndexPaths.compactMap { ds.itemIdentifier(for: $0) })
            if current != wanted {
                syncing = true
                cv.selectionIndexPaths = Set(wanted.compactMap { ds.indexPath(for: $0) })
                syncing = false
            }
            if let anchor, anchor != lastAnchor, let ip = ds.indexPath(for: anchor) {
                lastAnchor = anchor
                if !cv.indexPathsForVisibleItems().contains(ip) {
                    cv.scrollToItems(at: [ip], scrollPosition: .nearestHorizontalEdge)
                }
            }
        }

        // Selection: view → model
        private func pushSelection(added: Set<IndexPath>) {
            guard !syncing, let cv = collectionView, let ds = dataSource else { return }
            let ids = Set(cv.selectionIndexPaths.compactMap { ds.itemIdentifier(for: $0) })
            if ids != model.selection { model.selection = ids }
            if let ip = added.first, let id = ds.itemIdentifier(for: ip) {
                lastAnchor = id
                model.anchor = id
                if model.previewID != nil { model.previewID = id }
            }
        }

        func collectionView(_ cv: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { pushSelection(added: indexPaths) }
        func collectionView(_ cv: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { pushSelection(added: []) }

        // Drag out
        func collectionView(_ cv: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool { true }
        func collectionView(_ cv: NSCollectionView, pasteboardWriterForItemAt ip: IndexPath) -> NSPasteboardWriting? {
            guard let id = dataSource?.itemIdentifier(for: ip), let s = shots[id] else { return nil }
            return s.url as NSURL
        }

        func id(at ip: IndexPath) -> Int64? { dataSource?.itemIdentifier(for: ip) }

        @objc func didScroll() { Perf.scrolled() }

        func doubleClicked(_ ip: IndexPath) {
            guard let id = id(at: ip) else { return }
            model.selection = [id]; model.anchor = id; model.previewID = id
        }

        func menu(for ip: IndexPath?) -> NSMenu? {
            guard let ip, let id = id(at: ip) else { return nil }
            if !model.selection.contains(id) { model.selection = [id]; model.anchor = id }
            return ShotMenu.make(ids: Array(model.selection), anchor: collectionView?.item(at: ip)?.view)
        }
    }
}

// MARK: - Collection view with our keys

final class KeyCollectionView: NSCollectionView {
    weak var coordinator: ShotCollection.Coordinator?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with e: NSEvent) {
        let model = AppModel.shared
        let cmd = e.modifierFlags.contains(.command)
        switch e.keyCode {
        case 49: // space
            if model.previewID != nil { model.previewID = nil } else if let f = model.focused { model.previewID = f.id }
        case 36, 76: model.open(model.selectedShots)
        case 53:
            if model.previewID != nil { model.previewID = nil } else { deselectAll(nil); model.selection = [] }
        case 51, 117 where cmd: model.trashSelection()
        case 17 where model.previewID != nil: NotificationCenter.default.post(name: .woofStackToggleText, object: nil) // T
        // In the preview ← → step through the results in order (not around the grid), ↑ ↓ do nothing.
        case 123 where model.previewID != nil: model.previewStep(-1)
        case 124 where model.previewID != nil: model.previewStep(1)
        case 125, 126 where model.previewID != nil: break
        default: super.keyDown(with: e)
        }
    }

    override func indexPathForItem(at point: NSPoint) -> IndexPath? {
        (collectionViewLayout as? GridLayout)?.indexPath(at: point) ?? super.indexPathForItem(at: point)
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let ip = indexPathForItem(at: convert(e.locationInWindow, from: nil))
        super.mouseDown(with: e)
        if e.clickCount == 2, let ip { coordinator?.doubleClicked(ip) }
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        return coordinator?.menu(for: indexPathForItem(at: convert(e.locationInWindow, from: nil)))
    }
}

extension Notification.Name {
    static let woofStackToggleText = Notification.Name("WoofStackToggleText")
}

// MARK: - Layout

/// Flow layout that fills each row evenly around a target thumbnail width.
/// Grid with sticky day headers. Frames are computed once per data or width change;
/// scrolling only re-pins the headers (a flow layout with pinned headers re-runs its
/// whole layout, all 5,000 items, on every scroll frame).
final class GridLayout: NSCollectionViewLayout {
    var target: CGFloat = 210 { didSet { if abs(oldValue - target) > 0.5 { invalidateLayout() } } }

    private let spacing: CGFloat = 16, lineSpacing: CGFloat = 18, headerH: CGFloat = 38
    private let inset = NSEdgeInsets(top: 4, left: 20, bottom: 20, right: 20)

    private struct Section { var headerY: CGFloat; var itemsY: CGFloat; var count: Int; var endY: CGFloat }
    private var sections: [Section] = []
    private var cols = 1
    private var item = CGSize(width: 200, height: 200)
    private var width: CGFloat = 0
    private var contentHeight: CGFloat = 0
    private var dirty = true
    private var lastHeaders: Set<IndexPath> = []

    private var viewWidth: CGFloat {
        collectionView?.enclosingScrollView?.contentView.bounds.width ?? collectionView?.bounds.width ?? 800
    }

    override func prepare() {
        super.prepare()
        guard let cv = collectionView else { return }
        // Also rebuild when the data's shape no longer matches what we measured: a search
        // can swap the results without an invalidation that says the counts changed.
        let ns = cv.numberOfSections
        if !dirty, ns != sections.count || (0..<ns).contains(where: { cv.numberOfItems(inSection: $0) != sections[$0].count }) { dirty = true }
        guard dirty || abs(viewWidth - width) > 0.5 else { return }
        Perf.measure("GridLayout.prepare") {
            dirty = false
            width = viewWidth
            let avail = width - inset.left - inset.right
            cols = max(1, Int((avail + spacing) / (target + spacing)))
            let w = max(80, floor((avail - spacing * CGFloat(cols - 1)) / CGFloat(cols)) - 0.5)
            item = CGSize(width: w, height: floor(w * 0.72) + 44)
            var y: CGFloat = 0
            sections = (0..<cv.numberOfSections).map { s in
                let n = cv.numberOfItems(inSection: s)
                let headerY = y
                let itemsY = y + headerH + inset.top
                let rows = (n + cols - 1) / cols
                let itemsH = rows > 0 ? CGFloat(rows) * item.height + CGFloat(rows - 1) * lineSpacing : 0
                y = itemsY + itemsH + inset.bottom
                return Section(headerY: headerY, itemsY: itemsY, count: n, endY: y)
            }
            contentHeight = y
        }
    }

    override var collectionViewContentSize: NSSize { NSSize(width: width, height: contentHeight) }

    // MARK: Invalidation

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool { true }

    override func invalidationContext(forBoundsChange newBounds: NSRect) -> NSCollectionViewLayoutInvalidationContext {
        let ctx = super.invalidationContext(forBoundsChange: newBounds)
        if abs(newBounds.width - width) > 0.5 { dirty = true; return ctx }
        // A plain scroll: only the headers near the top move.
        let ns = collectionView?.numberOfSections ?? 0
        let now = headerPaths(in: newBounds).filter { $0.section < ns }
        let paths = now.union(lastHeaders.filter { $0.section < ns })
        lastHeaders = now
        if !paths.isEmpty { ctx.invalidateSupplementaryElements(ofKind: NSCollectionView.elementKindSectionHeader, at: paths) }
        return ctx
    }

    override func invalidateLayout(with context: NSCollectionViewLayoutInvalidationContext) {
        if context.invalidateEverything || context.invalidateDataSourceCounts { dirty = true }
        super.invalidateLayout(with: context)
    }

    override func invalidateLayout() { dirty = true; super.invalidateLayout() }

    // MARK: Attributes

    private func frame(_ ip: IndexPath) -> NSRect {
        let sec = sections[ip.section]
        let row = ip.item / cols, col = ip.item % cols
        return NSRect(x: inset.left + CGFloat(col) * (item.width + spacing),
                      y: sec.itemsY + CGFloat(row) * (item.height + lineSpacing),
                      width: item.width, height: item.height)
    }

    private var pinTop: CGFloat {
        guard let sv = collectionView?.enclosingScrollView else { return 0 }
        return sv.contentView.bounds.minY + sv.contentView.contentInsets.top
    }

    private func headerFrame(_ s: Int) -> NSRect {
        let sec = sections[s]
        let y = min(max(sec.headerY, pinTop), sec.endY - headerH - inset.bottom)
        return NSRect(x: 0, y: max(sec.headerY, y), width: width, height: headerH)
    }

    /// First section whose bottom is below `y` (sections are sorted).
    private func firstSection(below y: CGFloat) -> Int {
        var lo = 0, hi = sections.count
        while lo < hi { let mid = (lo + hi) / 2; if sections[mid].endY <= y { lo = mid + 1 } else { hi = mid } }
        return lo
    }

    private func headerPaths(in rect: NSRect) -> Set<IndexPath> {
        guard !sections.isEmpty else { return [] }
        let top = rect.minY + (collectionView?.enclosingScrollView?.contentView.contentInsets.top ?? 0)
        let s = firstSection(below: top)
        return Set((max(0, s - 1)...min(sections.count - 1, s + 1)).map { IndexPath(item: 0, section: $0) })
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        guard !sections.isEmpty, sections.count == collectionView?.numberOfSections else { return [] }
        var out: [NSCollectionViewLayoutAttributes] = []
        var s = firstSection(below: rect.minY)
        let rowH = item.height + lineSpacing
        while s < sections.count, sections[s].headerY < rect.maxY {
            let sec = sections[s]
            if let h = layoutAttributesForSupplementaryView(ofKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: s)) {
                out.append(h)
            }
            let firstRow = max(0, Int(floor((rect.minY - sec.itemsY) / rowH)))
            let lastRow = Int(floor((rect.maxY - sec.itemsY) / rowH))
            if lastRow >= firstRow {
                let a = firstRow * cols, b = min(sec.count, (lastRow + 1) * cols)
                if a < b {
                    for i in a..<b {
                        let attr = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: i, section: s))
                        attr.frame = frame(IndexPath(item: i, section: s))
                        out.append(attr)
                    }
                }
            }
            s += 1
        }
        return out
    }

    /// The item under a point, straight from the grid math. (NSCollectionView's own
    /// indexPathForItem(at:) comes back empty with a custom layout like this one.)
    func indexPath(at p: NSPoint) -> IndexPath? {
        guard !sections.isEmpty else { return nil }
        let s = firstSection(below: p.y)
        guard s < sections.count else { return nil }
        let sec = sections[s]
        guard p.y >= sec.itemsY else { return nil }
        let row = Int((p.y - sec.itemsY) / (item.height + lineSpacing))
        let col = Int((p.x - inset.left) / (item.width + spacing))
        guard col >= 0, col < cols else { return nil }
        let ip = IndexPath(item: row * cols + col, section: s)
        guard ip.item < sec.count, frame(ip).contains(p) else { return nil }
        return ip
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.section < sections.count, indexPath.item < sections[indexPath.section].count else { return nil }
        let attr = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
        attr.frame = frame(indexPath)
        return attr
    }

    override func layoutAttributesForSupplementaryView(ofKind kind: NSCollectionView.SupplementaryElementKind, at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard kind == NSCollectionView.elementKindSectionHeader, indexPath.section < sections.count else { return nil }
        let attr = NSCollectionViewLayoutAttributes(forSupplementaryViewOfKind: kind, with: indexPath)
        attr.frame = headerFrame(indexPath.section)
        attr.zIndex = 10
        return attr
    }
}

/// One tracking area for the whole grid, fixed to the scroll view so it never moves
/// while content scrolls. Hover goes to the cell under the pointer.
final class HoverScrollView: NSScrollView {
    var live = false
    private weak var hovered: ShotCellView?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingAreas.isEmpty {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
    }

    /// AppKit re-asks for the cursor on every scroll frame. Setting it again re-registers
    /// the cursor image with the window server, which is slow, and very slow with
    /// accessibility pointer settings. Only set it when it actually changes.
    override func cursorUpdate(with event: NSEvent) {
        if NSCursor.current != NSCursor.arrow { NSCursor.arrow.set() }
    }

    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); if !live { updateHover() } }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); setHovered(nil) }

    func updateHover() {
        guard let cv = documentView as? NSCollectionView, let window else { setHovered(nil); return }
        let p = cv.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard cv.visibleRect.contains(p), let ip = cv.indexPathForItem(at: p),
              let cell = cv.item(at: ip)?.view as? ShotCellView else { setHovered(nil); return }
        setHovered(cell)
    }

    func setHovered(_ cell: ShotCellView?) {
        guard cell !== hovered else { return }
        hovered?.setHover(false)
        hovered = cell
        cell?.setHover(true)
        toolTip = cell?.fileName
    }
}

// MARK: - Header

final class DayHeader: NSView, NSCollectionViewElement {
    static let id = NSUserInterfaceItemIdentifier("DayHeader")
    private let title = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let bg = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Solid, not a live blur: a within-window blur re-renders every scroll frame.
        bg.wantsLayer = true
        bg.autoresizingMask = [.width, .height]; bg.frame = bounds
        addSubview(bg)
        title.font = .systemFont(ofSize: 15, weight: .bold)
        count.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        count.textColor = .tertiaryLabelColor
        title.lineBreakMode = .byTruncatingTail
        for v in [title, count] { addSubview(v) }
    }

    @objc(preferredLayoutAttributesFittingAttributes:) func preferredLayoutAttributesFitting(_ a: NSCollectionViewLayoutAttributes) -> NSCollectionViewLayoutAttributes { a }

    override func layout() {
        super.layout()
        place()
    }

    /// Sizes the labels from their text. (intrinsicContentSize can be stale on a reused
    /// header whose text just changed, which clipped "Today" and the count.)
    private func place() {
        func fit(_ f: NSTextField) -> NSSize {
            let s = f.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 100)) ?? f.attributedStringValue.size()
            return NSSize(width: ceil(s.width) + 4, height: ceil(s.height))
        }
        let ts = fit(title), cs = fit(count)
        let y = floor((bounds.height - ts.height) / 2) - 2      // not flipped: lift slightly toward the top
        let maxTitle = max(0, bounds.width - 20 - 8 - cs.width - 20)
        title.frame = NSRect(x: 20, y: y, width: min(ts.width, maxTitle), height: ts.height)
        count.frame = NSRect(x: title.frame.maxX + 6, y: y + floor((ts.height - cs.height) / 2) - 1, width: cs.width, height: cs.height)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateBG() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateBG() }
    private func updateBG() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            bg.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.97).cgColor
        }
    }

    func set(title t: String, count n: Int) {
        title.stringValue = t
        count.stringValue = n.formatted()
        place()
    }
}

// MARK: - Cell

/// A grid cell built from layers: the thumbnail is a CALayer scaled by the GPU, the
/// shadow has an explicit path (no offscreen pass), nothing draws on the CPU per frame.
final class ShotItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("ShotItem")
    private(set) var shotID: Int64?
    private var cell: ShotCellView { view as! ShotCellView }
    private var loadOp: Operation?

    override func loadView() { view = ShotCellView() }

    override var isSelected: Bool { didSet { cell.selected = isSelected } }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadOp?.cancel(); loadOp = nil
        cell.setImage(nil)
        cell.setHover(false)
        shotID = nil
    }

    func configure(_ s: Shot, terms: [String]) {
        Perf.measure("ShotItem.configure") { configureBody(s, terms: terms) }
    }

    private func configureBody(_ s: Shot, terms: [String]) {
        let sameShot = shotID == s.id
        shotID = s.id
        cell.update(s, terms: terms)
        if let img = Thumbnails.shared.cached(s) {
            cell.setImage(img)
        } else {
            if !sameShot { cell.setImage(nil) }
            loadOp?.cancel()
            let id = s.id
            loadOp = Thumbnails.shared.load(s) { [weak self] img in
                guard let self, self.shotID == id else { return }
                self.cell.setImage(img, fade: true)
            }
        }
    }
}

final class ShotCellView: NSView {
    private let card = CALayer()
    private let thumb = CALayer()
    private let highlight = CAShapeLayer()
    private let ring = CALayer()
    private let dots = CALayer()          // coloured tag dots, Finder-style
    private var dotColors: [NSColor] = []
    private let title = NSTextField(labelWithString: "")
    private let meta = NSTextField(labelWithString: "")
    private let appIcon = NSImageView()
    private let chip = ChipView()
    private let star = BadgeView(symbol: "star.fill", color: .systemYellow)
    private let lock = BadgeView(symbol: "lock.fill", color: .systemRed)
    private let pending = NSTextField(labelWithString: " Sniffing… ")
    private var aspect: CGFloat = 1.6
    private var boxes: [TextBox] = []
    private var terms: [String] = []
    private var hovering = false
    private(set) var fileName = ""
    private static var pendingSize = CGSize.zero

    /// True while the user is scrolling: hover effects pause so cells sliding under the
    /// cursor don't animate shadows on every frame.

    var selected = false {
        didSet {
            guard selected != oldValue else { return }
            updateColors()
            title.textColor = selected ? NSColor(Brand.cobalt) : .labelColor
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        card.cornerRadius = 12; card.cornerCurve = .continuous
        thumb.contentsGravity = .resizeAspect
        thumb.minificationFilter = .trilinear
        thumb.shadowOpacity = 0.16; thumb.shadowRadius = 4; thumb.shadowOffset = CGSize(width: 0, height: 2)
        thumb.shadowColor = NSColor.black.cgColor
        let lime = NSColor(Brand.lime)
        highlight.fillColor = lime.withAlphaComponent(0.38).cgColor
        highlight.strokeColor = lime.cgColor
        highlight.lineWidth = 1.5
        ring.cornerRadius = 12; ring.cornerCurve = .continuous
        ring.borderColor = NSColor(Brand.cobalt).cgColor
        for l in [card, thumb, highlight, ring, dots] { layer?.addSublayer(l) }

        title.font = .systemFont(ofSize: 12, weight: .semibold); title.lineBreakMode = .byTruncatingTail
        meta.font = .systemFont(ofSize: 11); meta.textColor = .secondaryLabelColor; meta.lineBreakMode = .byTruncatingTail
        pending.font = .systemFont(ofSize: 10, weight: .semibold); pending.textColor = .secondaryLabelColor
        pending.drawsBackground = true; pending.backgroundColor = .windowBackgroundColor
        appIcon.imageScaling = .scaleProportionallyUpOrDown
        for v in [title, meta, appIcon, chip, star, lock, pending] as [NSView] { addSubview(v) }
        if Self.pendingSize == .zero { Self.pendingSize = pending.fittingSize }
        // One tracking area that follows the visible rect: never rebuilt while scrolling.
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// The layout decides the size. Without this, NSCollectionView runs Auto Layout on
    /// every cell that scrolls into view to ask whether it wants another size.
    @objc(preferredLayoutAttributesFittingAttributes:) func preferredLayoutAttributesFitting(_ a: NSCollectionViewLayoutAttributes) -> NSCollectionViewLayoutAttributes { a }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateColors() }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            card.backgroundColor = NSColor.labelColor.withAlphaComponent(hovering ? 0.085 : 0.045).cgColor
        }
        ring.borderWidth = selected ? 3 : 0
    }

    func update(_ s: Shot, terms t: [String]) {
        aspect = s.aspect
        boxes = s.boxes
        terms = t
        title.stringValue = s.displayTitle
        let time = s.created.formatted(date: .omitted, time: .shortened)
        meta.stringValue = s.app.isEmpty ? time : "\(s.app) · \(time)"
        appIcon.image = AppCatalog.shared.icon(forBundle: s.bundleID)
        appIcon.isHidden = appIcon.image == nil
        chip.isHidden = s.category == .other || s.status == .pending
        chip.kind = s.category
        star.isHidden = !s.favorite
        lock.isHidden = !s.sensitive
        pending.isHidden = s.status != .pending
        let colors = TagColors.shared
        let newDots = (s.tags + s.learned).reduce(into: [TagColor]()) { acc, t in
            let c = colors.color(t); if c != .none, !acc.contains(c) { acc.append(c) }
        }.prefix(4).map(\.nsColor)
        if newDots != dotColors {
            dotColors = newDots
            dots.sublayers = newDots.map { c in
                let d = CALayer(); d.backgroundColor = c.cgColor; d.cornerRadius = 4.5
                d.borderWidth = 1; d.borderColor = NSColor.windowBackgroundColor.cgColor
                return d
            }
        }
        fileName = s.fileName   // shown by HoverScrollView: a per-cell toolTip is a tracking area that moves every frame
        needsLayout = true
    }

    func setImage(_ img: NSImage?, fade: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumb.contents = img.flatMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        thumb.shadowOpacity = img == nil ? 0 : (hovering ? 0.28 : 0.16)
        CATransaction.commit()
        if fade {
            let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = 0.18
            thumb.add(a, forKey: "fade")
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let w = bounds.width
        let boxH = floor(w * 0.72)
        card.frame = CGRect(x: 0, y: 0, width: w, height: boxH)
        ring.frame = card.frame
        let inner = card.frame.insetBy(dx: 10, dy: 10)
        var iw = inner.width, ih = iw / aspect
        if ih > inner.height { ih = inner.height; iw = ih * aspect }
        let fit = CGRect(x: inner.midX - iw / 2, y: inner.midY - ih / 2, width: iw, height: ih).integral
        thumb.frame = fit
        thumb.shadowPath = CGPath(rect: thumb.bounds, transform: nil)
        highlight.frame = fit
        highlight.path = highlightPath(in: fit.size)

        chip.frame = CGRect(origin: CGPoint(x: 8, y: 8), size: chip.size)
        var bx = w - 8
        for b in [star, lock] where !b.isHidden { bx -= 18; b.frame = CGRect(x: bx, y: 8, width: 18, height: 18); bx -= 4 }
        if !pending.isHidden { pending.frame = CGRect(origin: CGPoint(x: 8, y: 8), size: Self.pendingSize) }

        let textY = boxH + 7
        let iconW: CGFloat = appIcon.isHidden ? 0 : 17
        // Overlapping dots, like Finder's tag dots.
        let dotsW: CGFloat = dotColors.isEmpty ? 0 : CGFloat(dotColors.count - 1) * 6 + 9
        dots.frame = CGRect(x: w - 4 - dotsW, y: textY + 3.5, width: dotsW, height: 9)
        for (i, d) in (dots.sublayers ?? []).enumerated() { d.frame = CGRect(x: CGFloat(i) * 6, y: 0, width: 9, height: 9) }
        title.frame = CGRect(x: 4, y: textY, width: w - 8 - (dotsW > 0 ? dotsW + 4 : 0), height: 16)
        appIcon.frame = CGRect(x: 4, y: textY + 18, width: 13, height: 13)
        meta.frame = CGRect(x: 4 + iconW, y: textY + 17, width: w - 8 - iconW, height: 15)
        CATransaction.commit()
    }

    /// Lime boxes over the searched words, drawn on the GPU.
    private func highlightPath(in size: CGSize) -> CGPath? {
        guard !terms.isEmpty else { return nil }
        let path = CGMutablePath()
        for b in boxes {
            let folded = b.text.folded
            guard let term = terms.first(where: { folded.contains($0) }) else { continue }
            let y = (1 - b.y - b.h) * size.height   // flipped view: y grows down; Vision's grows up
            var r = CGRect(x: b.x * size.width, y: y, width: b.w * size.width, height: b.h * size.height)
            if let range = folded.range(of: term), folded.count > term.count + 2 {
                let start = CGFloat(folded.distance(from: folded.startIndex, to: range.lowerBound)) / CGFloat(folded.count)
                let len = CGFloat(term.count) / CGFloat(folded.count)
                r = CGRect(x: r.minX + r.width * start, y: r.minY, width: max(r.width * len, 6), height: r.height)
            }
            path.addRoundedRect(in: r.insetBy(dx: -3, dy: -2.5), cornerWidth: 3, cornerHeight: 3)
        }
        return path
    }

    /// Driven by HoverScrollView: cells have no tracking areas of their own, because
    /// tracking areas that move under the pointer make AppKit reset the cursor on every
    /// scroll frame (and with accessibility cursors that re-renders the cursor image).
    func setHover(_ h: Bool) {
        guard h != hovering else { return }
        hovering = h
        CATransaction.begin(); CATransaction.setAnimationDuration(0.15)
        thumb.shadowRadius = h ? 9 : 4
        if thumb.contents != nil { thumb.shadowOpacity = h ? 0.28 : 0.16 }
        updateColors()
        CATransaction.commit()
    }

    // The collection view handles clicks and drags.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class ChipView: NSView {
    var kind: ShotCategory = .other { didSet { if kind != oldValue { refresh() } } }
    private let icon = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 9
        icon.contentTintColor = .white
        icon.symbolConfiguration = .init(pointSize: 9, weight: .bold)
        addSubview(icon)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    let size = NSSize(width: 24, height: 18)
    override var fittingSize: NSSize { size }

    private func refresh() {
        layer?.backgroundColor = NSColor(kind.color).cgColor
        icon.image = NSImage(systemSymbolName: kind.symbol, accessibilityDescription: kind.title)
        needsLayout = true
    }

    override func layout() { super.layout(); icon.frame = bounds.insetBy(dx: 5, dy: 3) }
}

final class BadgeView: NSView {
    init(symbol: String, color: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.backgroundColor = color.cgColor
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
        icon.contentTintColor = .white
        icon.symbolConfiguration = .init(pointSize: 8, weight: .bold)
        icon.frame = NSRect(x: 4, y: 4, width: 10, height: 10)
        addSubview(icon)
    }
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Context menu

enum ShotMenu {
    @MainActor static weak var last: NSMenu?

    /// Right-click on screenshots. `anchor` is the clicked cell (for the Share picker).
    @MainActor static func make(ids: [Int64], anchor: NSView? = nil) -> NSMenu {
        let lib = Library.shared, model = AppModel.shared
        let shots = ids.compactMap { lib.shot($0) }
        let one = shots.count == 1
        let m = NSMenu()
        m.autoenablesItems = false
        func icon(_ item: NSMenuItem, _ symbol: String) { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }

        icon(m.add("Quick Look", key: " ", mods: []) { if let s = shots.first { model.selection = [s.id]; model.anchor = s.id; model.previewID = s.id } }, "eye")
        icon(m.add("Open in Preview", key: "o") { model.openInPreview(shots) }, "pencil.tip.crop.circle")
        if let first = shots.first {
            let apps = NSWorkspace.shared.urlsForApplications(toOpen: first.url)
            let sub = NSMenu(); sub.autoenablesItems = false
            let def = NSWorkspace.shared.urlForApplication(toOpen: first.url)
            for app in apps.prefix(12) {
                let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
                let item = sub.add(app == def ? "\(name) (default)" : name) { model.open(shots, with: app) }
                let img = NSWorkspace.shared.icon(forFile: app.path); img.size = NSSize(width: 16, height: 16)
                item.image = img
            }
            let openWith = NSMenuItem(title: "Open With", action: nil, keyEquivalent: ""); openWith.submenu = sub
            icon(openWith, "arrow.up.forward.app")
            m.addItem(openWith)
        }
        icon(m.add("Show in Finder", key: "r", mods: [.command, .shift]) { model.reveal(shots) }, "folder")
        m.addItem(.separator())

        icon(m.add(one ? "Copy Image" : "Copy \(shots.count) Images", key: "c") { model.copyImages(shots); Toaster.shared.show(.copied("Copied")) }, "doc.on.doc")
        icon(m.add("Copy Text", key: "c", mods: [.command, .shift], enabled: shots.contains { !$0.text.isEmpty }) { model.copyText(shots); Toaster.shared.show(.copied("Text copied")) }, "text.viewfinder")
        icon(m.add("Share…") {
            let picker = NSSharingServicePicker(items: shots.map { $0.url as NSURL })
            if let v = anchor, v.window != nil { picker.show(relativeTo: v.bounds, of: v, preferredEdge: .maxY) }
        }, "square.and.arrow.up")
        m.addItem(.separator())

        let fav = shots.allSatisfy(\.favorite)
        icon(m.add(fav ? "Unfavorite" : "Favorite", key: "l") { lib.toggleFavorite(ids) }, fav ? "star.slash" : "star")
        m.addItem(tagsItem(shots: shots, ids: ids))
        let kinds = NSMenu(); kinds.autoenablesItems = false
        for k in ShotCategory.allCases {
            let item = kinds.add(k.title) { lib.setCategory(k, for: ids) }
            item.image = NSImage(systemSymbolName: k.symbol, accessibilityDescription: nil)
            item.state = shots.allSatisfy { $0.category == k } ? .on : .off
        }
        let kindItem = NSMenuItem(title: "Kind", action: nil, keyEquivalent: ""); kindItem.submenu = kinds
        icon(kindItem, "square.grid.2x2")
        m.addItem(kindItem)
        m.addItem(.separator())
        icon(m.add(one ? "Tidy Up" : "Tidy Up \(shots.count)", key: "t") { let n = lib.tidy(ids); if n > 0 { Toaster.shared.show(.tidied(n)) } }, "wand.and.sparkles")
        icon(m.add("Sniff Again") { lib.reanalyze(ids) }, "arrow.clockwise")
        let sensitive = shots.allSatisfy(\.sensitive)
        icon(m.add(sensitive ? "Mark as Not Sensitive" : "Mark as Sensitive") { lib.setSensitive(!sensitive, for: ids) },
             sensitive ? "lock.open" : "lock")
        m.addItem(.separator())
        icon(m.add("Move to Trash", key: "\u{8}") { model.selection = Set(ids); model.trashSelection() }, "trash")
        last = m
        return m
    }

    /// Tags ▸ every tag you use, ticked when all the selected shots have it, plus New Tag….
    @MainActor private static func tagsItem(shots: [Shot], ids: [Int64]) -> NSMenuItem {
        let lib = Library.shared
        let sub = NSMenu(); sub.autoenablesItems = false
        for (tag, _) in lib.stats.byTag {
            let all = shots.allSatisfy { $0.tags.contains(tag) }
            let item = sub.add(tag) {
                if all { for id in ids { lib.removeTag(tag, from: id) } } else { lib.addTag(tag, to: ids) }
            }
            item.state = all ? .on : (shots.contains { $0.tags.contains(tag) } ? .mixed : .off)
            item.image = TagColors.shared.color(tag).swatch
        }
        if !lib.stats.byTag.isEmpty { sub.addItem(.separator()) }
        sub.add("New Tag…") {
            if let t = promptForTag() { lib.addTag(t, to: ids) }
        }
        let item = NSMenuItem(title: "Tags", action: nil, keyEquivalent: ""); item.submenu = sub
        item.image = NSImage(systemSymbolName: "tag", accessibilityDescription: nil)
        return item
    }

    @MainActor static func promptForTag() -> String? {
        let a = NSAlert()
        a.messageText = "New Tag"
        a.informativeText = "The hound learns from it and suggests it for similar screenshots."
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        f.placeholderString = "e.g. invoices"
        let completion = TagFieldCompletion()
        f.delegate = completion
        a.accessoryView = f
        a.addButton(withTitle: "Add"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        let answer = a.runModal()
        withExtendedLifetime(completion) {}
        guard answer == .alertFirstButtonReturn else { return nil }
        let t = f.stringValue.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }
}

/// Suggests your existing tags in a plain text field (the system completion list):
/// it opens as you type; ↑↓ pick, Return takes it.
@MainActor
final class TagFieldCompletion: NSObject, NSTextFieldDelegate {
    private var completing = false
    private var lastLength = 0

    func controlTextDidChange(_ note: Notification) {
        guard let editor = note.userInfo?["NSFieldEditor"] as? NSTextView else { return }
        let len = editor.string.count
        defer { lastLength = len }
        // Only while typing forward: completing after a delete would undo the delete.
        guard !completing, len > lastLength, len > 0 else { return }
        completing = true
        editor.complete(nil)
        completing = false
    }

    func control(_ control: NSControl, textView: NSTextView, completions words: [String],
                 forPartialWordRange range: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String] {
        let q = textView.string.lowercased()
        let tags = Library.shared.stats.byTag
        let starts = tags.filter { $0.0.lowercased().hasPrefix(q) }.sorted { $0.1 > $1.1 }.map(\.0)
        // "Contains" matches only make sense when the whole field is one word.
        let inside = range.location > 0 ? [] : tags.filter { !$0.0.lowercased().hasPrefix(q) && $0.0.lowercased().contains(q) }.map(\.0)
        index.pointee = -1    // suggest, don't fill in until picked
        // The list replaces the partial *word*; tags can have spaces, so hand back
        // just the part after the word's start.
        let prefixLen = range.location
        return (starts + inside).prefix(8).compactMap { t in
            prefixLen == 0 ? t : (t.count > prefixLen ? String(t.dropFirst(prefixLen)) : nil)
        }
    }
}

final class ClosureItem: NSMenuItem {
    var run: (() -> Void)?
    @objc func fire() { run?() }
}

extension NSMenu {
    @discardableResult
    func add(_ title: String, key: String = "", mods: NSEvent.ModifierFlags = .command, enabled: Bool = true, _ run: @escaping () -> Void) -> NSMenuItem {
        // Shortcuts are shown for discoverability; the main menu and grid handle the keys.
        let item = ClosureItem(title: title, action: #selector(ClosureItem.fire), keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = item
        item.run = run
        item.isEnabled = enabled
        addItem(item)
        return item
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - Highlights (SwiftUI: inspector, preview, Quick Find)

/// Glowing lime boxes over the words you searched for, right inside the image.
struct HighlightOverlay: View {
    let boxes: [TextBox]
    let terms: [String]

    var body: some View {
        if terms.isEmpty { Color.clear } else {
            Canvas { ctx, size in
                for b in boxes {
                    let folded = b.text.folded
                    guard let term = terms.first(where: { folded.contains($0) }) else { continue }
                    var r = CGRect(x: b.x * size.width, y: (1 - b.y - b.h) * size.height, width: b.w * size.width, height: b.h * size.height)
                    if let range = folded.range(of: term), folded.count > term.count + 2 {
                        let start = CGFloat(folded.distance(from: folded.startIndex, to: range.lowerBound)) / CGFloat(folded.count)
                        let len = CGFloat(term.count) / CGFloat(folded.count)
                        r = CGRect(x: r.minX + r.width * start, y: r.minY, width: max(r.width * len, 6), height: r.height)
                    }
                    let path = Path(roundedRect: r.insetBy(dx: -3, dy: -2.5), cornerRadius: 3)
                    ctx.fill(path, with: .color(Brand.lime.opacity(0.38)))
                    ctx.stroke(path, with: .color(Brand.lime), lineWidth: 1.5)
                }
            }
            .shadow(color: Brand.lime.opacity(0.8), radius: 4)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Empty state

struct EmptyState: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var model: AppModel
    @ObservedObject private var progress = LibraryProgress.shared

    var body: some View {
        VStack(spacing: 14) {
            HoundGlyph(size: 96, mood: progress.queued > 0 || progress.scanning ? .sniffing : .idle)
            if !model.search.isEmpty {
                Text("No luck sniffing out “\(model.search)”").font(.title3.weight(.semibold))
                Text("Try fewer words, or filters like kind:receipt, app:safari, last week.").foregroundStyle(.secondary)
            } else if library.stats.total == 0 {
                GlitchText(text: "Nothing to fetch yet", size: 22)
                Text("Take a screenshot with ⇧⌘4 and watch it land here, named and sorted.").foregroundStyle(.secondary)
                Button("Look for Screenshots Again") { library.rescan() }.buttonStyle(SoftButtonStyle(prominent: true))
            } else {
                Text("Nothing here").font(.title3.weight(.semibold))
                Text("This corner of the library is empty. Good boy.").foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(40)
    }
}
