import AppKit
import SwiftUI

struct WoofStackApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage(Prefs.Key.menuBar) private var menuBar = true

    var body: some Scene {
        Window("WoofStack", id: "main") {
            RootView()
                .environmentObject(Library.shared)
                .environmentObject(AppModel.shared)
        }
        .defaultSize(width: 1220, height: 800)
        .commands { SnapCommands() }

        Settings {
            SettingsView()
        }

        MenuBarExtra(isInserted: $menuBar) {
            MenuBarView()
                .environmentObject(Library.shared)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
    }
}

struct RootView: View {
    @Environment(\.openWindow) private var openWindow
    @State private var onboarding = !Prefs.defaults.bool(forKey: Prefs.Key.onboarded)

    var body: some View {
        MainView()
            .sheet(isPresented: $onboarding) {
                OnboardingView { onboarding = false }
                    .environmentObject(Library.shared)
                    .interactiveDismissDisabled()
            }
            .onAppear { AppDelegate.shared?.openMainWindow = { openWindow(id: "main") } }
    }
}

// MARK: - Menus

struct SnapCommands: Commands {
    @Environment(\.openSettings) private var openSettings

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About WoofStack") {
                SettingsTab.select("about")
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") {
                if let r = NSApp.keyWindow?.firstResponder, r is NSText, NSApp.keyWindow?.undoManager?.canUndo == true {
                    NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                } else {
                    Library.shared.undoLast()
                }
            }
            .keyboardShortcut("z")
            Button("Redo") { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }.keyboardShortcut("x")
            Button("Copy") {
                if textHasFocus { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                else { AppModel.shared.copyImages(AppModel.shared.selectedShots) }
            }
            .keyboardShortcut("c")
            Button("Copy Text from Screenshot") { AppModel.shared.copyText(AppModel.shared.selectedShots) }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Paste") { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }.keyboardShortcut("v")
            Button("Select All") {
                if textHasFocus { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                else { AppModel.shared.selectAll() }
            }
            .keyboardShortcut("a")
        }
        CommandGroup(after: .newItem) {
            Button("Quick Find…") { QuickFindController.shared.show() }
                .keyboardShortcut("2", modifiers: [.command, .shift])
            Button("Tidy Up") {
                let model = AppModel.shared, lib = Library.shared
                let n = lib.tidy(model.selection.isEmpty ? lib.untidyIDs : Array(model.selection))
                if n > 0 { Toaster.shared.show(.tidied(n)) }
            }
            .keyboardShortcut("t")
            Button("Look for Screenshots Again") { Library.shared.rescan() }
                .keyboardShortcut("r")
            Button("Pick Color from Screen") { ColorPicker.pick() }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Divider()
            Button("Open in Preview") { AppModel.shared.openInPreview(AppModel.shared.selectedShots) }
                .keyboardShortcut("o")
            Button("Open with Default App") { AppModel.shared.open(AppModel.shared.selectedShots) }
                .keyboardShortcut("o", modifiers: [.command, .option])
            Button("Show in Finder") { AppModel.shared.reveal(AppModel.shared.selectedShots) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Move to Trash") { AppModel.shared.trashSelection() }
                .keyboardShortcut(.delete)
        }
        CommandGroup(after: .sidebar) {
            Button("Show Inspector") { withAnimation { AppModel.shared.showInspector.toggle() } }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Button("Bigger Thumbnails") { AppModel.shared.gridSize = min(380, AppModel.shared.gridSize + 30) }
                .keyboardShortcut("+")
            Button("Smaller Thumbnails") { AppModel.shared.gridSize = max(130, AppModel.shared.gridSize - 30) }
                .keyboardShortcut("-")
            Button("Favorite") { Library.shared.toggleFavorite(Array(AppModel.shared.selection)) }
                .keyboardShortcut("l")
        }
    }

    private var textHasFocus: Bool { NSApp.keyWindow?.firstResponder is NSText }
}

// MARK: - App delegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?
    var openMainWindow: (() -> Void)?
    private var fetchObserver: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        if terminateIfDuplicate() { return }
        CursorGuard.install()
        Perf.start()
        ScrollTest.install()
        ClickTest.install()
        Library.shared.start()
        Hotkey.shared.action = { QuickFindController.shared.toggle() }
        Hotkey.shared.register(Prefs.hotkey)
        if !CommandLine.arguments.contains(where: { $0.hasPrefix("--demo") || $0 == "--perf" }) { Updater.shared.start() }
        fetchObserver = NotificationCenter.default.addObserver(forName: .woofStackFetched, object: nil, queue: .main) { n in
            guard let e = n.object as? FetchEvent else { return }
            MainActor.assumeIsolated { Toaster.shared.show(.fetched(e)) }
        }
        if CommandLine.arguments.contains("--demo-toast") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if let s = Library.shared.shots.first { Toaster.shared.show(.fetched(FetchEvent(shot: s, oldName: s.originalName, batch: nil))) }
            }
        }
        if CommandLine.arguments.contains("--demo-quickfind") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { QuickFindController.shared.show() }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Updater.shared.checkIfStale()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMain() }
        return true
    }

    var hasVisibleMainWindow: Bool { mainWindow?.isVisible == true }

    private var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true || $0.title == "WoofStack" && $0.canBecomeMain }
    }

    func showMain(select id: Int64? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        if let w = mainWindow { w.makeKeyAndOrderFront(nil) } else { openMainWindow?() }
        if let id {
            AppModel.shared.sidebar = .all
            AppModel.shared.search = ""
            AppModel.shared.selection = [id]
            AppModel.shared.anchor = id
        }
    }

    func settingsChanged() {
        Hotkey.shared.register(Prefs.hotkey)
        Library.shared.restartWatcher()
    }

    private func terminateIfDuplicate() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard let other = others.first else { return false }
        FileHandle.standardError.write("WoofStack is already running (pid \(other.processIdentifier)) — switching to it. Quit it first to launch this build.\n".data(using: .utf8)!)
        other.activate()
        NSApp.terminate(nil)
        return true
    }
}
