import CoreServices
import Foundation

/// FSEvents on the watched folders. Reports created/renamed image files once their
/// size has settled (screenshots are written in a few steps).
final class Watcher {
    private var stream: FSEventStreamRef?
    private let onFiles: ([URL]) -> Void
    private let onRemoved: ([URL]) -> Void
    private var pending: [String: (size: Int64, seen: Date)] = [:]
    private var timer: Timer?

    init(onFiles: @escaping ([URL]) -> Void, onRemoved: @escaping ([URL]) -> Void) {
        self.onFiles = onFiles
        self.onRemoved = onRemoved
    }

    func start(_ roots: [URL]) {
        stop()
        let paths = roots.map(\.path).filter { FileManager.default.fileExists(atPath: $0) } as CFArray
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
            guard let info else { return }
            let me = Unmanaged<Watcher>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            var items: [(String, FSEventStreamEventFlags)] = []
            for i in 0..<count { items.append((list[i], flags[i])) }
            me.handle(items)
        }, &ctx, paths, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags)
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in self?.settle() }
    }

    func stop() {
        if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
        stream = nil
        timer?.invalidate(); timer = nil
    }

    private func handle(_ items: [(String, FSEventStreamEventFlags)]) {
        var removed: [URL] = []
        for (path, flag) in items {
            let name = (path as NSString).lastPathComponent
            if name.hasPrefix(".") { continue }
            let url = URL(fileURLWithPath: path)
            guard Detector.isImage(url) else { continue }
            if FileManager.default.fileExists(atPath: path) {
                if flag & UInt32(kFSEventStreamEventFlagItemIsFile) != 0 { pending[path] = (-1, Date()) }
            } else {
                removed.append(url)
            }
        }
        if !removed.isEmpty { onRemoved(removed) }
    }

    private func settle() {
        guard !pending.isEmpty else { return }
        var ready: [URL] = []
        for (path, state) in pending {
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? nil
            guard let size else { pending[path] = nil; continue }
            if size > 0 && size == state.size {
                ready.append(URL(fileURLWithPath: path)); pending[path] = nil
            } else if Date().timeIntervalSince(state.seen) > 30 {
                pending[path] = nil
            } else {
                pending[path] = (size, state.seen)
            }
        }
        if !ready.isEmpty { onFiles(ready) }
    }
}
