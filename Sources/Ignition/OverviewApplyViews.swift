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
    /// Hidden rows: row id to the state it was hidden in (it comes back when that changes).
    @State private var hidden: [String: String] = (AppPaths.defaults.dictionary(forKey: "hiddenTodos") as? [String: String]) ?? [:]
    @State private var showHidden = false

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
        let visible = all.filter { !$0.hideable || hidden[$0.id] != $0.signature || showHidden }
        let hiddenCount = all.count - all.filter { !$0.hideable || hidden[$0.id] != $0.signature }.count
        let unsaved = visible.filter { $0.saveAll != nil }
        let others = visible.filter { $0.saveAll == nil }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if visible.isEmpty {
                    NavCard(symbol: "checkmark.circle.fill", color: .green, title: "Everything is saved and applied",
                            detail: "Ignition shows here when something on this Mac is not saved yet.") {}
                }
                // First what to put on this Mac, when a setup was restored.
                ForEach(others.filter { $0.id == "apply" }) { todo in navRow(todo) }
                if !unsaved.isEmpty { unsavedCard(unsaved) }
                ForEach(others.filter { $0.id != "apply" }) { todo in navRow(todo) }
                HStack(spacing: 16) {
                    if hiddenCount > 0 {
                        Button(showHidden ? "Hide dismissed items" : "Show \(hiddenCount) dismissed item\(hiddenCount == 1 ? "" : "s")") {
                            showHidden.toggle()
                        }
                    }
                    Button("Restore from a Backup…") { state.restoreBackupInteractively() }
                }
                .buttonStyle(.link).font(.callout)
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
        .task { await updater.check() }
    }

    /// Everything this Mac has that the setup does not: one card, one row per part, one button for all of it.
    /// A row opens its page for a look; "Save" on a row saves just that part.
    private func unsavedCard(_ rows: [Todo]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Not Saved Yet").font(.title3.weight(.semibold))
                    Text("Click a row to look it over, or save it right away.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if state.simpleMode {
                    Button("Save Everything") { for r in rows { r.saveAll?(state.mainProfile) } }
                        .buttonStyle(.glassProminent).controlSize(.large)
                } else {
                    Menu("Save Everything") {
                        ForEach(state.profileNames, id: \.self) { name in
                            Button(state.label(of: name)) { for r in rows { r.saveAll?(name) } }
                        }
                    }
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
                    Button(todo.saveLabel == "Save All" ? "Save" : todo.saveLabel) { saveAll(state.mainProfile) }
                        .buttonStyle(.glass).controlSize(.small)
                } else {
                    Menu("Save") {
                        ForEach(state.profileNames, id: \.self) { name in Button(state.label(of: name)) { saveAll(name) } }
                    }
                    .menuStyle(.button).buttonStyle(.glass).controlSize(.small).fixedSize()
                }
            }
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            if todo.hideable { hideButton(todo) }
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

    private func hideButton(_ todo: Todo) -> some View {
        let isHidden = hidden[todo.id] == todo.signature
        return Button {
            if isHidden { hidden[todo.id] = nil } else { hidden[todo.id] = todo.signature }
            AppPaths.defaults.set(hidden, forKey: "hiddenTodos")
        } label: {
            Image(systemName: isHidden ? "arrow.uturn.backward.circle.fill" : "xmark.circle.fill")
                .font(.title3).foregroundStyle(.tertiary)
        }
        .buttonStyle(.plain)
        .help(isHidden ? "Show it again" : "Not needed: hide this until it changes")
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
            if todo.hideable { hideButton(todo) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    // MARK: What needs doing

    /// Most important first; the backup comes last because it covers everything above it.
    private var todos: [Todo] {
        var out: [Todo] = []
        // On a Mac set up from a backup: putting it in place comes first.
        if let count = state.planCheck?.count, count > 0, state.planCheck?.fingerprint == state.planFingerprint {
            out.append(Todo(id: "apply", signature: "\(count)", symbol: "play.circle.fill", color: .orange,
                            title: state.device.lastApplied == nil ? "Set up this Mac: \(count) change\(count == 1 ? "" : "s")"
                                : "\(count) change\(count == 1 ? "" : "s") to apply",
                            detail: "Review what differs from your setup and apply it.", hideable: false) {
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
                guard let first = ordered.first else { return }
                for c in ordered { settingsMemory.filters[c] = .open; settingsMemory.profileFilters[c] = nil }
                state.navigate(to: .pref(first))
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
                                let unsaved = refs.filter { !store.isSaved($0, state: state) }
                                Task { await store.saveAll(unsaved, to: target, state: state) }
                            }) {
                installedMemory.scope = nil
                installedMemory.needsProfileOnly = true
                installedMemory.updatesOnly = false
                installedMemory.sourceFilter = .all
                installedMemory.query = ""
                state.navigate(to: .brewInstalled)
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
                                    let items = await Task.detached { Setup.systemLoginItems() }.value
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
                                    let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(rel)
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
    @State private var running = false
    @State private var output: [String] = []
    @State private var plan: [ApplyAction]?
    @State private var results: [ApplyStep: Bool] = [:]
    @State private var draft: Set<ApplyStep> = Set(ApplyStep.allCases)
    @State private var showOptions = false

    private var firstRun: Bool { state.device.lastApplied == nil }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                headerSection
                if firstRun, plan?.isEmpty == false { beforeYouStart }
                planSections
                manualAppsSection
                reminderSection
            }
            .formStyle(.grouped)
            .frame(maxHeight: .infinity)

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
        .onAppear { draft = state.enabledSteps }
        .task(id: "\(state.applyConfigured)|\(state.planFingerprint)|\(state.enabledSteps.count)") { await refreshPlan() }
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
                Image(systemName: symbol)
                    .font(.system(size: 26))
                    .foregroundStyle(color)
                    .frame(width: 52, height: 52)
                    .glassEffect(.regular.tint(color.opacity(0.25)), in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title3.bold())
                    Text(subtitle).foregroundStyle(.secondary)
                }
                Spacer()
                Button { Task { await run() } } label: {
                    if running { ProgressView().controlSize(.small) }
                    else { Text(firstRun ? "Set up this Mac" : "Apply all") }
                }
                .buttonStyle(.glassProminent)
                .disabled(running || (plan?.isEmpty ?? true) || !state.hasConfig)
            }
            .padding(.vertical, 6)
        }
    }

    /// Shown until the first Apply: what setting up a new Mac involves, so nothing comes as a surprise.
    private var beforeYouStart: some View {
        Section {
            Label("Sign in to the App Store first, so App Store apps can be installed.", systemImage: "bag")
            Label("If Homebrew is missing, its installer opens in Terminal and asks for your Mac password. Ignition waits for it.", systemImage: "terminal")
            Label("Keep the Mac connected to power and the internet. Installing many apps can take a while.", systemImage: "powerplug")
        } header: {
            Text("Before You Start")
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
            return state.device.lastApplied.map { "Last applied \(ago($0)). Nothing differs from your profiles." } ?? "Nothing differs from your profiles."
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
                            Image(systemName: "plus.circle.fill").foregroundStyle(.green)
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

    /// Right-click menu of a row: apply just this one, or take over what this Mac has. The same menu everywhere;
    /// the whole section is applied with "Apply section" in its header.
    @ViewBuilder
    private func rowMenu(_ action: ApplyAction) -> some View {
        if action.prefID != nil || action.directory != nil {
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
                Text("Not in Homebrew or the App Store, so Apply cannot install them. Search for the installer; they leave this list once the app is in Applications.")
            }
        }
    }

    @ViewBuilder
    private var reminderSection: some View {
        let menuBar = state.effective.menuBarApps
        if !menuBar.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(MenuBarSettings.title).font(.headline)
                        Spacer()
                        Button("Open System Settings") {
                            if let url = URL(string: MenuBarSettings.settingsURL) { NSWorkspace.shared.open(url) }
                        }.buttonStyle(.glass)
                    }
                    ForEach(MenuBarVisibility.allCases) { visibility in
                        let apps = menuBar.filter { $0.value == visibility }.keys.sorted()
                        if !apps.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: visibility == .allowed ? "checkmark.circle.fill" : "eye.slash.fill")
                                    .foregroundStyle(visibility == .allowed ? .green : .orange)
                                Text("\(visibility == .allowed ? "Allow" : "Hide"): \(apps.joined(separator: ", "))")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: { Text("Do by hand") } footer: { Text("macOS does not allow scripts to change these.") }
        }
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
        let live = LineSink { line in Task { @MainActor in output.append(line) } }

        for step in ApplyStep.allCases where planned.contains(where: { $0.step == step }) {
            output.append("▶ \(step.title)")
            let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
                let log: Setup.Log = { live.send($0) }
                switch step {
                case .folders: return Setup.createDirectories(profile.directories, log: log)
                case .packages: return Setup.installPackages(profile.packages, tools: .ignitionTools(for: profile), log: log)
                case .dotfiles: return Setup.linkDotfiles(profiles: names, copyFiles: profile.copyFiles, log: log)
                case .preferences: return Setup.applyPreferences(profile.preferences, log: log)
                case .dock: return profile.dock.map { Setup.applyDock($0, log: log) } ?? true
                case .sidebar: return profile.finderSidebar.map { Setup.applySidebar($0, log: log) } ?? true
                case .startup: return Setup.applyStartup(profile.startup, log: log)
                }
            }.value
            results[step] = ok
            output.append(ok ? "✓ \(step.title) done\n" : "✗ \(step.title) had problems\n")
        }
        await state.reloadLive()
        if only == nil, results.values.contains(true) { state.markApplied() }
        running = false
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
