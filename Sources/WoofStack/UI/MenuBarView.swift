import SwiftUI

/// The menu bar window: latest catches, ready to copy or drag.
struct MenuBarView: View {
    @EnvironmentObject var library: Library
    @ObservedObject private var progress = LibraryProgress.shared
    @Environment(\.openSettings) private var openSettings
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HoundGlyph(size: 32, mood: progress.queued > 0 ? .sniffing : .idle)
                VStack(alignment: .leading, spacing: 1) {
                    Text("WoofStack").font(.headline)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { ColorPicker.pick(dismissing: NSApp.keyWindow) } label: { Image(systemName: "eyedropper") }
                    .buttonStyle(IconButtonStyle(size: 26)).help("Pick a color from the screen and copy its hex")
                Button { openSettings(); NSApp.activate(ignoringOtherApps: true) } label: {
                    Image(systemName: "gearshape")
                        .overlay(alignment: .topTrailing) {
                            if updater.available != nil { UpdateDot(size: 7).offset(x: 3, y: -3) }
                        }
                }
                    .buttonStyle(IconButtonStyle(size: 26)).help("Settings")
            }

            MenuUpdateCard()

            if library.shots.isEmpty {
                Text("Take a screenshot with ⇧⌘4. I'll fetch it.")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 20)
            } else {
                Text("Latest").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(library.shots.prefix(6)) { s in
                        MiniShot(shot: s)
                    }
                }
            }

            Divider()
            VStack(spacing: 2) {
                row("Open WoofStack", "macwindow", "") { AppDelegate.shared?.showMain() }
                row("Quick Find…", "magnifyingglass", Prefs.hotkey == .off ? "" : Prefs.hotkey.title.components(separatedBy: " ").first ?? "") {
                    QuickFindController.shared.show()
                }
                if library.stats.untidy > 0 {
                    row("Tidy \(library.stats.untidy.formatted()) Screenshots", "wand.and.sparkles", "") {
                        let n = library.tidy(library.untidyIDs); if n > 0 { Toaster.shared.show(.tidied(n)) }
                    }
                }
                row("Quit", "power", "⌘Q") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private var status: String {
        if progress.queued > 0 { return "Sniffing \(progress.queued.formatted()) left…" }
        return "\(library.stats.total.formatted()) screenshots · all sorted"
    }

    private func row(_ title: String, _ symbol: String, _ shortcut: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack {
                Image(systemName: symbol).frame(width: 18)
                Text(title)
                Spacer()
                Text(shortcut).foregroundStyle(.secondary).font(.callout)
            }
            .padding(.horizontal, 6).padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
    }
}

struct MenuRowStyle: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Color.primary.opacity(0.08) : .clear))
            .onHover { hover = $0 }
    }
}

struct MiniShot: View {
    let shot: Shot
    @State private var hover = false
    @State private var copied = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5))
            ThumbImage(shot: shot).clipShape(RoundedRectangle(cornerRadius: 4)).padding(5)
            if copied {
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Brand.lime, Brand.night)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(height: 64)
        .scaleEffect(hover ? 1.05 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hover)
        .onHover { hover = $0 }
        .onTapGesture {
            AppModel.shared.copyImages([shot])
            withAnimation(.snappy) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { withAnimation { copied = false } }
        }
        .onDrag { NSItemProvider(object: shot.url as NSURL) }
        .help("\(shot.displayTitle)\nClick to copy · drag to use")
    }
}
