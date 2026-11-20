import SwiftUI
import AppKit
import IgnitionCore

// MARK: - Overview

struct OverviewView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: BrewStore
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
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

                if !state.hasConfig {
                    startSection
                } else {
                    statusList
                }

            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
        }
        .navigationTitle("Overview")
        .task { await updater.check() }
    }

    /// First launch (no profiles yet): the ways to begin. GitHub is one of them, not a requirement.
    private var startSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How do you want to start?").font(.title3.weight(.semibold))
            startCard("Use the starter setup", "The original author’s Base, Personal and Work profiles to build on.",
                      symbol: "wand.and.stars") { state.loadStarterConfig() }
            startCard("Start empty", "An empty Base profile; add your own settings, software and files.",
                      symbol: "square.dashed") { state.createProfile("base"); state.reloadProfiles() }
            startCard("Load a backup", "Pick a ZIP file you saved before, for example from another Mac.",
                      symbol: "archivebox") {
                if let file = state.chooseBackupFile() { state.restoreBackup(from: file.url) }
            }
            startCard("Connect GitHub", "Sync through your own private repository, and load your setup on every Mac.",
                      symbol: "icloud.and.arrow.down") {
                state.setSyncMode("github")
                state.navigate(to: .sync)
                state.showConnection = true
            }
        }
    }

    private func startCard(_ title: String, _ text: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title2).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(text).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    /// What needs attention on this Mac, most important first. Each row opens the place to deal with it.
    private var statusList: some View {
        let sync = state.syncKind
        let applyCount = state.planCheck?.count ?? state.pending.count
        let needsApply = state.needsApply
        let updates = store.updates.count
        let unplanned = state.unplannedCount(store: store)
        let unplannedSettings = state.unplannedSettings
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(state.device.deviceName).font(.subheadline).foregroundStyle(.secondary)
                ChipFlowLayout(spacing: 4) {
                    ForEach(state.layers, id: \.self) { name in ProfileChip(name: name, showName: true) }
                }
            }
            statusRow(symbol: needsApply ? "play.circle.fill" : "checkmark.circle.fill",
                      color: needsApply ? .orange : .green,
                      title: state.device.lastApplied == nil ? "Set up this Mac"
                          : (needsApply ? (applyCount > 0 ? "\(applyCount) change\(applyCount == 1 ? "" : "s") to apply" : "Changes to apply") : "This Mac matches your profiles"),
                      detail: needsApply ? "Review and apply what differs on this Mac." : (state.device.lastApplied.map { "Last applied \(ago($0))" } ?? ""),
                      goTo: .apply)
            if state.usesGitHub {
                statusRow(symbol: sync.symbol, color: sync.color, title: sync.summary,
                          detail: "", goTo: .sync)
            } else {
                statusRow(symbol: "archivebox", color: state.lastBackup == nil ? .orange : .secondary,
                          title: state.lastBackup.map { "Last backup \(ago($0))" } ?? "No backup yet",
                          detail: "Save your setup to a ZIP file you can keep anywhere.", goTo: .sync)
            }
            if updates > 0 {
                statusRow(symbol: "arrow.down.circle.fill", color: .orange,
                          title: "\(updates) app update\(updates == 1 ? "" : "s") available", detail: "Homebrew and App Store apps.", goTo: .brewInstalled)
            }
            if case .available(let version) = updater.status {
                Button { state.navigate(to: .settings) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(.orange).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ignition \(version) is available").font(.headline)
                            Text("Open Settings to update.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16))
                    .contentShape(.rect(cornerRadius: 16))
                }
                .buttonStyle(.plain)
            }
            if let first = unplannedSettings.first {
                statusRow(symbol: "slider.horizontal.3", color: .secondary,
                          title: "\(unplannedSettings.count) setting\(unplannedSettings.count == 1 ? "" : "s") changed here, not in any profile",
                          detail: "Add them to a profile to get them on your other Macs.", goTo: .pref(first.category))
            }
            if unplanned > 0 {
                statusRow(symbol: "square.stack.3d.up", color: .secondary,
                          title: "\(unplanned) installed here, not in any profile", detail: "Add them to a profile to get them on your other Macs.", goTo: .brewInstalled)
            }
        }
    }

    private func statusRow(symbol: String, color: Color, title: String, detail: String, goTo: Destination) -> some View {
        Button { state.navigate(to: goTo) } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title2).foregroundStyle(color).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func card(_ title: String, _ text: String, _ icon: String, goTo: Destination? = nil) -> some View {
        let content = HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title2).frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            if goTo != nil {
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        return Group {
            if let goTo {
                Button { state.navigate(to: goTo) } label: { content }
                    .buttonStyle(.plain)
                    .contentShape(.rect(cornerRadius: 18))
            } else {
                content
            }
        }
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
                if !state.applyConfigured {
                    optionsSection(first: true)
                } else {
                    headerSection
                    planSections
                    manualAppsSection
                    reminderSection
                }
            }
            .formStyle(.grouped)
            .frame(maxHeight: .infinity)

            if running || !output.isEmpty { logView }
        }
        .navigationTitle("Apply to this Mac")
        .toolbar { PageToolbar {
            if state.applyConfigured {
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
        .onAppear { if state.applyConfigured { draft = state.enabledSteps } }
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
        return "Not applied yet. Apply everything, or one section at a time. Right-click a row for more."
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
        guard state.applyConfigured else { return }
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
                case .packages: return Setup.installPackages(profile.packages, log: log)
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
        PreferenceCatalog.all.filter { def in
            guard let value = live[def.id], let standard = def.osDefault, value != standard else { return false }
            return !isPlanned(def)
        }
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
            Picker("", selection: Binding(
                get: { mode },
                set: { mode = $0; Privileged.mode = $0 })) {
                Text("Not chosen yet").tag(PrivilegedMode?.none)
                Text("Enter it once in Ignition").tag(PrivilegedMode?.some(.remember))
                Text("Ask macOS every time").tag(PrivilegedMode?.some(.system))
            }
            .labelsHidden().fixedSize()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private var caption: String {
        switch mode {
        case .none: return "Needed for some app updates and removals. Ignition asks the first time."
        case .remember?: return "You type it into Ignition once; it stays in memory until you quit."
        case .system?: return "macOS shows its own dialog each time; Ignition never sees your password."
        }
    }
}
