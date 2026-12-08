import SwiftUI

/// Big preview over the grid. ← → to browse, T to show recognised text; click any
/// line of text to copy it.
struct PreviewOverlay: View {
    let shot: Shot
    @EnvironmentObject var model: AppModel
    /// The full-size image, tagged with the shot it belongs to.
    @State private var loaded: (id: Int64, image: NSImage)?
    @State private var showText = false
    @State private var zoom: CGFloat = 1
    @State private var copiedBox: TextBox?

    var body: some View {
        ZStack {
            Rectangle().fill(.regularMaterial).ignoresSafeArea()
                .onTapGesture { model.previewID = nil }
            VStack(spacing: 12) {
                header
                GeometryReader { geo in
                    let fit = fitted(in: geo.size)
                    ZStack {
                        // No fades between shots: full image if we have it, else the grid's
                        // thumbnail (same picture, softer) until it arrives.
                        Group {
                            if let image = fullImage ?? Thumbnails.shared.cached(shot) {
                                Image(nsImage: image).resizable().interpolation(.high)
                            } else {
                                ThumbImage(shot: shot)
                            }
                        }
                        .frame(width: fit.width, height: fit.height)
                        .overlay(HighlightOverlay(boxes: shot.boxes, terms: model.query.highlightTerms))
                        .overlay { if showText { textLayer(fit) } }
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
                        .scaleEffect(zoom)
                        .gesture(MagnifyGesture().onChanged { zoom = max(1, min(4, $0.magnification)) }
                            .onEnded { _ in withAnimation(.spring) { zoom = 1 } })
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .padding(.horizontal, 30)
                footer
            }
            .padding(.vertical, 16)
        }
        .onAppear(perform: load)
        .onChange(of: shot.id) { _, _ in load() }
        .onKeyPress("t") { withAnimation(.snappy) { showText.toggle() }; return .handled }
        .onKeyPress(.leftArrow) { model.previewStep(-1); return .handled }
        .onKeyPress(.rightArrow) { model.previewStep(1); return .handled }
        .onKeyPress(.upArrow) { .handled }
        .onKeyPress(.downArrow) { .handled }
        .onReceive(NotificationCenter.default.publisher(for: .woofStackToggleText)) { _ in withAnimation(.snappy) { showText.toggle() } }
    }

    private var header: some View {
        HStack(spacing: 10) {
            KindChip(kind: shot.category)
            Text(shot.displayTitle).font(.title3.weight(.bold)).lineLimit(1)
            if !shot.app.isEmpty {
                AppIconView(bundleID: shot.bundleID, size: 16)
                Text(shot.app).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            // The title gives way first; in a narrow window the buttons drop their labels.
            ViewThatFits(in: .horizontal) { actions.labelStyle(.titleAndIcon); actions.labelStyle(.iconOnly) }
                .layoutPriority(1)
            Button { model.previewID = nil } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)) }
                .buttonStyle(IconButtonStyle(size: 30))
                .keyboardShortcut(.cancelAction).help("Close (Space)")
        }
        .padding(.horizontal, 30)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button { withAnimation(.snappy) { showText.toggle() } } label: { Label("Text", systemImage: "text.viewfinder") }
                .buttonStyle(SoftButtonStyle(selected: showText))
                .help("Show recognised text (T) — click a line to copy it")
                .disabled(shot.boxes.isEmpty)
            Button { model.copyImages([shot]); Toaster.shared.show(.copied("Copied")) } label: { Label("Copy", systemImage: "doc.on.doc") }
                .buttonStyle(SoftButtonStyle()).help("Copy the image (⌘C)")
            Button { model.openInPreview([shot]) } label: { Label("Open in Preview", systemImage: "pencil.tip.crop.circle") }
                .buttonStyle(SoftButtonStyle())
                .help("Open in Preview to mark up or crop (⌘O)")
        }
        .fixedSize()
    }

    private var footer: some View {
        HStack {
            Button { model.previewStep(-1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(IconButtonStyle(size: 28)).help("Previous (←)")
            Text("\(shot.created.formatted(date: .abbreviated, time: .shortened)) · \(shot.pixelSize)")
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            Button { model.previewStep(1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(IconButtonStyle(size: 28)).help("Next (→)")
        }
    }

    private func textLayer(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(shot.boxes.enumerated()), id: \.offset) { _, b in
                let r = CGRect(x: b.x * size.width, y: (1 - b.y - b.h) * size.height, width: b.w * size.width, height: b.h * size.height)
                RoundedRectangle(cornerRadius: 3)
                    .fill(copiedBox == b ? Brand.lime.opacity(0.55) : Brand.cobalt.opacity(0.18))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(copiedBox == b ? Brand.lime : Brand.cobalt.opacity(0.7), lineWidth: 1))
                    .frame(width: r.width + 4, height: r.height + 4)
                    .offset(x: r.minX - 2, y: r.minY - 2)
                    .onTapGesture {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(b.text, forType: .string)
                        withAnimation(.snappy) { copiedBox = b }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { withAnimation { if copiedBox == b { copiedBox = nil } } }
                    }
                    .help(b.text)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .transition(.opacity)
    }

    private func fitted(in box: CGSize) -> CGSize {
        let a = shot.aspect
        var w = box.width, h = w / a
        if h > box.height { h = box.height; w = h * a }
        // Don't blow tiny captures up past 2× their point size.
        let maxW = CGFloat(max(shot.width, 1)) / 2 * 2
        if w > maxW { w = maxW; h = w / a }
        return CGSize(width: w, height: h)
    }

    private var fullImage: NSImage? {
        if let loaded, loaded.id == shot.id { return loaded.image }
        return PreviewImages.shared.cached(shot)
    }

    private func load() {
        let s = shot
        PreviewImages.shared.load(s) { img in
            if let img, model.previewID == s.id { loaded = (s.id, img) }
        }
        // Have the neighbours ready, so ← → swap instantly.
        if let i = model.results.firstIndex(where: { $0.id == s.id }) {
            for j in [i + 1, i - 1, i + 2, i - 2] where model.results.indices.contains(j) { PreviewImages.shared.load(model.results[j]) }
        }
    }
}

/// Full-size preview images: the one on screen and its neighbours.
@MainActor
final class PreviewImages {
    static let shared = PreviewImages()
    private let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 5; return c }()
    private var waiting: [String: [(NSImage?) -> Void]] = [:]

    private func key(_ s: Shot) -> String { "\(s.id)-\(s.bytes)-\(s.dhash)" }

    func cached(_ s: Shot) -> NSImage? { cache.object(forKey: key(s) as NSString) }

    func load(_ s: Shot, done: ((NSImage?) -> Void)? = nil) {
        let k = key(s)
        if let c = cache.object(forKey: k as NSString) { done?(c); return }
        let first = waiting[k] == nil
        waiting[k, default: []].append(done ?? { _ in })
        guard first else { return }
        let url = s.url
        DispatchQueue.global(qos: .userInitiated).async {
            let img = Thumbnails.make(url, max: 3000).map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            Task { @MainActor in
                if let img { self.cache.setObject(img, forKey: k as NSString) }
                for d in self.waiting.removeValue(forKey: k) ?? [] { d(img) }
            }
        }
    }
}
