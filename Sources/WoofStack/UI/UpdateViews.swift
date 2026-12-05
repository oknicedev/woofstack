import AppKit
import SwiftUI

/// A small red "something's new" dot, like the ones macOS uses.
struct UpdateDot: View {
    var size: CGFloat = 8
    var body: some View {
        Circle().fill(Color(nsColor: .systemRed))
            .frame(width: size, height: size)
            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
            .transition(.scale.combined(with: .opacity))
    }
}

/// Shown at the top of Settings → General while a newer version is waiting.
struct UpdateBanner: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        if let update = updater.available {
            Section {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Brand.cobalt)
                        .overlay(alignment: .topTrailing) { UpdateDot(size: 9).offset(x: 2, y: -2) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("WoofStack \(update.version) is available").font(.system(size: 13.5, weight: .semibold))
                        HStack(spacing: 6) {
                            Text("You have \(updater.currentVersion)").foregroundStyle(.secondary)
                            Text("·").foregroundStyle(.tertiary)
                            Button("What’s New") { NSWorkspace.shared.open(update.notesURL) }
                                .buttonStyle(.link)
                        }
                        .font(.caption)
                    }
                    Spacer(minLength: 8)
                    UpdateActionButton(update: update)
                }
                .padding(.vertical, 2)
                if case .failed(let message) = updater.phase {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !updater.canUpdateInPlace {
                    Text("Run WoofStack from Applications to update it in place.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct UpdateActionButton: View {
    let update: AvailableUpdate
    @ObservedObject var updater = Updater.shared

    var body: some View {
        switch updater.phase {
        case .downloading:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Downloading…").foregroundStyle(.secondary) }
                .font(.callout)
        case .installing:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Restarting…").foregroundStyle(.secondary) }
                .font(.callout)
        case .failed:
            Button("Try Again") { updater.installAndRestart() }.buttonStyle(SoftButtonStyle(prominent: true, compact: true))
        default:
            Button("Install & Restart") { updater.installAndRestart() }
                .buttonStyle(SoftButtonStyle(prominent: true, compact: true))
                .disabled(!updater.canUpdateInPlace)
        }
    }
}

/// Status line plus a manual check, for About.
struct UpdateStatusRow: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        HStack(spacing: 8) {
            if updater.phase == .checking {
                ProgressView().controlSize(.small)
                Text("Checking…").foregroundStyle(.secondary)
            } else {
                Text(status).foregroundStyle(updater.lastCheckError != nil ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                Button("Check Now") { Task { await updater.check() } }
                    .disabled(!updater.canUpdateInPlace)
            }
        }
        .font(.callout)
    }

    private var status: String {
        if let error = updater.lastCheckError { return error }
        if let update = updater.available { return "Version \(update.version) is available" }
        guard let last = updater.lastChecked else { return "Not checked yet" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return "Up to date · checked \(f.localizedString(for: last, relativeTo: Date()))"
    }
}

/// The menu bar icon, with a red dot while an update is waiting.
struct MenuBarLabel: View {
    @ObservedObject var updater = Updater.shared
    var body: some View {
        Image(nsImage: updater.available == nil ? MenuBarIcon.image : MenuBarIcon.withDot)
    }
}

extension MenuBarIcon {
    /// The glyph plus a red dot. Not a template (the dot must stay red), so the glyph
    /// is drawn in the menu bar's text colour.
    static var withDot: NSImage {
        let base = image
        let out = NSImage(size: base.size, flipped: false) { rect in
            let glyph = base.copy() as! NSImage
            glyph.isTemplate = false
            glyph.draw(in: rect)
            NSColor.labelColor.set()
            rect.fill(using: .sourceAtop)
            let d: CGFloat = 7.5
            let dot = NSRect(x: rect.maxX - d, y: rect.maxY - d, width: d, height: d)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        out.isTemplate = false
        return out
    }
}

/// Compact "new version" card for the menu bar window.
struct MenuUpdateCard: View {
    @ObservedObject var updater = Updater.shared
    var body: some View {
        if let update = updater.available {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill").font(.title3).foregroundStyle(Brand.cobalt)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Version \(update.version) is here").font(.system(size: 12, weight: .semibold))
                        .lineLimit(1).fixedSize()
                    Button("What’s New") { NSWorkspace.shared.open(update.notesURL) }
                        .buttonStyle(.link).font(.system(size: 11))
                }
                Spacer()
                UpdateActionButton(update: update).controlSize(.small)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.cobalt.opacity(0.1)))
        }
    }
}
