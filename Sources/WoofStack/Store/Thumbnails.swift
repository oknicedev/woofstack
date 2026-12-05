import AppKit
import ImageIO
import SwiftUI

/// Thumbnails: memory cache in front of a disk cache in ~/Library/Caches.
final class Thumbnails: @unchecked Sendable {
    static let shared = Thumbnails()

    private let memory = NSCache<NSString, NSImage>()
    private let dir: URL
    /// Bounded: an unbounded concurrent queue spawned a thread per visible cell and
    /// starved the main thread while scrolling. Newest requests run first.
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "WoofStack thumbnails"
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .userInitiated
        return q
    }()

    init() {
        memory.countLimit = 1200
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = caches.appendingPathComponent("dev.oknice.woofstack/thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func key(_ s: Shot) -> String { "\(s.id)-\(s.bytes)-\(s.dhash)" }

    func cached(_ s: Shot) -> NSImage? { memory.object(forKey: key(s) as NSString) }

    /// Loads off the main thread, fully decoded. Returns the operation so a cell that
    /// scrolls away can cancel it.
    @discardableResult
    func load(_ s: Shot, completion: @escaping (NSImage?) -> Void) -> Operation? {
        let k = key(s)
        if let img = memory.object(forKey: k as NSString) { completion(img); return nil }
        let path = s.path
        let file = dir.appendingPathComponent(k + ".jpg")
        let op = BlockOperation()
        op.addExecutionBlock { [memory, weak op] in
            if op?.isCancelled == true { return }
            let t0 = Date()
            var cg = Self.decode(file)
            if cg == nil, let made = Self.make(URL(fileURLWithPath: path), max: 640) {
                cg = made
                Self.writeJPEG(made, to: file)
            }
            Perf.record("Thumbnails.load (bg)", Date().timeIntervalSince(t0) * 1000)
            let img = cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            if let img { memory.setObject(img, forKey: k as NSString) }
            DispatchQueue.main.async { if op?.isCancelled != true { completion(img) } }
        }
        op.queuePriority = .high
        queue.addOperation(op)
        return op
    }

    /// Decodes now (not lazily at first draw, which would happen on the main thread).
    private static func decode(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private static func writeJPEG(_ image: CGImage, to url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        CGImageDestinationFinalize(dest)
    }

    static func make(_ url: URL, max: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}

/// Async thumbnail view with a soft fade-in.
struct ThumbImage: View {
    let shot: Shot
    @State private var image: NSImage?
    @State private var op: Operation?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .transition(.opacity)
            } else {
                Shimmer()
            }
        }
        .onAppear(perform: load)
        .onDisappear { op?.cancel(); op = nil }
        .onChange(of: shot.dhash) { _, _ in load() }
        .onChange(of: shot.id) { _, _ in load() }
    }

    private func load() {
        if let c = Thumbnails.shared.cached(shot) { image = c; return }
        op?.cancel()
        op = Thumbnails.shared.load(shot) { img in withAnimation(.easeOut(duration: 0.18)) { image = img } }
    }
}

/// Placeholder while a thumbnail decodes or a shot is being sniffed.
struct Shimmer: View {
    @State private var phase: CGFloat = -1
    var body: some View {
        GeometryReader { g in
            Rectangle().fill(.quaternary)
                .overlay(
                    LinearGradient(colors: [.clear, .white.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.6)
                        .offset(x: phase * g.size.width * 1.4)
                )
                .clipped()
        }
        .onAppear { withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1 } }
    }
}
