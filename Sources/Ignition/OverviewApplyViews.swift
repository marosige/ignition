import SwiftUI
import AppKit
import IgnitionCore

// MARK: - Overview

/// The home page: what is not saved or not applied yet, one row per part. Each row opens the page where you
/// look it over and save it; rows you do not care about can be hidden until something changes.
struct OverviewView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: BrewStore
    @EnvironmentObject var settingsMemory: SettingsMemory
    @EnvironmentObject var installedMemory: InstalledMemory
    @ObservedObject private var updater = AppUpdater.shared

    /// A save waiting for "yes, without looking" (or a trip to the page to look first).
    private struct PendingSave { let what: String; let review: (() -> Void)?; let save: () -> Void }
    @State private var pendingSave: PendingSave?

    private func confirm(_ what: String, review: (() -> Void)?, _ save: @escaping () -> Void) {
        pendingSave = PendingSave(what: what, review: review, save: save)
    }

    struct Todo: Identifiable {
        let id: String
        /// What the row says now; hiding it lasts until this changes.
        let signature: String
        let symbol: String
        let color: Color
        let title: String
        let detail: String
        var hideable = true
        /// Saves everything the row counts, into the given profile (shown as "Save All" next to "Review").
        var saveAll: ((String) -> Void)?
        var saveLabel = "Save All"
        let open: () -> Void
    }

    var body: some View {
        let all = todos
        let visible = all
        let unsaved = visible.filter { $0.saveAll != nil }
        let others = visible.filter { $0.saveAll == nil }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                dependenciesCard
                // Only once the plan was worked out for the setup as it is now: until then nobody knows yet.
                if visible.isEmpty && state.dependencies == .ready && planIsCurrent {
                    NavCard(symbol: "checkmark.circle.fill", color: .green, title: "Everything is in place",
                            detail: state.usesGitHub
                                ? "This Mac matches your saved setup, and your setup is synced with GitHub."
                                : "This Mac matches your saved setup, and your setup is backed up.") {}
                }
                // First what to put on this Mac, when a setup was restored.
                ForEach(others.filter { $0.id == "apply" }) { todo in navRow(todo) }
                if !unsaved.isEmpty { unsavedCard(unsaved) }
                ForEach(others.filter { $0.id != "apply" }) { todo in navRow(todo) }
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
        .alert("Save without reviewing?", isPresented: Binding(get: { pendingSave != nil }, set: { if !$0 { pendingSave = nil } })) {
            Button("Save") { pendingSave?.save(); pendingSave = nil }
            if let review = pendingSave?.review { Button("Review") { review(); pendingSave = nil } }
            Button("Cancel", role: .cancel) { pendingSave = nil }
        } message: {
            Text(pendingSave?.what == "everything"
                 ? "Everything on this Mac that is not saved yet goes into your setup as it is now."
                 : "“\(pendingSave?.what ?? "")” goes into your setup as it is now.")
        }
        .task { await updater.check() }
        .task { await state.recheckDependencies() }
        // Works out what Apply would change, like the Apply page does: on every visit, and again when the setup changes
        // (profiles pulled from GitHub, a profile switched on), so this page never relies on a count for an older setup.
        .task(id: state.planFingerprint) {
            guard state.hasConfig else { return }
            await state.reloadLive()
            _ = await state.computeApplyPlan()
        }
    }

    /// Everything this Mac has that the setup does not: one card, one row per part, one button for all of it.
    /// A row opens its page for a look; "Save" on a row saves just that part.
    private func unsavedCard(_ rows: [Todo]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Not Saved Yet").font(.title3.weight(.semibold))
                    Text("Open a row to review it, or save it from here.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if state.simpleMode {
                    Button { confirm("everything", review: rows.first?.open) { for r in rows { r.saveAll?(state.mainProfile) } } } label: {
                        Label("Save Everything", systemImage: "tray.and.arrow.down.fill")
                    }
                    .buttonStyle(.glassProminent).controlSize(.large)
                } else {
                    Menu {
                        ForEach(state.profileNames, id: \.self) { name in
                            Button(state.label(of: name)) { confirm("everything", review: rows.first?.open) { for r in rows { r.saveAll?(name) } } }
                        }
                    } label: { Label("Save Everything", systemImage: "tray.and.arrow.down.fill") }
                    .menuStyle(.button).buttonStyle(.glassProminent).controlSize(.large).fixedSize()
                }
            }
            .padding(16)
            ForEach(rows) { todo in
                Divider().padding(.leading, 58)
                compactRow(todo)
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private func compactRow(_ todo: Todo) -> some View {
        HStack(spacing: 10) {
            Button(action: todo.open) {
                HStack(spacing: 12) {
                    Image(systemName: todo.symbol).font(.title3).foregroundStyle(todo.color).frame(width: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(todo.title).font(.headline)
                        if !todo.detail.isEmpty {
                            Text(todo.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if let saveAll = todo.saveAll {
                if state.simpleMode {
                    Button { confirm(todo.title, review: todo.open) { saveAll(state.mainProfile) } } label: {
                        Label(todo.saveLabel == "Save All" ? "Save" : todo.saveLabel, systemImage: "tray.and.arrow.down")
                    }
                    .buttonStyle(.glass).controlSize(.small)
                } else {
                    Menu {
                        ForEach(state.profileNames, id: \.self) { name in Button(state.label(of: name)) { confirm(todo.title, review: todo.open) { saveAll(name) } } }
                    } label: { Label("Save", systemImage: "tray.and.arrow.down") }
                    .menuStyle(.button).buttonStyle(.glass).controlSize(.small).fixedSize()
                }
            }
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var header: some View {
        HStack(spacing: 18) {
            Image(systemName: "flame.fill")
                .font(.system(size: 40)).foregroundStyle(.orange)
                .frame(width: 84, height: 84)
                .glassEffect(.regular, in: .rect(cornerRadius: 24))
            VStack(alignment: .leading, spacing: 4) {
                Text("Ignition").font(.largeTitle.bold())
                Text("Ignite a reproducible Mac.").font(.title3).foregroundStyle(.secondary)
            }
        }
    }

    /// Apple's developer tools and Homebrew: shown while they install, or when one is missing. Hidden when all is in place.
    @ViewBuilder
    private var dependenciesCard: some View {
        switch state.dependencies {
        case .ready, .checking:
            EmptyView()
        case .installing(let what):
            HStack(spacing: 14) {
                ProgressView().controlSize(.regular).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Setting up what Ignition needs…").font(.headline)
                    Text(what).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
        case .missing(let what):
            HStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.orange).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Something Ignition needs is missing").font(.headline)
                    Text(what).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Install") { Task { await state.installDependencies() } }
                    .buttonStyle(.glassProminent)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
        }
    }

    /// A row that opens its page; the hide button sits at the end, like on the rows with their own buttons.
    private func navRow(_ todo: Todo) -> some View {
        HStack(spacing: 10) {
            Button(action: todo.open) {
                HStack(spacing: 14) {
                    Image(systemName: todo.symbol).font(.title2).foregroundStyle(todo.color).frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(todo.title).font(.headline)
                        if !todo.detail.isEmpty { Text(todo.detail).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    // MARK: What needs doing

    /// Whether what Apply would change was worked out for the setup as it is now.
    private var planIsCurrent: Bool {
        state.planCheck != nil && state.planCheck?.fingerprint == state.planFingerprint
    }

    /// Most important first; the backup comes last because it covers everything above it.
    private var todos: [Todo] {
        var out: [Todo] = []
        // On a Mac set up from a backup: putting it in place comes first.
        if planIsCurrent, let count = state.planCheck?.count, count > 0 {
            out.append(Todo(id: "apply", signature: "\(count)", symbol: "play.circle.fill", color: .orange,
                            title: state.device.lastApplied == nil ? "Set up this Mac: \(count) change\(count == 1 ? "" : "s")"
                                : "\(count) change\(count == 1 ? "" : "s") to apply",
                            detail: "Review what differs from your setup and apply it.", hideable: false) {
                state.navigate(to: .apply)
            })
        } else if !planIsCurrent, state.needsApply {
            // Still counting (just started, or the setup just changed): say what is likely, without a number.
            out.append(Todo(id: "apply", signature: "checking", symbol: "play.circle.fill", color: .orange,
                            title: state.device.lastApplied == nil ? "Set up this Mac" : "Changes to apply",
                            detail: "Checking what differs from your setup…", hideable: false) {
                state.navigate(to: .apply)
            })
        }
        let settings = state.unplannedSettings
        if !settings.isEmpty {
            let byCategory = Dictionary(grouping: settings, by: \.category)
            let ordered = PrefCategory.allCases.filter { byCategory[$0] != nil }
            let summary = ordered.sorted { byCategory[$0]!.count > byCategory[$1]!.count }.prefix(3)
                .map { "\($0.title) \(byCategory[$0]!.count)" }.joined(separator: " · ")
            out.append(Todo(id: "settings", signature: "\(settings.count)", symbol: "slider.horizontal.3", color: .orange,
                            title: "\(settings.count) setting\(settings.count == 1 ? " is" : "s are") not saved",
                            detail: summary + (ordered.count > 3 ? " · …" : ""),
                            saveAll: { target in
                                state.set(settings.compactMap { def in state.live[def.id].map { (def, $0) } }, in: target)
                            }) {
                showNotSaved()
                state.navigate(to: .allSettings)
            })
        }
        let hidden = state.unsavedHiddenMenuBarApps
        if !hidden.isEmpty {
            out.append(Todo(id: "menubar", signature: hidden.map(\.bundleID).joined(separator: ","), symbol: "menubar.rectangle", color: .orange,
                            title: "\(hidden.count) hidden menu bar app\(hidden.count == 1 ? " is" : "s are") not saved",
                            detail: hidden.prefix(3).map(\.name).joined(separator: ", ") + (hidden.count > 3 ? "…" : ""),
                            saveAll: { target in state.saveMenuBar(hidden, in: target) }) {
                showNotSaved()
                state.navigate(to: .pref(MenuBarSettings.category))
            })
        }
        let refs = store.installed.map(\.ref) + store.masEntries.map { PackageRef.mas($0.id, $0.name) } + store.otherApps.map { PackageRef.manual($0.name) }
        let unused = refs.filter { !$0.isIgnitionTool && store.isInAnyProfile($0, state: state) && !store.isSaved($0, state: state) && !store.isIgnored($0, state: state) }
        if !unused.isEmpty {
            // They are saved, just not for this Mac: to look at, never part of "Save Everything".
            out.append(Todo(id: "unused", signature: "\(unused.count)", symbol: "square.grid.2x2", color: .orange,
                            title: "\(unused.count) app\(unused.count == 1 ? " is" : "s are") only in a profile that is off on this Mac",
                            detail: "Installed here, but no profile switched on here has \(unused.count == 1 ? "it" : "them"). Open to review.") {
                installedMemory.resetView()
                installedMemory.profileOffOnly = true
                state.navigate(to: .brewInstalled)
            })
        }
        let apps = state.unplannedCount(store: store)
        if apps > 0 {
            out.append(Todo(id: "apps", signature: "\(apps)", symbol: "square.grid.2x2", color: .orange,
                            title: "\(apps) app\(apps == 1 ? " is" : "s are") not saved",
                            detail: "Installed on this Mac. Saved apps are installed again when you restore.",
                            saveAll: { target in
                                let refs = store.installed.map(\.ref).filter { !$0.isIgnitionTool }
                                    + store.masEntries.map { PackageRef.mas($0.id, $0.name) }
                                    + store.otherApps.map { PackageRef.manual($0.name) }
                                let unsaved = refs.filter { store.isUnassigned($0, state: state) }
                                Task { await store.saveAll(unsaved, to: target, state: state) }
                            }) {
                installedMemory.scope = nil
                installedMemory.profileOffOnly = false
                installedMemory.needsProfileOnly = true
                installedMemory.updatesOnly = false
                installedMemory.sourceFilter = .all
                installedMemory.query = ""
                state.navigate(to: .brewInstalled)
            })
        }
        let extensions = state.unsavedExtensions(store: store)
        if !extensions.isEmpty {
            let total = extensions.reduce(0) { $0 + $1.refs.count }
            out.append(Todo(id: "extensions", signature: extensions.map { "\($0.tool.id):\($0.refs.count)" }.joined(separator: ","),
                            symbol: "puzzlepiece.extension", color: .orange,
                            title: "\(total) extension\(total == 1 ? " is" : "s are") not saved",
                            detail: extensions.map { "\($0.tool.title) \($0.refs.count)" }.joined(separator: " · "),
                            saveAll: { target in
                                let refs = extensions.flatMap(\.refs)
                                Task { await store.saveAll(refs, to: target, state: state) }
                            }) {
                state.navigate(to: .extensions)
            })
        }
        if state.effective.dock == nil {
            out.append(Todo(id: "dock", signature: "unsaved", symbol: "dock.rectangle", color: .orange,
                            title: "Your Dock layout is not saved", detail: "The apps and folders in your Dock, in their order.",
                            saveAll: { target in state.updateProfile(target) { $0.dock = Setup.currentDock() } },
                            saveLabel: "Save") {
                state.navigate(to: .dock)
            })
        }
        if state.effective.finderSidebar == nil, Shell.which("mysides") {
            out.append(Todo(id: "finder", signature: "unsaved", symbol: "sidebar.left", color: .orange,
                            title: "Your Finder favorites are not saved", detail: "The folders in the Finder sidebar.",
                            saveAll: { target in
                                if let current = Setup.currentSidebar() { state.updateProfile(target) { $0.finderSidebar = current } }
                            },
                            saveLabel: "Save") {
                state.navigate(to: .finderSidebar)
            })
        }
        if state.effective.startup.apps.isEmpty {
            out.append(Todo(id: "login", signature: "unsaved", symbol: "power", color: .orange,
                            title: "Your login apps are not saved", detail: "Apps that should open when you log in.",
                            saveAll: { target in
                                Task {
                                    let items = await Task.detached { Setup.systemLoginItems() }.value ?? []
                                    state.updateProfile(target) { p in
                                        for app in items where !p.startup.apps.contains(where: { $0.caseInsensitiveCompare(app) == .orderedSame }) {
                                            p.startup.apps.append(app)
                                        }
                                    }
                                }
                            },
                            saveLabel: "Save") {
                state.navigate(to: .loginApps)
            })
        }
        let files = Dotfiles.suggestions(tracked: Set(Dotfiles.trackedPaths(profiles: state.layers)))
        if !files.isEmpty {
            out.append(Todo(id: "dotfiles", signature: files.joined(separator: ","), symbol: "doc.text", color: .orange,
                            title: "\(files.count) configuration file\(files.count == 1 ? " is" : "s are") not saved",
                            detail: files.prefix(3).map { "~/" + $0 }.joined(separator: ", ") + (files.count > 3 ? "…" : ""),
                            saveAll: { target in
                                var copied: [String] = []
                                for rel in files {
                                    let url = URL(fileURLWithPath: AppPaths.home).appendingPathComponent(rel)
                                    if let done = try? Dotfiles.adopt(url, into: target, copy: true) { copied += done }
                                }
                                state.updateProfile(target) { p in for rel in copied where !p.copyFiles.contains(rel) { p.copyFiles.append(rel) } }
                            },
                            saveLabel: "Save") {
                state.navigate(to: .dotfiles)
            })
        }
        let updates = store.updates.count
        if updates > 0 {
            out.append(Todo(id: "updates", signature: "\(updates)", symbol: "arrow.down.circle.fill", color: .blue,
                            title: "\(updates) app update\(updates == 1 ? "" : "s") available", detail: "Homebrew and App Store apps.") {
                installedMemory.scope = nil
                installedMemory.profileOffOnly = false
                installedMemory.needsProfileOnly = false
                installedMemory.updatesOnly = true
                state.navigate(to: .brewInstalled)
            })
        }
        if case .available(let version) = updater.status {
            out.append(Todo(id: "ignition", signature: version, symbol: "flame.fill", color: .orange,
                            title: "Ignition \(version) is available", detail: "Open Settings to update.") {
                state.navigate(to: .settings)
            })
        }
        out.append(contentsOf: backupTodo)
        return out
    }

    /// The settings pages open on what is not saved, whatever was looked at last.
    private func showNotSaved() {
        settingsMemory.filter = .open
        settingsMemory.profileFilter = nil
    }

    /// Last: is the setup itself safe? (GitHub sync state, or the backup file.)
    private var backupTodo: [Todo] {
        if state.usesGitHub {
            let sync = state.syncKind
            guard sync != .upToDate else { return [] }
            return [Todo(id: "sync", signature: sync.summary, symbol: sync.symbol, color: sync.color, title: sync.summary,
                         detail: "Open Save & Sync.", hideable: false) { state.navigate(to: .sync) }]
        }
        if state.lastBackup == nil {
            return [Todo(id: "backup", signature: "never", symbol: "externaldrive.badge.exclamationmark", color: .red,
                         title: "Your setup is not backed up yet",
                         detail: "Save what you chose above to a backup file.", hideable: false) { state.navigate(to: .sync) }]
        }
        if state.changedSinceBackup {
            return [Todo(id: "backup", signature: "changed", symbol: "externaldrive.badge.timemachine", color: .orange,
                         title: "Your setup changed since the last backup",
                         detail: "Last backup \(ago(state.lastBackup!)). Back up again to keep the changes.", hideable: false) {
                state.navigate(to: .sync)
            }]
        }
        return []
    }
}

/// A clickable card with an icon, a title and one line of detail: the building block of the Overview.
struct NavCard: View {
    let symbol: String
    var color: Color = .secondary
    let title: String
    var detail = ""
    var large = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(large ? .largeTitle : .title2).foregroundStyle(color)
                    .frame(width: large ? 44 : 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(large ? .title3.weight(.semibold) : .headline)
                    if !detail.isEmpty {
                        Text(detail).font(large ? .callout : .caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(large ? 18 : 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: large ? 20 : 16))
            .contentShape(.rect(cornerRadius: large ? 20 : 16))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Apply

struct ApplyView: View {
    @EnvironmentObject var state: AppState
    // A run goes on when you leave this page and look at another one: its state lives in the app, not in this view.
    private var run_: ApplyRun { state.applyRun }
    private var running: Bool { get { run_.running } nonmutating set { run_.running = newValue } }
    private var output: [String] { get { run_.output } nonmutating set { run_.output = newValue } }
    private var results: [ApplyStep: Bool] { get { run_.results } nonmutating set { run_.results = newValue } }
    private var runningStep: ApplyStep? { get { run_.runningStep } nonmutating set { run_.runningStep = newValue } }
    private var stepNumber: Int { get { run_.stepNumber } nonmutating set { run_.stepNumber = newValue } }
    private var stepTotal: Int { get { run_.stepTotal } nonmutating set { run_.stepTotal = newValue } }
    private var currentItem: String? { get { run_.currentItem } nonmutating set { run_.currentItem = newValue } }
    private var doneItems: Set<String> { get { run_.doneItems } nonmutating set { run_.doneItems = newValue } }
    private var itemTotal: Int { get { run_.itemTotal } nonmutating set { run_.itemTotal = newValue } }
    private var itemNames: Set<String> { get { run_.itemNames } nonmutating set { run_.itemNames = newValue } }
    private var failedItems: Set<String> { get { run_.failedItems } nonmutating set { run_.failedItems = newValue } }
    private var lastLine: Date { get { run_.lastLine } nonmutating set { run_.lastLine = newValue } }
    private var runStarted: Date { get { run_.runStarted } nonmutating set { run_.runStarted = newValue } }
    @State private var plan: [ApplyAction]?
    @State private var draft: Set<ApplyStep> = Set(ApplyStep.allCases)
    @State private var showOptions = false
    @State private var permissionStatus: [String: AppPermission.Status] = [:]
    // What "Before You Start" checks besides permissions; read again every few seconds, so a note goes away once it is done.
    // What is happening while Apply runs: the part, the app being installed, which are done.
    @State private var now = Date()
    @State private var storeSignedIn = true
    @State private var onBattery = false
    @State private var online = true

    private var firstRun: Bool { state.device.lastApplied == nil }

    var body: some View {
        VStack(spacing: 0) {
            if plan?.isEmpty == true, !running, output.isEmpty, state.effective.packages.manual.allSatisfy({ AppIconIndex.path(for: [$0.name]) != nil }), menuBarReminders.isEmpty, beforeYouStartItems.filter({ $0.permission != nil }).isEmpty {
                // Nothing to do: one calm message in the middle instead of an empty list.
                VStack(spacing: 14) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(.green)
                    Text("Everything is in place").font(.title.bold())
                    Text(state.device.lastApplied.map { "Last applied \(ago($0)). This Mac matches \(state.simpleMode ? "your saved setup" : "your profiles")." }
                         ?? "This Mac matches \(state.simpleMode ? "your saved setup" : "your profiles").")
                        .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    headerSection
                    beforeYouStart
                    planSections
                    manualAppsSection
                    reminderSection
                }
                .formStyle(.grouped)
                .frame(maxHeight: .infinity)
            }

            if running || !output.isEmpty { logView }
        }
        .navigationTitle("Apply to this Mac")
        .toolbar { PageToolbar {
            do {
                ToolbarItem(placement: .primaryAction) {
                    Button { showOptions = true } label: { Label("Apply handles", systemImage: "gearshape") }
                        .help("Choose which parts Apply handles on this Mac")
                        .sheet(isPresented: $showOptions) {
                            VStack(spacing: 0) {
                                Form { optionsSection(first: false) }
                                    .formStyle(.grouped)
                                HStack {
                                    Spacer()
                                    Button("Done") { showOptions = false }.buttonStyle(.glass)
                                }
                                .padding()
                            }
                            .frame(width: 460, height: 560)
                        }
                }
            }
        } }
        .onAppear { draft = state.enabledSteps; refreshPermissions() }
        // A permission switched on in System Settings, the App Store signed in to, the charger plugged in: the note goes away by itself.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                refreshPermissions()
            }
        }
        // The running time and the "no news" note tick while Apply works.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if running { now = Date() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshPermissions() }
        .task(id: "\(state.applyConfigured)|\(state.planFingerprint)|\(state.enabledSteps.count)|\(run_.generation)") { await refreshPlan() }
    }

    private func refreshPermissions() {
        Task.detached {
            var result: [String: AppPermission.Status] = [:]
            for permission in AppPermission.all { result[permission.id] = permission.check() }
            let snapshot = result
            let signedIn = Mas.signedIn
            let battery = SystemChecks.onBattery
            let reachable = SystemChecks.online
            await MainActor.run {
                permissionStatus = snapshot
                storeSignedIn = signedIn
                onBattery = battery
                online = reachable
            }
        }
    }

    // MARK: Sections

    private func optionsSection(first: Bool) -> some View {
        Section {
            ForEach(ApplyStep.allCases) { step in
                Toggle(isOn: Binding(get: { draft.contains(step) }, set: { on in
                    if on { draft.insert(step) } else if draft.count > 1 || first { draft.remove(step) }
                    if !first { saveOptions() }
                })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Label(step.title, systemImage: step.symbol)
                        Text(step.summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if first {
                Button("Continue") { saveOptions() }
                    .buttonStyle(.glassProminent).controlSize(.large)
                    .disabled(draft.isEmpty)
            }
        } header: {
            Text(first ? "What should Apply do on \(state.device.deviceName)?" : "Apply handles")
        } footer: {
            Text(first ? "Choose once – Ignition remembers it for this Mac. You can change it later on this screen."
                       : "Parts you switch off are never touched by Apply on this Mac. Changes are saved right away.")
        }
    }

    private var headerSection: some View {
        let done = plan?.isEmpty == true
        let color: Color = plan == nil ? .secondary : (done ? .green : .orange)
        let symbol = plan == nil ? "arrow.triangle.2.circlepath" : (done ? "checkmark.circle.fill" : "play.circle.fill")
        return Section {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: running ? "gearshape.2.fill" : symbol)
                    .font(.system(size: 26))
                    .foregroundStyle(running ? Color.accentColor : color)
                    .frame(width: 52, height: 52)
                    .glassEffect(.regular.tint((running ? Color.accentColor : color).opacity(0.25)), in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text(running ? runningTitle : title).font(.title3.bold())
                    Text(running ? runningDetail : subtitle).foregroundStyle(.secondary)
                }
                Spacer()
                if running || plan?.isEmpty == false {
                    Button { Task { await run() } } label: {
                        if running { ProgressView().controlSize(.small) }
                        else { Text(firstRun ? "Set Up This Mac" : "Apply All") }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(running || !state.hasConfig)
                }
            }
            .padding(.vertical, 6)
            if running, stepTotal > 0 {
                ProgressView(value: runProgress)
            }
        }
    }

    /// "Installing software (2 of 7)": which part Apply is on.
    private var runningTitle: String {
        guard let step = runningStep else { return "Applying…" }
        return stepTotal > 1 ? "\(step.title) (part \(stepNumber) of \(stepTotal))" : step.title
    }

    /// What it is doing right now, and how long it has been going.
    private var runningDetail: String {
        var parts: [String] = []
        if runningStep == .packages, itemTotal > 0 {
            parts.append("\(min(doneItems.count + (currentItem == nil ? 0 : 1), itemTotal)) of \(itemTotal)")
        }
        if let currentItem { parts.append("now: \(currentItem)") }
        let quiet = Int(now.timeIntervalSince(lastLine))
        if quiet >= 15 { parts.append("still working, no news for \(quiet / 60 > 0 ? "\(quiet / 60) min " : "")\(quiet % 60) s (big downloads are slow)") }
        parts.append("running for \(elapsed(now.timeIntervalSince(runStarted)))")
        return parts.joined(separator: " · ")
    }

    private func elapsed(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return total >= 60 ? "\(total / 60) min \(total % 60) s" : "\(total) s"
    }

    /// Finished parts, plus the share of the software list that is done.
    private var runProgress: Double {
        guard stepTotal > 0 else { return 0 }
        var inStep = 0.0
        if runningStep == .packages, itemTotal > 0 { inStep = min(1, Double(doneItems.count) / Double(itemTotal)) }
        return min(1, (Double(max(stepNumber - 1, 0)) + inStep) / Double(stepTotal))
    }

    /// One line of an installer's output: which app it is on now, and which are done.
    private func noteProgress(_ line: String) {
        lastLine = Date()
        guard runningStep == .packages else { return }
        let words = line.split(separator: " ", maxSplits: 2).map(String.init)
        guard words.count >= 2 else { return }
        // "✗ name did not install: …"
        if words[0] == "✗", itemNames.contains(words[1]) {
            failedItems.insert(words[1])
            doneItems.remove(words[1])
            if currentItem == words[1] { currentItem = nil }
            return
        }
        guard words[0] == "Installing" || words[0] == "Using", itemNames.contains(words[1]) else { return }
        let token = words[1]
        if let previous = currentItem, previous != token, !failedItems.contains(previous) { doneItems.insert(previous) }
        if words[0] == "Using" { doneItems.insert(token); return }
        currentItem = token
    }

    /// What is still needed before Apply can do its job, and only that: permissions not granted yet, an App Store
    /// that is not signed in, Homebrew that is missing. The "keep it plugged in" note stays on the first run.
    private var beforeYouStartItems: [(symbol: String, text: String, permission: AppPermission?)] {
        var items: [(String, String, AppPermission?)] = []
        for permission in AppPermission.all where permissionStatus[permission.id] == .missing && needed(permission) {
            let why = permission.optional ? "so it can show and hide apps in the menu bar the way your profiles say." : permission.reason
            items.append((permission.symbol, "Allow \(permission.title) for Ignition: \(why)", permission))
        }
        if plan?.contains(where: { $0.storeID != nil }) == true, !storeSignedIn {
            items.append(("bag", "Sign in to the App Store first, so App Store apps can be installed.", nil))
        }
        if !Brew.isInstalled, plan?.contains(where: { $0.title == "Install Homebrew" }) == true {
            items.append(("terminal", "Homebrew is missing on this Mac, so Ignition installs it first. It asks for your Mac password once.", nil))
        }
        // Only while it is a problem: on battery, or without internet.
        if plan?.isEmpty == false, !online {
            items.append(("wifi.slash", "This Mac is not connected to the internet. Apps and tools are downloaded, so connect first.", nil))
        }
        if firstRun, plan?.isEmpty == false, onBattery {
            items.append(("powerplug", "Connect the Mac to power. Installing many apps can take a while.", nil))
        }
        return items
    }

    /// Full Disk Access (the optional one) only matters to Apply when the profiles say which apps show in the menu bar.
    private func needed(_ permission: AppPermission) -> Bool {
        !permission.optional || !state.effective.menuBarApps.isEmpty
    }

    @ViewBuilder
    private var beforeYouStart: some View {
        let items = beforeYouStartItems
        if plan != nil, !items.isEmpty {
            Section {
                ForEach(items.indices, id: \.self) { i in
                    HStack {
                        Label(items[i].text, systemImage: items[i].symbol)
                        if let permission = items[i].permission {
                            Spacer()
                            Button("Open Settings") { permission.open() }.controlSize(.small)
                        }
                    }
                }
            } header: {
                Text("Before You Start")
            }
        }
    }

    private var title: String {
        guard let plan else { return "Checking this Mac…" }
        if plan.isEmpty { return "Everything is in place" }
        return "\(plan.count) thing\(plan.count == 1 ? "" : "s") to do"
    }

    private var subtitle: String {
        if plan == nil { return "Comparing your profiles with what is on this Mac." }
        if plan?.isEmpty == true {
            let what = state.simpleMode ? "your saved setup" : "your profiles"
            return state.device.lastApplied.map { "Last applied \(ago($0)). This Mac matches \(what)." } ?? "This Mac matches \(what)."
        }
        return "Apply everything, or one section at a time. Right-click a row for more options."
    }

    @ViewBuilder
    private var planSections: some View {
        if let plan {
            ForEach(ApplyStep.allCases.filter { step in plan.contains { $0.step == step } }) { step in
                let actions = plan.filter { $0.step == step }
                Section {
                    ForEach(actions) { action in
                        HStack(spacing: 10) {
                            rowStatus(action, step: step)
                            if let symbol = action.symbol { Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20) }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(action.title)
                                if let detail = action.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if let id = action.storeID, let url = AppStoreCatalog.storeURL(id: id) {
                                Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "arrow.up.forward.app") }
                                    .buttonStyle(.borderless)
                                    .help("Open in the App Store")
                            }
                            if action.prefID != nil { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { if let id = action.prefID { state.reveal(id) } }
                        .contextMenu { rowMenu(action) }
                        .help(action.prefID != nil ? "Open this setting (right-click for more)" : "")
                    }
                } header: {
                    HStack(spacing: 6) {
                        Label("\(step.title) (\(actions.count))", systemImage: step.symbol)
                        if let ok = results[step] {
                            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(ok ? .green : .red)
                        }
                        Spacer()
                        Button("Apply section") { Task { await run(only: step) } }
                            .buttonStyle(.borderless).textCase(nil)
                            .disabled(running || !state.hasConfig)
                    }
                }
            }
        }
    }

    /// A row's mark: to do, being done now, done, or failed.
    @ViewBuilder
    private func rowStatus(_ action: ApplyAction, step: ApplyStep) -> some View {
        if failedItems.contains(action.title) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        } else if let ok = results[step] {
            if ok || doneItems.contains(action.title) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            else { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
        } else if running, runningStep == step, step == .packages {
            if doneItems.contains(action.title) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            else if currentItem == action.title { ProgressView().controlSize(.small).frame(width: 16, height: 16) }
            else { Image(systemName: "circle.dotted").foregroundStyle(.secondary) }
        } else if running, runningStep == step {
            ProgressView().controlSize(.small).frame(width: 16, height: 16)
        } else if running, results[step] == nil {
            Image(systemName: "circle.dotted").foregroundStyle(.secondary)
        } else {
            Image(systemName: "plus.circle.fill").foregroundStyle(.green)
        }
    }

    /// Right-click menu of a row: apply just this one, or take over what this Mac has. The same menu everywhere;
    /// the whole section is applied with "Apply section" in its header.
    @ViewBuilder
    private func rowMenu(_ action: ApplyAction) -> some View {
        if action.prefID != nil || action.directory != nil || action.menuBar != nil {
            Button("Apply Only This") { Task { await applyRow(action) } }
        }
        if action.prefID != nil {
            Button("Keep What This Mac Has (Update the Profile)") { revert(action) }
            Button("Open in Settings") { if let id = action.prefID { state.reveal(id) } }
        }
    }

    private func revert(_ action: ApplyAction) {
        guard let id = action.prefID, let def = PreferenceCatalog.byID[id],
              let origin = state.controlOrigin(for: def) else { return }
        if let live = state.liveValue(def) { state.set(def, to: live, in: origin.profile) }
        else { state.remove(def, from: origin.profile) }
        Task { await refreshPlan() }
    }

    @MainActor
    private func applyRow(_ action: ApplyAction) async {
        let profile = state.effective
        running = true
        let ok: Bool = await Task.detached(priority: .userInitiated) {
            if let id = action.prefID, let value = profile.preferences[id] {
                return Setup.applyPreferences([id: value], log: { _ in })
            }
            if let dir = action.directory { return Setup.createDirectories([dir], log: { _ in }) }
            if let change = action.menuBar { return Setup.applyMenuBar([change.item.name: change.wanted], log: { _ in }) }
            return false
        }.value
        if !ok { state.errorMessage = "“\(action.title)” could not be applied." }
        await state.reloadLive()
        running = false
        plan = await state.computeApplyPlan()
    }

    /// Apps the profiles want that come from the web: Apply cannot install them, so it reminds you.
    @ViewBuilder
    private var manualAppsSection: some View {
        let missing = state.effective.packages.manual.filter { AppIconIndex.path(for: [$0.name]) == nil }
        if !missing.isEmpty {
            Section {
                ForEach(missing) { entry in
                    HStack(spacing: 10) {
                        Image(systemName: "globe").foregroundStyle(.orange).frame(width: 22)
                        Text(entry.name)
                        Spacer()
                        Button { openInstallerSearch(for: entry.name) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                            .help("Search the web for the installer")
                    }
                }
            } header: {
                Label("Install by hand (\(missing.count))", systemImage: "globe")
            } footer: {
                Text("Ignition can't install these. Download them yourself; they leave this list once they are installed.")
            }
        }
    }

    /// Saved menu bar apps Ignition cannot switch itself: the ones to hide that macOS does not list yet (or all of them
    /// when macOS keeps the list in a way Ignition does not know). Without Full Disk Access nothing is listed here:
    /// the permission is asked for at the top, and with it Ignition sets them itself.
    private var menuBarReminders: [String: MenuBarVisibility] {
        guard state.menuBar != .noAccess else { return [:] }
        return state.menuBarByHand
    }

    @ViewBuilder
    private var reminderSection: some View {
        let byHand = menuBarReminders
        if !byHand.isEmpty {
            Section {
                ForEach(MenuBarVisibility.allCases) { visibility in
                    let apps = byHand.filter { $0.value == visibility }.keys.sorted()
                    if !apps.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: visibility == .allowed ? "checkmark.circle.fill" : "eye.slash.fill")
                                .foregroundStyle(visibility == .allowed ? .green : .orange)
                            Text("\(visibility == .allowed ? "Allow" : "Hide"): \(apps.joined(separator: ", "))").foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Open System Settings") { openSettings(MenuBarSettings.settingsURL) }.buttonStyle(.glass)
            } header: { Text("Do by hand") } footer: {
                if state.menuBar?.items == nil { Text("This version of macOS keeps the list in a way Ignition does not know yet.") }
                else { Text("macOS lists an app once it has shown its icon. Open these, then Apply hides them.") }
            }
        }
    }

    private func openSettings(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(output.joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(10)
                    .id("end")
            }
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
            .padding([.horizontal, .bottom])
            .onChange(of: output.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        }
        .frame(height: 200)
    }

    // MARK: Actions

    private func saveOptions() {
        state.setApplySteps(draft)
        plan = nil
        Task { await refreshPlan() }
    }

    private func refreshPlan() async {
        await state.reloadLive()
        plan = await state.computeApplyPlan()
    }

    @MainActor
    private func run(only: ApplyStep? = nil) async {
        guard let planned = plan?.filter({ only == nil || $0.step == only }), !planned.isEmpty else { return }
        running = true
        output = []
        results = [:]
        let profile = state.effective
        let names = state.layers
        let setsValues = planned.contains { $0.prefID != nil }
        let setsMenuBar = planned.contains { $0.menuBar != nil }
        let wallpaper = planned.first { $0.wallpaper != nil || $0.wallpaperStop }
        let live = LineSink { line in Task { @MainActor in output.append(line); noteProgress(line) } }
        let steps = ApplyStep.allCases.filter { step in planned.contains { $0.step == step } }
        stepTotal = steps.count
        stepNumber = 0
        doneItems = []
        currentItem = nil
        failedItems = []
        itemNames = Set(planned.filter { $0.step == .packages && $0.storeID == nil && $0.title != "Install Homebrew" }.map(\.title))
        itemTotal = itemNames.count
        runStarted = Date()
        lastLine = Date()
        now = Date()

        for step in steps {
            stepNumber += 1
            runningStep = step
            currentItem = nil
            lastLine = Date()
            output.append("▶ \(step.title)")
            let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
                let log: Setup.Log = { live.send($0) }
                switch step {
                case .folders: return Setup.createDirectories(profile.directories, log: log)
                case .packages: return Setup.installPackages(profile.packages, tools: .ignitionTools(for: profile), log: log)
                case .dotfiles: return Setup.linkDotfiles(profiles: names, copyFiles: profile.copyFiles, log: log)
                case .preferences:
                    // Only the part that differs: settings restart the Dock and Finder, the menu bar restarts Control Center.
                    let settings = !setsValues || Setup.applyPreferences(profile.preferences, log: log)
                    let bar = !setsMenuBar || Setup.applyMenuBar(profile.menuBarApps, log: log)
                    var wall = true
                    if let wallpaper {
                        if let file = wallpaper.wallpaper { wall = Wallpaper.apply(file, log: log) } else { Wallpaper.stopKeeping(log: log) }
                    }
                    return settings && bar && wall
                case .dock: return profile.dock.map { Setup.applyDock($0, log: log) } ?? true
                case .sidebar: return profile.finderSidebar.map { Setup.applySidebar($0, log: log) } ?? true
                case .startup: return Setup.applyStartup(profile.startup, log: log)
                }
            }.value
            results[step] = ok
            if step == .packages, let last = currentItem, !failedItems.contains(last) { doneItems.insert(last) }
            output.append(ok ? "✓ \(step.title) done\n" : "✗ \(step.title) had problems\n")
        }
        runningStep = nil
        currentItem = nil
        await state.reloadLive()
        if only == nil, results.values.contains(true) { state.markApplied() }
        running = false
        run_.generation += 1
        plan = await state.computeApplyPlan()
    }
}

/// Lets background work report lines back to the UI.
final class LineSink: @unchecked Sendable {
    private let handler: (String) -> Void
    init(_ handler: @escaping (String) -> Void) { self.handler = handler }
    func send(_ line: String) { handler(line) }
}


extension AppState {
    /// Extensions and plugins installed in VS Code, Android Studio and the other tools that no profile lists (nor ignores),
    /// per tool, in the order of the Extensions page.
    func unsavedExtensions(store: BrewStore) -> [(tool: ExtensionTool, refs: [PackageRef])] {
        ExtensionTool.all.compactMap { tool in
            let installed = tool.id == "vscode" ? store.vscodeInstalled : (store.pluginsInstalled[tool.id] ?? [])
            let refs = installed.sorted().map { tool.id == "vscode" ? PackageRef.vscode($0) : PackageRef.plugin(tool.id, $0) }
                .filter { store.isUnassigned($0, state: self) }
            return refs.isEmpty ? nil : (tool, refs)
        }
    }

    /// Settings this Mac has set to something other than the macOS default that no profile lists.
    var unplannedSettings: [PreferenceDef] {
        PreferenceCatalog.all.filter { isChangedHere($0) && !isPlanned($0) }
    }

    /// This Mac has a value other than the macOS default.
    func isChangedHere(_ def: PreferenceDef) -> Bool {
        // A custom keyboard layout has no macOS default to compare with: any layout other than U.S. is a change.
        if def.custom == .inputSource {
            return (live[def.id]?.stringValue ?? "").isEmpty == false
        }
        guard let value = live[def.id], let standard = def.osDefault else { return false }
        return value != standard
    }
}


/// Choose how Ignition gets administrator rights: type the password once, or let macOS ask every time.
struct AdminPasswordRow: View {
    @State private var mode: PrivilegedMode? = Privileged.mode

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield").font(.title3).foregroundStyle(.secondary).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text("Administrator password").font(.headline)
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("", selection: Binding(get: { mode }, set: { mode = $0; Privileged.mode = $0 })) {
                Text("Ask me when needed").tag(PrivilegedMode?.none)
                Text("Enter it in Ignition").tag(PrivilegedMode?.some(.remember))
                Text("Enter on macOS screen").tag(PrivilegedMode?.some(.system))
            }
            .labelsHidden().fixedSize()
        }
    }

    private var caption: String {
        switch mode {
        case .none: return "Ignition asks the first time a change needs it."
        case .remember?: return "You type it into Ignition once; it stays in memory until you quit."
        case .system?: return "macOS shows its own password screen for each change. Ignition never sees the password."
        }
    }
}
