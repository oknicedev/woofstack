import SwiftUI

/// Big preview over the grid. ← → to browse, T to show recognised text; click any
/// line of text to copy it.
struct PreviewOverlay: View {
    let shot: Shot
    @EnvironmentObject var model: AppModel
    @State private var image: NSImage?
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
                        Group {
                            if let image {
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
        .onChange(of: shot.id) { _, _ in image = nil; load() }
        .onKeyPress("t") { withAnimation(.snappy) { showText.toggle() }; return .handled }
        .onReceive(NotificationCenter.default.publisher(for: .woofStackToggleText)) { _ in withAnimation(.snappy) { showText.toggle() } }
    }

    private var header: some View {
        HStack(spacing: 10) {
            KindChip(kind: shot.category)
            Text(shot.displayTitle).font(.title3.weight(.bold)).lineLimit(1)
            if !shot.app.isEmpty {
                AppIconView(bundleID: shot.bundleID, size: 16)
                Text(shot.app).foregroundStyle(.secondary)
            }
            Spacer()
            Button { withAnimation(.snappy) { showText.toggle() } } label: { Label("Text", systemImage: "text.viewfinder") }
                .buttonStyle(SoftButtonStyle(selected: showText))
                .help("Show recognised text (T) — click a line to copy it")
                .disabled(shot.boxes.isEmpty)
            Button { model.copyImages([shot]); Toaster.shared.show(.copied("Copied")) } label: { Label("Copy", systemImage: "doc.on.doc") }
                .buttonStyle(SoftButtonStyle()).help("Copy the image (⌘C)")
            Button { model.openInPreview([shot]) } label: { Label("Open in Preview", systemImage: "pencil.tip.crop.circle") }
                .buttonStyle(SoftButtonStyle())
                .help("Open in Preview to mark up or crop (⌘O)")
            Button { model.previewID = nil } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)) }
                .buttonStyle(IconButtonStyle(size: 30))
                .keyboardShortcut(.cancelAction).help("Close (Space)")
        }
        .padding(.horizontal, 30)
    }

    private var footer: some View {
        HStack {
            Button { model.move(-1, columns: 1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(IconButtonStyle(size: 28)).help("Previous (←)")
            Text("\(shot.created.formatted(date: .abbreviated, time: .shortened)) · \(shot.pixelSize)")
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            Button { model.move(1, columns: 1) } label: { Image(systemName: "chevron.right") }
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

    private func load() {
        let url = shot.url
        DispatchQueue.global(qos: .userInitiated).async {
            let cg = Thumbnails.make(url, max: 3000)
            let img = cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.15)) { image = img } }
        }
    }
}
