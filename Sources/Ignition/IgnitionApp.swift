import SwiftUI
import Combine
import AppKit
import IgnitionCore

@main
struct IgnitionApp: App {
    // Kept here but not watched: the app's scene would be worked out again (menus, the whole window's preferences) on
    // every change of any of them. The views below watch what they show; the menus watch `commands`.
    @State private var state = AppState.shared
    @State private var store = BrewStore()
    @State private var discoverMemory = DiscoverMemory()
    @State private var installedMemory = InstalledMemory()
    @State private var settingsMemory = SettingsMemory()
    @StateObject private var commands = MenuCommandsState(AppState.shared)

    init() {
        // Run as a regular app even when started from a terminal (without an app bundle), so the window gets
        // keyboard focus and text fields accept typing.
        // A benchmark run stays in the background (see Bench.swift).
        // Started by the login agent that keeps More Space on new displays: set it and quit before anything shows.
        if DisplayModes.handleLaunch() { exit(0) }
        guard !Bench.isOn else { return }
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("Ignition") {
            ContentView()
                .environmentObject(state)
                .environmentObject(store)
                .environmentObject(discoverMemory)
                .environmentObject(installedMemory)
                .environmentObject(settingsMemory)
                .frame(minWidth: 1100, minHeight: 620)
                .onAppear {
                    if Bench.isOn {
                        Bench.hideWindow()
                        Bench.start(state: state, store: store, memory: installedMemory)
                    } else {
                        Demo.configure(discover: discoverMemory)
                    }
                }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1120, height: 720)
        .commands {
            // Ignition › Check for Updates…, Settings… (⌘,): the settings page in the main window.
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    state.navigate(to: .settings)
                    Task { await AppUpdater.shared.check() }
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { state.navigate(to: .settings) }
                    .keyboardShortcut(",", modifiers: .command)
            }
            // File: keep the setup safe, bring it back, put it on this Mac.
            CommandGroup(replacing: .newItem) {
                if commands.usesGitHub {
                    Button("Save to GitHub") { Task { await state.syncPrimary() } }
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(commands.busy)
                } else {
                    Button("Back Up…") { state.saveBackupToZip(ask: true) }
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(!commands.hasConfig)
                }
                Button("Restore from Backup…") { state.restoreBackupInteractively() }
                    .keyboardShortcut("o", modifiers: .command)
                Divider()
                Button("Apply to This Mac…") { state.navigate(to: .apply) }
                    .disabled(!commands.hasConfig)
            }
            CommandGroup(replacing: .help) {
                Button("Ignition Website") {
                    if let url = URL(string: "https://ignition.marosi.me") { NSWorkspace.shared.open(url) }
                }
            }
        }
    }
}

/// What the menu commands show, and nothing else: the app's scene watches this instead of the whole app state.
@MainActor
final class MenuCommandsState: ObservableObject {
    @Published private(set) var usesGitHub = false
    @Published private(set) var busy = false
    @Published private(set) var hasConfig = false
    private var watch: AnyCancellable?

    init(_ state: AppState) {
        update(from: state)
        // After each change (objectWillChange fires before it): read the three values, publish only what differs.
        watch = state.objectWillChange.sink { [weak self, weak state] _ in
            DispatchQueue.main.async { if let self, let state { self.update(from: state) } }
        }
    }

    private func update(from state: AppState) {
        if usesGitHub != state.usesGitHub { usesGitHub = state.usesGitHub }
        if busy != state.busy { busy = state.busy }
        if hasConfig != state.hasConfig { hasConfig = state.hasConfig }
    }
}

enum Destination: Hashable {
    case overview, profiles, sync, apply
    case pref(PrefCategory)
    case dock, loginApps, finderSidebar, directories, dotfiles, wallpaper
    case brewDiscover, brewInstalled, extensions, github, settings
    /// Every settings category in one list (opened from the Overview, not in the sidebar).
    case allSettings
}

struct ContentView: View {
    @EnvironmentObject var installedMemory: InstalledMemory
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: BrewStore

    var body: some View {
        Group {
            main
        }
        .sheet(isPresented: $state.showDiff) { DiffSheet() }
        .sheet(isPresented: $state.showConnection) { ConnectionSheet() }
        .sheet(isPresented: $state.askProfiles) { ProfilesAskSheet() }
        .task {
            // Everything installed (App Store and other apps too), so the sidebar counts are right from the start.
            async let software: Void = store.refreshEverything()
            await state.reloadLive()
            if state.hasConfig { _ = await state.computeApplyPlan() }
            await state.checkSync()
            await software
            store.reconcileWebEntries(state: state)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await state.checkSync()
                await store.refreshInstalled()   // picks up what you installed from the terminal
                // Files may have changed outside the app (a dotfile link removed, an app deleted).
                if state.hasConfig { _ = await state.computeApplyPlan() }
            }
            state.refreshLive()
        }
        .alert(state.errorMessage.flatMap(Self.settingsPane(for:)) != nil ? "Permission needed" : "Something went wrong", isPresented: Binding(
            get: { state.errorMessage != nil },
            set: { if !$0 { state.errorMessage = nil } })
        ) {
            // When macOS blocked something for lack of permission, offer to open the place where it is granted.
            if let pane = state.errorMessage.flatMap(Self.settingsPane(for:)) {
                Button("Open Privacy & Security") {
                    if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
                }
            }
            Button(state.errorMessage.flatMap(Self.settingsPane(for:)) != nil ? "Not Now" : "OK", role: .cancel) {}
        } message: {
            Text(state.errorMessage ?? "")
        }
        .overlay(alignment: .bottom) {
            if let status = state.status {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(status).font(.callout)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 14)
            }
        }
    }
}

extension ContentView {
    /// The main window: sidebar and the page.
    private var main: some View {
    // The sidebar stays open at a fixed width: no collapsing, no squeezing it until the text is cut off.
        NavigationSplitView(columnVisibility: .constant(.all)) {
            SidebarView(selection: Binding(get: { state.destination }, set: { new in
                // Opening All Software from the sidebar starts on "This Mac"; the Overview's rows pick their own view.
                if new == .brewInstalled, state.destination != .brewInstalled { installedMemory.resetView() }
                state.navigate(to: new)
            }))
                .frame(minWidth: 250, idealWidth: 260)
                .navigationSplitViewColumnWidth(min: 250, ideal: 260, max: 270)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            // Package pages replace the section instead of being pushed, so only the
            // toolbar's own back/forward buttons exist.
            Group {
                if let page = state.path.last {
                    switch page {
                    case .brew(let package): PackageDetailView(package: package)
                    case .appStore(let entry): AppStoreDetailView(entry: entry)
                    }
                } else {
                    DetailRouter(destination: state.destination ?? .overview)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { state.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(!state.canGoBack)
                Button { state.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(!state.canGoForward)
            }
        }
    }
}

/// A page's own toolbar buttons. (Apply and Back Up live in the sidebar's Mac card, so every page keeps its
/// toolbar for itself.)
struct PageToolbar<Content: ToolbarContent>: ToolbarContent {
    @ToolbarContentBuilder var content: Content
    var body: some ToolbarContent {
        content
        // Keeps the last button off the window's corner, by the same distance on every page.
        ToolbarSpacer(.fixed, placement: .primaryAction)
    }
}

extension ContentView {
    /// The System Settings page that fixes the permission problem the message talks about (nil: none).
    static func settingsPane(for message: String) -> String? {
        let text = message.lowercased()
        if text.contains("app management") || text.contains("operation not permitted") { return "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles" }
        if text.contains("full disk access") { return "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles" }
        if text.contains("automation") { return "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation" }
        return nil
    }
}

struct DetailRouter: View {
    @EnvironmentObject var state: AppState
    let destination: Destination

    var body: some View {
        switch destination {
        case .overview:
            OverviewView()
        case .profiles: ProfilesView()
        case .sync: SaveSyncView()
        case .apply: ApplyView()
        case .pref(let category): PreferencesView(category: category)
        case .dock: DockEditorView()
        case .loginApps: LoginAppsView()
        case .wallpaper: WallpaperView()
        case .finderSidebar: FinderSidebarView()
        case .directories: DirectoriesView()
        case .dotfiles: DotfilesView()
        case .brewDiscover: BrewDiscoverView()
        case .allSettings: AllSettingsView()
        case .brewInstalled: InstalledView()
        case .extensions: ExtensionsView()
        case .github: GitHubView()
        case .settings: IgnitionSettingsView()
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: BrewStore
    @Binding var selection: Destination?

    /// What the Apply page lists (all parts, not only settings), when it has looked at the current plan.
    private var applyCount: Int {
        if let check = state.planCheck, check.fingerprint == state.planFingerprint { return check.count }
        return state.pending.count
    }

    var body: some View {
        list
    }

    /// How the setup is kept safe: the sync state with GitHub, or the state of the backup file.
    private var syncColor: Color {
        if state.usesGitHub { return state.syncKind.color }
        if state.lastBackup == nil { return .red }
        return state.changedSinceBackup ? .orange : .green
    }
    private var syncSymbol: String {
        if state.usesGitHub { return state.syncKind.symbol }
        return state.lastBackup == nil || state.changedSinceBackup ? "externaldrive.badge.exclamationmark" : "externaldrive.badge.checkmark"
    }
    private var syncBadge: Int {
        state.usesGitHub ? state.changeCount : 0
    }

    private var list: some View {
        List(selection: $selection) {
            Section {
                DeviceCard()
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 10, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            Section("Ignition") {
                Label { Text("Overview") } icon: { Image(systemName: "flame.fill").foregroundStyle(.orange) }
                    .listItemTint(.fixed(.orange))
                    .tag(Destination.overview)
                Label("Profiles", systemImage: "square.stack.3d.up").tag(Destination.profiles)
                Label { Text(state.usesGitHub ? "Save & Sync" : "Backup") } icon: { Image(systemName: syncSymbol).foregroundStyle(syncColor) }
                    .listItemTint(.fixed(syncColor))
                    .badge(syncBadge)
                    .tag(Destination.sync)
                Label { Text("Apply to this Mac") } icon: {
                    Image(systemName: state.needsApply ? "play.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(state.needsApply ? Color.orange : Color.green)
                }
                .listItemTint(.fixed(state.needsApply ? Color.orange : Color.green))
                .badge(state.needsApply ? applyCount : 0)
                .tag(Destination.apply)
                Label("Settings", systemImage: "gearshape").tag(Destination.settings)
            }
            Section("Settings") {
                ForEach(PrefCategory.allCases.filter { !PreferenceCatalog.defs(in: $0).isEmpty }) { c in
                    Label(c.title, systemImage: c.symbol)
                        .badge(state.unsavedCount(in: c))
                        .tag(Destination.pref(c))
                }
            }
            Section("Workspace") {
                Label("Dock Layout", systemImage: "dock.rectangle").tag(Destination.dock)
                Label("Finder Favorites", systemImage: "sidebar.left").tag(Destination.finderSidebar)
                Label("Login Apps", systemImage: "power").tag(Destination.loginApps)
                Label("Wallpaper", systemImage: "photo").tag(Destination.wallpaper)
            }
            Section("Files") {
                Label("Folder Structure", systemImage: "folder.badge.plus").tag(Destination.directories)
                Label("Dotfiles", systemImage: "doc.text").tag(Destination.dotfiles)
            }
            Section("Software") {
                Label("Apps & Tools", systemImage: "square.grid.2x2")
                    .badge(state.unplannedCount(store: store))
                    .tag(Destination.brewInstalled)
                if !store.relevantTools(state: state).isEmpty {
                    Label("Extensions", systemImage: "puzzlepiece.extension").tag(Destination.extensions)
                }
                Label("From GitHub", systemImage: "chevron.left.slash.chevron.right").tag(Destination.github)
                Label("Install", systemImage: "arrow.down.app").tag(Destination.brewDiscover)
            }
        }
        .listStyle(.sidebar)
    }
}

struct DeviceCard: View {
    @EnvironmentObject var state: AppState
    @State private var showInfo = false
    private let hardware = HardwareInfo.current

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { showInfo = true } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: hardware.symbol(forName: state.device.deviceName))
                            .font(.title3)
                            .frame(width: 34, height: 34)
                            .glassEffect(.regular, in: .rect(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(state.device.deviceName).font(.headline).lineLimit(1)
                            Text([hardware.marketingName ?? hardware.model, hardware.chip].joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    // The profiles this Mac follows, as their icons; the names are in the details.
                    if !state.simpleMode {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 4) { ForEach(state.layers, id: \.self) { ProfileChip(name: $0, showName: true) } }
                            ChipFlowLayout(spacing: 4) { ForEach(state.layers, id: \.self) { ProfileChip(name: $0) } }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("About this Mac")
            .popover(isPresented: $showInfo, arrowEdge: .trailing) { details }
        }
        .padding(10)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    /// "About This Mac", plus the profiles it follows.
    private var details: some View {
        VStack(spacing: 14) {
            Image(systemName: hardware.symbol(forName: state.device.deviceName))
                .font(.system(size: 44)).foregroundStyle(.secondary)
                .padding(.top, 6)
            VStack(spacing: 2) {
                Text(state.device.deviceName).font(.title2.bold()).multilineTextAlignment(.center)
                Text(hardware.marketingName ?? hardware.model).foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                info("Chip", hardware.chip)
                info("Memory", "\(hardware.memoryGB) GB")
                if let storage = hardware.storage { info("Storage", storage) }
                info("macOS", hardware.osVersion)
                info("Model", hardware.model)
            }
            .font(.callout)
            if !state.simpleMode {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Profiles on This Mac").font(.headline)
                    ForEach(state.layers, id: \.self) { name in ProfileChip(name: name, showName: true) }
                    Button("Manage Profiles…") { showInfo = false; state.navigate(to: .profiles) }
                        .buttonStyle(.link)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(20)
        .frame(width: 300)
    }

    private func info(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).textSelection(.enabled)
        }
    }
}

/// Lays views out left to right and wraps to the next line when the row is full.
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (index, origin) in result.origins.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                                  proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: maxX, height: y + rowHeight), origins)
    }
}

// MARK: - Toolbar


extension SyncKind {
    var color: Color {
        switch self {
        case .upToDate: return .green
        case .needsPush, .needsPull, .diverged: return .orange
        case .conflict, .error: return .red
        case .unconfigured, .notConnected: return .secondary
        }
    }

    var symbol: String {
        switch self {
        case .upToDate: return "checkmark.icloud.fill"
        case .needsPush: return "icloud.and.arrow.up.fill"
        case .needsPull: return "icloud.and.arrow.down.fill"
        case .diverged: return "arrow.triangle.2.circlepath.icloud.fill"
        case .conflict, .error: return "exclamationmark.icloud.fill"
        case .unconfigured, .notConnected: return "icloud.slash"
        }
    }

    var summary: String {
        switch self {
        case .upToDate: return "Everything is in sync with GitHub"
        case .needsPush: return "You have changes that are not on GitHub yet"
        case .needsPull: return "GitHub has newer changes"
        case .diverged: return "Both this Mac and GitHub have new changes"
        case .conflict: return "Changes collide – choose which version to keep"
        case .error: return "Cannot reach GitHub"
        case .unconfigured: return "GitHub is not set up yet"
        case .notConnected: return "Not connected to the repository"
        }
    }

    var buttonTitle: String {
        switch self {
        case .upToDate: return "In sync"
        case .needsPush: return "Save to GitHub"
        case .needsPull: return "Pull updates"
        case .diverged: return "Sync with GitHub"
        case .conflict: return "Resolve conflicts"
        case .error: return "Retry sync"
        case .unconfigured, .notConnected: return "Set up GitHub"
        }
    }
}

