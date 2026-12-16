import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsTab.key) private var tab = "general"
    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "pawprint") }.tag("general")
            NamingSettings().tabItem { Label("Naming", systemImage: "character.cursor.ibeam") }.tag("naming")
            FolderSettings().tabItem { Label("Folders", systemImage: "folder") }.tag("folders")
            SmartsSettings().tabItem { Label("Smarts", systemImage: "brain") }.tag("smarts")
            LibrarySettings().tabItem { Label("Library", systemImage: "books.vertical") }.tag("library")
            AboutSettings().tabItem { Label("About", systemImage: "info.circle") }.tag("about")
        }
        .frame(width: 580)
        .buttonStyle(SoftButtonStyle(compact: true))
        .environmentObject(Library.shared)
    }
}

// MARK: - General (the simple stuff)

struct GeneralSettings: View {
    @AppStorage(Prefs.Key.placement) private var placement = Placement.library.rawValue
    @AppStorage(Prefs.Key.autoRename) private var autoRename = true
    @AppStorage(Prefs.Key.toast) private var toast = true
    @AppStorage(Prefs.Key.sound) private var sound = true
    @AppStorage(Prefs.Key.menuBar) private var menuBar = true
    @AppStorage(Prefs.Key.hotkey) private var hotkey = HotkeyChoice.shiftCmd2.rawValue
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            UpdateBanner()
            Section {
                ForEach(Placement.allCases) { p in
                    ChoiceCard(selected: placement == p.rawValue, symbol: p == .library ? "tray.and.arrow.down.fill" : "mappin.and.ellipse",
                               title: p.title, blurb: p.blurb) { placement = p.rawValue; AppDelegate.shared?.settingsChanged() }
                }
            } header: { Text("When you take a screenshot") }

            Section {
                Toggle(isOn: $autoRename) {
                    Text("Give screenshots real names")
                    Text("“Screenshot 2026-12-05 at 14.32.10” becomes “\(Namer.preview(template: Prefs.template))”")
                }
                Toggle("Say “Fetched!” with a little card", isOn: $toast)
                Toggle("Play a sound", isOn: $sound).disabled(!toast)
            }

            Section {
                Picker("Quick Find shortcut", selection: $hotkey) {
                    ForEach(HotkeyChoice.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .onChange(of: hotkey) { _, _ in AppDelegate.shared?.settingsChanged() }
                Toggle("Show in menu bar", isOn: $menuBar)
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    }
            }
        }
        .formStyle(.grouped)
        .frame(height: 520)
    }
}

struct ChoiceCard: View {
    let selected: Bool
    let symbol: String
    let title: String
    let blurb: String
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(selected ? Brand.cobalt : .secondary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    Text(blurb).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Brand.cobalt : Color.secondary.opacity(0.5))
                    .contentTransition(.symbolEffect(.replace))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverHighlight(corner: 8, inset: 5)
    }
}

// MARK: - Naming

struct NamingSettings: View {
    @AppStorage(Prefs.Key.template) private var template = Prefs.defaultTemplate
    @AppStorage(Prefs.Key.autoRename) private var autoRename = true
    @AppStorage(Prefs.Key.renameExisting) private var renameExisting = false
    @AppStorage(Prefs.Key.finderTags) private var finderTags = true

    var body: some View {
        Form {
            Section {
                TextField("Name pattern", text: $template)
                    .font(.system(.body, design: .monospaced))
                FlowLayout(spacing: 6) {
                    ForEach(Namer.tokens, id: \.0) { token, example in
                        Button { template += (template.hasSuffix(" ") || template.isEmpty ? "" : " ") + token } label: {
                            Text(token).font(.system(size: 11, design: .monospaced))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Capsule().fill(.quaternary))
                        }
                        .buttonStyle(.plain).hoverHighlight(corner: 10, inset: 1).help("Add \(token), e.g. \(example)")
                    }
                }
                LabeledContent("Preview") {
                    Text(Namer.preview(template: template.isEmpty ? Prefs.defaultTemplate : template))
                        .font(.callout.weight(.medium)).foregroundStyle(Brand.limeText)
                        .textSelection(.enabled)
                }
                HStack {
                    Button("Reset") { template = Prefs.defaultTemplate }
                    ForEach(["{date} {title}", "{app} – {title} {date} {time}", "{kind} {date} {time}"], id: \.self) { t in
                        Button(t) { template = t }.font(.caption)
                    }
                }
                .buttonStyle(LinkTextStyle())
            } header: { Text("Name pattern") } footer: {
                Text("Empty parts disappear tidily. A screenshot with no readable title just gets its date and kind.")
            }
            .disabled(!autoRename)

            Section {
                Toggle(isOn: Binding(get: { renameExisting }, set: { on in
                    renameExisting = on
                    Prefs.defaults.set(on, forKey: Prefs.Key.renameExistingOptIn)
                })) {
                    Text("Also rename screenshots I already had")
                    Text("Off by default: only new screenshots are renamed. Turn on to rename older ones as they're sniffed, or use Tidy Up once.")
                }
                Toggle(isOn: $finderTags) {
                    Text("Add Finder tags")
                    Text("Kind, app and your tags show up in Finder and Spotlight too.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 520)
    }
}

// MARK: - Folders

struct FolderSettings: View {
    @EnvironmentObject var library: Library
    @AppStorage(Prefs.Key.structure) private var structure = FolderStructure.month.rawValue
    @AppStorage(Prefs.Key.libraryPath) private var libraryPath = Prefs.defaultLibrary.path
    @State private var watched = Prefs.watchedFolders
    @State private var systemFolder = Detector.systemScreenshotFolder

    var body: some View {
        Form {
            Section("Screenshots library") {
                LabeledContent("Location") {
                    HStack {
                        Text((libraryPath as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                        Button("Change…") { pick { libraryPath = $0.path; AppDelegate.shared?.settingsChanged() } }
                        Button { NSWorkspace.shared.open(Prefs.library) } label: { Image(systemName: "arrow.up.forward.square") }
                            .buttonStyle(IconButtonStyle(size: 24))
                            .buttonStyle(.borderless).help("Open in Finder")
                    }
                }
                Picker("Sort into folders", selection: $structure) {
                    ForEach(FolderStructure.allCases) { Text($0.title).tag($0.rawValue) }
                }
            }

            Section {
                LabeledContent("macOS saves to") {
                    Text((systemFolder.path as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary)
                }
                if systemFolder.standardizedFileURL != Prefs.library.standardizedFileURL {
                    Button("Save new screenshots straight into the library") {
                        Detector.setSystemScreenshotFolder(Prefs.library)
                        systemFolder = Detector.systemScreenshotFolder
                        AppDelegate.shared?.settingsChanged()
                    }
                }
            } header: { Text("System screenshot folder") } footer: {
                Text("Optional. WoofStack fetches screenshots from wherever macOS puts them either way.")
            }

            Section {
                List {
                    ForEach(watched, id: \.self) { url in
                        HStack {
                            Image(systemName: "folder.fill").foregroundStyle(Brand.cobalt)
                            Text((url.path as NSString).abbreviatingWithTildeInPath)
                            Spacer()
                            if url.standardizedFileURL == systemFolder.standardizedFileURL {
                                Text("screenshots land here").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { watched.remove(atOffsets: $0); save() }
                }
                .frame(minHeight: 110)
                HStack {
                    Button("Add Folder…") { pick { u in if !watched.contains(u) { watched.append(u); save() } } }
                    Button("Remove") { if !watched.isEmpty { watched.removeLast(); save() } }.disabled(watched.isEmpty)
                }
            } header: { Text("Watched folders") } footer: {
                Text("New screenshots in these folders are fetched the moment they appear. The library is always watched.")
            }
        }
        .formStyle(.grouped)
        .frame(height: 560)
    }

    private func save() {
        Prefs.watchedFolders = watched
        AppDelegate.shared?.settingsChanged()
        library.rescan()
    }

    private func pick(_ done: (URL) -> Void) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        if p.runModal() == .OK, let u = p.url { done(u) }
    }
}

// MARK: - Smarts

struct SmartsSettings: View {
    @EnvironmentObject var library: Library
    @AppStorage(Prefs.Key.strictness) private var strictness = Detector.Strictness.smart.rawValue
    @AppStorage(Prefs.Key.accuracy) private var accuracy = Analyzer.Accuracy.accurate.rawValue
    @AppStorage(Prefs.Key.sensitive) private var sensitive = true
    @AppStorage(Prefs.Key.spotlightDiscovery) private var spotlight = false
    @AppStorage(Prefs.Key.autoTrashDays) private var trashDays = 0
    @AppStorage(Prefs.Key.learnTags) private var learnTags = true

    var body: some View {
        Form {
            Section {
                Picker("What counts as a screenshot", selection: $strictness) {
                    ForEach(Detector.Strictness.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Text(Detector.Strictness(rawValue: strictness)?.blurb ?? "").font(.callout).foregroundStyle(.secondary)
                Toggle(isOn: $spotlight) {
                    Text("Find screenshots anywhere with Spotlight")
                    Text("Searches your whole home folder, project folders included, for images macOS marked as screenshots.")
                }
            } header: { Text("Detection") }

            Section {
                Picker("Text recognition", selection: $accuracy) {
                    ForEach(Analyzer.Accuracy.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Toggle(isOn: $sensitive) {
                    Text("Flag sensitive screenshots")
                    Text("Passwords, API keys, card numbers, IBANs and ID numbers get a lock and their own list.")
                }
                Toggle(isOn: $learnTags) {
                    Text("Learn from my tags")
                    Text("Tag a few screenshots and the hound suggests that tag for similar ones, and adds it (✨) when it's sure.")
                }
                LabeledContent("Engine") {
                    Text("Apple Vision · on-device · nothing to install").foregroundStyle(.secondary)
                }
            } header: { Text("Recognition") } footer: {
                Text("Everything happens on your Mac. No screenshot or text ever leaves it.")
            }

            Section {
                Picker("Move old screenshots to the Trash", selection: $trashDays) {
                    Text("Never").tag(0)
                    Text("After 30 days").tag(30)
                    Text("After 90 days").tag(90)
                    Text("After a year").tag(365)
                }
            } header: { Text("Auto clean-up") } footer: {
                Text("Favorites and anything you tagged or noted are always kept. Trashed files can be put back from the Trash.")
            }
        }
        .formStyle(.grouped)
        .frame(height: 540)
    }
}

// MARK: - Library maintenance

struct LibrarySettings: View {
    @EnvironmentObject var library: Library
    @ObservedObject private var progress = LibraryProgress.shared
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Screenshots", value: library.stats.total.formatted())
                LabeledContent("Waiting to be tidied", value: library.stats.untidy.formatted())
                LabeledContent("Duplicates", value: library.stats.duplicateCount.formatted())
            }
            Section {
                Button("Tidy Up Everything (\(library.stats.untidy.formatted()))") {
                    let n = library.tidy(library.untidyIDs); if n > 0 { Toaster.shared.show(.tidied(n)) }
                }
                .disabled(library.stats.untidy == 0)
                Button("Undo Last Change") { library.undoLast() }.disabled(!library.canUndo)
                Button("Look for Screenshots Again") { library.rescan() }
                Button("Sniff Everything Again") { library.reanalyzeAll() }
                Button("Forget Files That Are Gone") { library.forgetMissing() }
            } footer: {
                Text("Every rename, move and trash can be undone with ⌘Z. WoofStack never deletes a screenshot unless you ask; trashed files go to the Trash.")
            }
            Section {
                Button("Reset Library…", role: .destructive) { confirmReset = true }
            } footer: { Text("Forgets tags, titles and favorites. Your files stay where they are.") }
        }
        .formStyle(.grouped)
        .frame(height: 540)
        .confirmationDialog("Reset the library?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { library.resetLibrary() }
        } message: { Text("WoofStack forgets everything and sniffs your screenshots again from scratch. Files are not touched.") }
    }
}

// MARK: - About

enum SettingsTab {
    static let key = "settingsTab"
    /// Opens Settings on a given tab (the app menu's About item uses it).
    static func select(_ tab: String) { Prefs.defaults.set(tab, forKey: key) }
}

struct AboutSettings: View {
    @EnvironmentObject var library: Library
    static let repo = URL(string: "https://github.com/oknicedev/woofstack")!
    static let site = URL(string: "https://woofstack.oknice.dev")!

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "Version \(v) (\(b))"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Hero
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 104, height: 104)
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                GlitchText(text: "WoofStack", size: 30)
                Text("Sit. Stay. Sorted.").font(.title3.weight(.medium)).foregroundStyle(Brand.limeText)
                HStack(spacing: 6) {
                    Pill(text: version)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("WoofStack \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", forType: .string)
                        Toaster.shared.show(.copied("Version copied"))
                    } label: { Image(systemName: "doc.on.doc").font(.system(size: 10, weight: .semibold)) }
                        .buttonStyle(IconButtonStyle(size: 20, tint: Brand.cobalt))
                        .help("Copy version info (handy for bug reports)")
                }
                UpdateStatusRow()
            }
            .padding(.top, 26).padding(.bottom, 20)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) {
                Halftone(spacing: 14, origin: .top, paused: true)
                    .opacity(0.35)
                    .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
            }

            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    fact("\(library.stats.total.formatted())", "screenshots fetched")
                    fact("\(library.stats.byTag.count.formatted())", "tags in use")
                    fact("\(Prefs.allWatchRoots.count)", "folders watched")
                }

                InspectorCard(title: "Private by design") {
                    Label {
                        Text("Everything happens on your Mac. Text recognition and sorting use Apple's on-device Vision; WoofStack never sends your screenshots anywhere. Its only network call is a check for updates on GitHub.")
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: { Image(systemName: "lock.shield.fill").foregroundStyle(Brand.cobalt) }
                    .font(.callout)
                }

                HStack(spacing: 8) {
                    Button { NSWorkspace.shared.open(Self.site) } label: { Label("Website", systemImage: "globe") }
                        .buttonStyle(SoftButtonStyle(compact: true, fill: true))
                        .help(Self.site.host() ?? "")
                    Button { NSWorkspace.shared.open(Self.repo) } label: { Label("Source Code", systemImage: "chevron.left.forwardslash.chevron.right") }
                        .buttonStyle(SoftButtonStyle(compact: true, fill: true))
                    Button { NSWorkspace.shared.open(Self.repo.appendingPathComponent("issues")) } label: { Label("Report Issue", systemImage: "ladybug") }
                        .buttonStyle(SoftButtonStyle(compact: true, fill: true))
                    Button { NSWorkspace.shared.open(Self.repo.appendingPathComponent("blob/main/LICENSE")) } label: { Label("MIT License", systemImage: "doc.text") }
                        .buttonStyle(SoftButtonStyle(compact: true, fill: true))
                }

                VStack(spacing: 3) {
                    Text("An [OK, nice!](https://oknice.dev) app · Low drama, high five.").font(.callout.weight(.medium))
                        .tint(Brand.cobalt)
                    Text((Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String)?
                            .components(separatedBy: " · ").first ?? "© 2026 OK, nice!")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 24).padding(.bottom, 22)
        }
        .frame(height: 540, alignment: .top)
    }

    private func fact(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 20, weight: .bold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
    }
}
