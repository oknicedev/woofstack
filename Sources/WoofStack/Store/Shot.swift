import Foundation
import CoreGraphics

/// One recognised text line and where it sits in the image (Vision's normalised
/// coordinates, origin bottom-left).
struct TextBox: Codable, Hashable {
    var text: String
    var x: Double, y: Double, w: Double, h: Double

    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

enum ShotStatus: Int, Codable {
    case pending = 0, analyzed = 1, missing = 2, failed = 3
}

/// A screenshot the hound knows about.
struct Shot: Identifiable, Hashable {
    var id: Int64 = 0
    var path: String
    var originalName: String
    var created: Date
    var added: Date = Date()
    var width: Int = 0
    var height: Int = 0
    var bytes: Int64 = 0
    var dhash: UInt64 = 0
    var app: String = ""            // display name of the app it was taken in, "" if unknown
    var bundleID: String = ""
    var category: ShotCategory = .other
    var title: String = ""
    var text: String = ""            // all recognised text, newline separated
    var boxes: [TextBox] = []
    var labels: [String] = []        // Vision scene labels
    var tags: [String] = []          // user tags
    var autoTags: [String] = []      // tags the hound found
    var learned: [String] = []       // your tags, applied by the learner (✨) until you confirm
    var links: [String] = []         // URLs, QR payloads
    var favorite = false
    var sensitive = false
    var sensitiveChoice: Bool? = nil // marked by hand (sticks through re-sniffing); nil = detected
    var status: ShotStatus = .pending
    var version = 0                  // analyzer version that produced this
    var note: String = ""
    var renamed = false              // the hound gave it its current name

    var url: URL { URL(fileURLWithPath: path) }
    var fileName: String { (path as NSString).lastPathComponent }
    var displayTitle: String {
        if !title.isEmpty { return title }
        return (fileName as NSString).deletingPathExtension
    }
    var allTags: [String] { Array(NSOrderedSet(array: tags + learned + autoTags)) as? [String] ?? tags + learned + autoTags }
    var pixelSize: String { width > 0 ? "\(width) × \(height)" : "—" }
    var aspect: CGFloat { width > 0 && height > 0 ? CGFloat(width) / CGFloat(height) : 1.6 }
    var isPortraitPhone: Bool { height > width * 3 / 2 }

    /// Lower-cased, diacritic-folded haystack for instant search, as UTF-8 bytes so a
    /// lookup is a memmem, not a Unicode-aware String scan (60× faster on big libraries).
    var searchBytes: [UInt8] = []
    /// Pre-folded fields for ranking (folding per keystroke per shot was the cost).
    var foldedTitle = "", foldedName = "", foldedApp = "", foldedTags: [String] = []

    func blobContains(_ needle: String) -> Bool {
        guard !needle.isEmpty else { return true }
        return needle.utf8CString.withUnsafeBufferPointer { n in
            searchBytes.withUnsafeBufferPointer { h in
                memmem(h.baseAddress, h.count, n.baseAddress, n.count - 1) != nil
            }
        }
    }

    mutating func rebuildSearchBlob() {
        let blob = [title, fileName, originalName, app, category.title, text, note,
                      tags.joined(separator: " "), learned.joined(separator: " "), autoTags.joined(separator: " "),
                      labels.joined(separator: " "), links.joined(separator: " ")]
            .joined(separator: "\n").folded
        searchBytes = Array(blob.utf8)
        foldedTitle = title.folded; foldedName = fileName.folded; foldedApp = app.folded
        foldedTags = allTags.map(\.folded)
    }

    // Cheap identity-plus-visible-state equality: SwiftUI diffs thousands of these.
    static func == (a: Shot, b: Shot) -> Bool {
        a.id == b.id && a.status == b.status && a.path == b.path && a.title == b.title && a.category == b.category
            && a.app == b.app && a.favorite == b.favorite && a.sensitive == b.sensitive && a.dhash == b.dhash
            && a.tags == b.tags && a.learned == b.learned && a.autoTags == b.autoTags && a.renamed == b.renamed && a.note == b.note
            && a.version == b.version && a.links == b.links
    }

    func hash(into h: inout Hasher) { h.combine(id) }
}

extension String {
    /// Case and diacritic insensitive form used for searching.
    var folded: String { folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
}
