import AppKit
import CoreGraphics
import ImageIO
import Vision

/// Everything we can learn from the pixels alone. Runs fully on-device (Apple Vision);
/// no tools to install, nothing leaves the Mac.
struct Analysis {
    var width = 0
    var height = 0
    var boxes: [TextBox] = []
    var labels: [String] = []
    var barcodes: [String] = []
    var dhash: UInt64 = 0
    var hasTransparentCorners = false   // window captures (⇧⌘4 then Space) have a shadow with alpha
    var meanLuminance: Double = 0.5

    var text: String { boxes.map(\.text).joined(separator: "\n") }
}

enum Analyzer {
    static let version = 3

    enum Accuracy: String, CaseIterable, Identifiable {
        case accurate, fast
        var id: String { rawValue }
        var title: String { self == .accurate ? "Accurate (recommended)" : "Fast" }
    }

    /// Reads basic facts without decoding the whole image.
    static func quickInfo(_ url: URL) -> (width: Int, height: Int, created: Date?)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        var created: Date?
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let f = DateFormatter(); f.dateFormat = "yyyy:MM:dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
            created = f.date(from: s)
        }
        return (w, h, created)
    }

    /// Camera metadata means it's a photo, not a screenshot.
    static func hasCameraMetadata(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return false }
        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any], tiff[kCGImagePropertyTIFFMake] != nil { return true }
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
           exif[kCGImagePropertyExifFNumber] != nil || exif[kCGImagePropertyExifExposureTime] != nil { return true }
        return props[kCGImagePropertyGPSDictionary] != nil
    }

    static func loadImage(_ url: URL, maxPixel: Int = 6000) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        if max(w, h) <= maxPixel { return CGImageSourceCreateImageAtIndex(src, 0, nil) }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    }

    static func analyze(_ url: URL, accuracy: Accuracy, languages: [String] = []) -> Analysis? {
        guard let image = loadImage(url) else { return nil }
        var a = Analysis()
        if let info = quickInfo(url) { a.width = info.width; a.height = info.height }
        if a.width == 0 { a.width = image.width; a.height = image.height }
        a.dhash = dHash(image)
        a.hasTransparentCorners = transparentCorners(image)
        a.meanLuminance = luminance(image)

        let ocr = VNRecognizeTextRequest()
        ocr.recognitionLevel = accuracy == .accurate ? .accurate : .fast
        ocr.usesLanguageCorrection = true
        if #available(macOS 13.0, *) { ocr.automaticallyDetectsLanguage = languages.isEmpty }
        if !languages.isEmpty { ocr.recognitionLanguages = languages }
        // Tiny text in big retina captures is still worth reading.
        ocr.minimumTextHeight = 0

        let classify = VNClassifyImageRequest()
        let barcodes = VNDetectBarcodesRequest()

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([ocr, classify, barcodes])

        for obs in ocr.results ?? [] {
            guard let cand = obs.topCandidates(1).first, cand.confidence > 0.25 else { continue }
            let t = cand.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            let b = obs.boundingBox
            a.boxes.append(TextBox(text: t, x: b.minX, y: b.minY, w: b.width, h: b.height))
        }
        // Reading order: top to bottom, then left to right.
        a.boxes.sort { l, r in abs(l.y + l.h - r.y - r.h) > 0.006 ? l.y + l.h > r.y + r.h : l.x < r.x }

        a.labels = (classify.results ?? [])
            .filter { $0.confidence > 0.35 }
            .prefix(8)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        a.barcodes = (barcodes.results ?? []).compactMap(\.payloadStringValue)
        return a
    }

    // MARK: Pixel helpers

    /// 64-bit difference hash: robust to scaling and small edits, so near-duplicates
    /// land a few bits apart.
    static func dHash(_ image: CGImage) -> UInt64 {
        let w = 9, h = 8
        var px = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var hash: UInt64 = 0
        for y in 0..<h {
            for x in 0..<(w - 1) {
                hash <<= 1
                if px[y * w + x] > px[y * w + x + 1] { hash |= 1 }
            }
        }
        return hash
    }

    static func transparentCorners(_ image: CGImage) -> Bool {
        guard image.alphaInfo != .none, image.alphaInfo != .noneSkipLast, image.alphaInfo != .noneSkipFirst else { return false }
        let w = 4, h = 4
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let corners = [0, (w - 1), (h - 1) * w, h * w - 1]
        return corners.allSatisfy { px[$0 * 4 + 3] < 200 }
    }

    static func luminance(_ image: CGImage) -> Double {
        let w = 16, h = 16
        var px = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0.5 }
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Double(px.reduce(0) { $0 + Int($1) }) / Double(w * h * 255)
    }

    static func hamming(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }
}
