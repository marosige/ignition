import SwiftUI
import AppKit
import IgnitionCore

private let relative: RelativeDateTimeFormatter = {
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .full
    return f
}()

func ago(_ date: Date) -> String { relative.localizedString(for: date, relativeTo: Date()) }

struct SyncView: View {
    @EnvironmentObject var state: AppState
    @State private var showInfo = false

    var body: some View {
        let info = state.syncInfo
        let hasLocal = !state.changedFiles.isEmpty || (info?.ahead ?? 0) > 0
        let hasIncoming = (info?.behind ?? 0) > 0
        Form {
            Section { StatusCard() }
            if info?.kind == .conflict {
                Section {
                    ForEach(state.conflicts) { ConflictCard(conflict: $0) }
                } header: {
                    Text("Conflicts")
                } footer: {
                    Text("The same file was changed on this Mac and on GitHub. Pick the version to keep for each one.")
                }
            }
            if hasLocal && info?.kind != .conflict {
                Section {
                    ChangeList(side: .mine)
                } header: { Text("Changes to save") }
            }
            if hasIncoming && info?.kind != .conflict {
                Section {
                    ChangeList(side: .theirs)
                } header: { Text("New on GitHub") }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Save & Sync")
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await state.checkSync() } } label: {
                    Image(systemName: "arrow.clockwise").symbolEffect(.rotate, isActive: state.checking)
                }
                .help("Check GitHub now")
                .disabled(state.busy || !state.connected)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { showInfo = true } label: { Image(systemName: "info") }
                    .help("Details and history")
                    .popover(isPresented: $showInfo, arrowEdge: .bottom) { SyncInfoPopover() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { state.showConnection = true } label: { Image(systemName: "gearshape") }
                    .help("Connection settings")
            }
        } }
        .task { await state.checkSync() }
        .task(id: info?.conflicts ?? []) { if info?.kind == .conflict { await state.loadConflicts() } }
    }
}

enum ChangeSide: String, CaseIterable, Identifiable {
    case mine = "My changes", theirs = "On GitHub"
    var id: String { rawValue }
}

/// The changes between this Mac and GitHub in plain terms, grouped by profile.
/// Your own changes can be undone; settings open in the plan when clicked.
struct ChangeList: View {
    @EnvironmentObject var state: AppState
    let side: ChangeSide
    var onNavigate: (() -> Void)?
    @State private var changes: [PlanChange] = []
    @State private var loading = true
    /// Changes that were just undone: shown dimmed with a Redo button for a few seconds.
    @State private var undone: [UndoneChange] = []

    private struct UndoneChange: Identifiable {
        let change: PlanChange
        let index: Int
        let redo: (inout Profile) -> Void
        var id: UUID { change.id }
    }

    /// The live changes with the just-undone ones put back where they were.
    private var rows: [(change: PlanChange, undone: UndoneChange?)] {
        var rows: [(change: PlanChange, undone: UndoneChange?)] = changes.map { (change: $0, undone: nil) }
        for item in undone.sorted(by: { $0.index < $1.index }) {
            rows.insert((change: item.change, undone: item), at: min(item.index, rows.count))
        }
        return rows
    }

    private var reloadKey: String {
        "\(side.rawValue)|\(state.changedFiles)|\(state.syncInfo?.ahead ?? 0)|\(state.syncInfo?.behind ?? 0)"
    }

    private var profileNames: [String] {
        var seen = Set<String>()
        return rows.map(\.change.profile).filter { seen.insert($0).inserted }
    }

    var body: some View {
        Group {
            if loading && changes.isEmpty {
                ProgressView().controlSize(.small)
            } else if rows.isEmpty {
                Text(side == .mine ? "Nothing changed on this Mac" : "Nothing new on GitHub").foregroundStyle(.secondary)
            } else {
                ForEach(profileNames, id: \.self) { name in
                    HStack(spacing: 6) {
                        ProfileChip(name: name, showName: true)
                        Spacer()
                        if undoableCount(in: name) > 1 {
                            Button {
                                undoAll(in: name)
                            } label: { Label("Undo all", systemImage: "arrow.uturn.backward") }
                            .buttonStyle(.glass).controlSize(.small)
                            .help("Put every change in this profile back the way it is on GitHub")
                        }
                    }
                    ForEach(rows.filter { $0.change.profile == name }, id: \.change.id) { row($0.change, undone: $0.undone) }
                }
            }
        }
        .task(id: reloadKey) { await load() }
    }

    private func row(_ change: PlanChange, undone item: UndoneChange?) -> some View {
        let canOpen = side == .mine && change.prefID != nil && item == nil
        return HStack(spacing: 10) {
            Image(systemName: change.kind.symbol).foregroundStyle(change.kind.color)
            Image(systemName: change.symbol).foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(change.title).strikethrough(item != nil)
                if let detail = change.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if let item {
                Button {
                    redo(item)
                } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                .buttonStyle(.glass).controlSize(.small)
                .help("Make this change again")
            } else if side == .mine, change.undo != nil {
                Button {
                    undo(change)
                } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .buttonStyle(.glass).controlSize(.small)
                .help("Put it back the way it is on GitHub")
            }
            if canOpen { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
        }
        .opacity(item == nil ? 1 : 0.5)
        .contentShape(Rectangle())
        .onTapGesture {
            guard canOpen, let id = change.prefID else { return }
            onNavigate?()
            state.reveal(id)
        }
    }

    private func undoableCount(in profile: String) -> Int {
        side == .mine ? changes.filter { $0.profile == profile && $0.undo != nil }.count : 0
    }

    private func undoAll(in profile: String) {
        for change in changes where change.profile == profile && change.undo != nil { undo(change) }
    }

    private func undo(_ change: PlanChange) {
        guard let before = state.profiles[change.profile] else { return }
        let index = changes.firstIndex { $0.id == change.id } ?? changes.count
        state.undo(change)
        guard let after = state.profiles[change.profile] else { return }
        let item = UndoneChange(change: change, index: index,
                                redo: AppState.redoPatch(before: before, after: after))
        undone.append(item)
        changes.removeAll { $0.id == change.id }
        Task {
            await load()
            try? await Task.sleep(for: .seconds(5))
            undone.removeAll { $0.id == item.id }
        }
    }

    private func redo(_ item: UndoneChange) {
        state.redo(item.redo, profile: item.change.profile)
        undone.removeAll { $0.id == item.id }
        Task { await load() }
    }

    private func load() async {
        guard let sync = state.sync else { return }
        loading = true
        let diffSide: GitSync.DiffSide = side == .mine ? .mine : .theirs
        let folder = AppPaths.normalizeFolder(state.device.configFolder)
        let deltas = await Task.detached { AppState.loadDeltas(sync: sync, side: diffSide, folder: folder) }.value
        changes = deltas.flatMap { state.planChanges($0) }
        loading = false
    }
}

// MARK: - Connection (rarely touched, so it lives behind the gear)

struct ConnectionSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    /// Shown as a page of its own (the GitHub side of Save & Sync before anything is connected), not as a sheet.
    var inline = false
    @State private var showAdvanced = false
    @State private var showGuide = false
    @State private var copied = false

    /// A name to suggest for the repository.
    private let suggestedRepoName = "ignition-data"

    @State private var showHelp = false

    var body: some View {
        if inline { loginBody } else { sheetBody }
    }

    /// Connect (the button, or Return in one of the fields once both are filled in).
    private func connectFromLogin() {
        guard !state.busy, !state.device.repository.isEmpty, !state.token.isEmpty else { return }
        Task {
            await state.connect()
            if state.connected, state.errorMessage == nil { state.justConnected = true }
        }
    }

    /// The GitHub side before anything is connected: a sign-in screen, with the guide one click away.
    private var loginBody: some View {
        ScrollView {
            VStack(spacing: 22) {
                SyncHeader(symbol: "icloud.and.arrow.up.fill", color: .black,
                           title: "Connect to GitHub",
                           subtitle: "Your setup is kept in a private repository in your own GitHub account.")
                VStack(spacing: 0) {
                    // The content types let a password manager offer the saved repository and token.
                    HStack {
                        AutofillField(text: $state.device.repository, prompt: "owner/repo or GitHub URL", focusOnAppear: true,
                                      onSubmit: connectFromLogin)
                        FieldInfo("The private repository in your GitHub account where Ignition keeps your setup, written as owner/name.")
                    }
                    .padding(14)
                    Divider()
                    HStack {
                        AutofillField(text: $state.token, prompt: "Fine-grained personal access token", secure: true,
                                      onSubmit: connectFromLogin)
                        FieldInfo("The key that lets Ignition write to that one repository. It expires; when it does, create a new one and paste it here. It is kept in your Keychain.")
                    }
                    .padding(14)
                }
                .textFieldStyle(.plain)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
                .frame(maxWidth: 420)
                Button(action: connectFromLogin) {
                    Text(state.busy ? "Connecting…" : "Connect").frame(minWidth: 140).padding(.vertical, 3)
                }
                .buttonStyle(.glassProminent).controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(state.busy || state.device.repository.isEmpty || state.token.isEmpty)
                Button { showHelp = true } label: { Label("How do I set this up?", systemImage: "questionmark.circle") }
                    .buttonStyle(.link)
            }
            .padding(.horizontal, 28).padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Save & Sync")
        .sheet(isPresented: $showHelp) {
            VStack(spacing: 0) {
                ScrollView { guide.padding(24) }
                HStack { Spacer(); Button("Done") { showHelp = false }.buttonStyle(.glassProminent) }.padding()
            }
            .frame(width: 560, height: 620)
        }
    }

    private var sheetBody: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    DisclosureGroup(isExpanded: $showGuide) {
                        guide.padding(.vertical, 6)
                    } label: {
                        Label("How do I set this up?", systemImage: "questionmark.circle")
                            .font(.headline)
                    }
                }
                Section {
                    // The content types let a password manager (Apple Passwords, 1Password…) offer the saved
                    // credentials: repository as the username, token as the password.
                    AutofillField(text: $state.device.repository, prompt: "owner/repo or GitHub URL")
                    AutofillField(text: $state.token, prompt: "Fine-grained personal access token", secure: true)
                    TextField("Device name", text: $state.device.deviceName, prompt: Text("Mac mini"))
                    DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                        TextField("Config folder in the repo", text: $state.device.configFolder, prompt: Text("ignition"))
                        TextField("Branch", text: $state.device.branch, prompt: Text("Repository default"))
                        Text("A branch that does not exist yet is created on the first save.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("GitHub connection")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("The token is stored in your Keychain, never in the plan or the uploaded files.")
                        Text("Tip: save the repository as the username and the token as the password in Apple Passwords (or your password manager). Then every Mac can fill them in for you.")
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                if !inline { Button("Done") { state.saveCredentials(); dismiss() }.buttonStyle(.glass) }
                Spacer()
                Button(state.connected ? "Save and reconnect" : "Connect") {
                    Task {
                        await state.connect()
                        if state.connected, state.errorMessage == nil, !inline { dismiss() }
                    }
                }
                .buttonStyle(.glassProminent)
                .disabled(state.busy || state.device.repository.isEmpty || state.token.isEmpty)
            }
            .padding()
        }
        .frame(width: 560, height: 640)
        .onAppear { showGuide = state.device.repository.isEmpty || state.token.isEmpty }
    }

    // MARK: Guide

    /// Three steps to get a private repository and a token, and what each field means.
    private var guide: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Your setup is saved to a private repository in your own GitHub account. You need an account, a repository and a key (token) that lets Ignition write to it.")
                .foregroundStyle(.secondary)
            step(1, "Create a GitHub account", "Free. Skip this if you already have one.",
                 link: "Create an account", url: "https://github.com/signup")
            step(2, "Create a private repository", "Choose Private and tick “Add a README”.",
                 link: "Create a repository", url: "https://github.com/new") {
                HStack(spacing: 8) {
                    Text("Name, for example").foregroundStyle(.secondary)
                    Text(suggestedRepoName).font(.body.monospaced())
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(suggestedRepoName, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(.borderless)
                }
            }
            step(3, "Create an access token", "A fine-grained token for that one repository only, with the permission Contents: Read and write. GitHub shows it once, so copy it right away.",
                 link: "Create a token", url: "https://github.com/settings/personal-access-tokens/new")
            step(4, "Paste them below", "The repository as owner/name (for example you/\(suggestedRepoName)) and the token. Press Connect.", link: nil, url: nil)
        }
    }

    private func step(_ number: Int, _ title: String, _ text: String, link: String?, url: String?) -> some View {
        step(number, title, text, link: link, url: url) { EmptyView() }
    }

    private func step<Extra: View>(_ number: Int, _ title: String, _ text: String, link: String?, url: String?,
                                   @ViewBuilder extra: () -> Extra) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.callout.weight(.bold))
                .frame(width: 26, height: 26)
                .background(Color.accentColor.opacity(0.2), in: .circle)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                extra()
                if let link, let url, let destination = URL(string: url) {
                    Link(destination: destination) { Label(link, systemImage: "arrow.up.right.square") }
                }
            }
        }
    }

}

/// Right after connecting from the sign-in screen: the one thing worth checking, this Mac's name.
struct ConnectedSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    /// Decided when the sheet opens, so it stays while the switches are used.
    @State private var asksProfiles = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 40)).foregroundStyle(.green)
            Text("Connected").font(.title2.bold())
            Text("Your setup is synced with \(state.device.repository).")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 6) {
                Text("Name of this Mac").font(.headline)
                TextField("Name of this Mac", text: $state.device.deviceName, prompt: Text("Mac mini"))
                    .textFieldStyle(.roundedBorder)
                Text("Shown next to the changes it saves, so you can tell your Macs apart.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if asksProfiles {
                ProfilePicker()
            }
            Button("Done") {
                if state.profileNames.count > 1 { state.device.profilesChosen = true }
                state.saveDevice(); state.refreshLive(); dismiss()
            }
            .buttonStyle(.glassProminent).controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .padding(28)
        .frame(width: 400)
        .onAppear { asksProfiles = state.needsProfileChoice }
    }
}

/// Which profiles this Mac follows: one switch per profile.
struct ProfilePicker: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Profiles on this Mac").font(.headline)
            VStack(spacing: 0) {
                ForEach(Array(state.profileNames.enumerated()), id: \.element) { index, name in
                    if index > 0 { Divider() }
                    let on = state.device.activeProfiles.contains(name)
                    HStack {
                        ProfileChip(name: name, showName: true)
                        Spacer()
                        Toggle("", isOn: Binding(get: { on }, set: { _ in state.toggleActive(name) }))
                            .labelsHidden().toggleStyle(.switch)
                            .disabled(on && state.device.activeProfiles.count <= 1)
                    }
                    .padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 12)
            .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 10))
            Text("Choose the profiles this Mac follows. You can change this later on the Profiles page.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// After loading a backup file that holds several profiles: which ones this Mac follows.
struct ProfilesAskSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.2.crop.square.stack.fill").font(.system(size: 36)).foregroundStyle(Color.accentColor)
            Text("Which profiles are on this Mac?").font(.title2.bold())
            ProfilePicker()
            Button("Continue") {
                state.device.profilesChosen = true
                state.saveDevice(); state.refreshLive(); dismiss()
                state.navigate(to: .apply)
            }
            .buttonStyle(.glassProminent).controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .padding(28)
        .frame(width: 400)
    }
}

/// A small ⓘ next to a field: what it is, in a popover.
struct FieldInfo: View {
    let text: String
    @State private var open = false
    init(_ text: String) { self.text = text }

    var body: some View {
        Button { open.toggle() } label: { Image(systemName: "info.circle").foregroundStyle(.secondary) }
            .buttonStyle(.plain)
            .popover(isPresented: $open, arrowEdge: .trailing) {
                Text(text).fixedSize(horizontal: false, vertical: true).padding(14).frame(width: 280)
            }
    }
}

// MARK: - Info (for the curious)

struct SyncInfoPopover: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sync details").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                row("Repository", GitSync.normalize(state.device.repository))
                row("Branch", state.syncInfo?.branch ?? (state.device.branch.isEmpty ? "default" : state.device.branch))
                row("Folder", state.device.configFolder)
                row("Local copy", AppPaths.repo.path)
            }
            .font(.caption)
            if !state.changedFiles.isEmpty {
                Divider()
                Text("Changed files (\(state.changedFiles.count))").font(.subheadline.bold())
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(state.changedFiles, id: \.self) { Text($0).font(.caption.monospaced()).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
            }
            Divider()
            Text("History").font(.subheadline.bold())
            if state.commits.isEmpty {
                Text("No commits yet").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(state.commits, id: \.self) { Text($0).font(.caption.monospaced()).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }
            HStack {
                Button("Show local copy in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AppPaths.repo]) }
                    .buttonStyle(.glass)
                Button("Technical diff…") { state.showDiff = true }
                    .buttonStyle(.glass)
            }
        }
        .padding(16)
        .frame(width: 440)
    }

    private func row(_ key: String, _ value: String) -> some View {
        GridRow {
            Text(key).foregroundStyle(.secondary)
            Text(value.isEmpty ? "–" : value).textSelection(.enabled).lineLimit(2)
        }
    }
}

// MARK: - Status

struct StatusCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let kind = state.syncKind
        let info = state.syncInfo
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 26))
                    .foregroundStyle(kind.color)
                    .frame(width: 52, height: 52)
                    .glassEffect(.regular.tint(kind.color.opacity(0.25)), in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title(kind)).font(.title3.bold())
                    Text(kind.summary).foregroundStyle(.secondary)
                    if let info { detail(info) }
                }
            }
            if let info, kind != .unconfigured, kind != .notConnected { versions(info) }
            HStack {
                Button { Task { await state.syncPrimary() } } label: {
                    Text(kind == .conflict ? "Finish and save" : kind.buttonTitle)
                }
                .buttonStyle(.glassProminent)
                .disabled(state.busy || (kind == .conflict && !(state.conflicts.count > 0
                    && state.conflicts.allSatisfy { state.conflictChoices[$0.file] != nil })))
                if kind == .conflict {
                    Button("Cancel merge", role: .destructive) { Task { await state.abortMerge() } }
                        .buttonStyle(.glass)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func title(_ kind: SyncKind) -> String {
        switch kind {
        case .upToDate: return "In sync"
        case .needsPush: return "Changes to save"
        case .needsPull: return "Updates available"
        case .diverged: return "Both sides changed"
        case .conflict: return "Conflict"
        case .error: return "GitHub unreachable"
        case .unconfigured: return "Not set up"
        case .notConnected: return "Not connected"
        }
    }

    @ViewBuilder
    private func detail(_ info: SyncInfo) -> some View {
        if let error = info.error {
            Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)
        } else {
            if info.behind > 0, let remote = info.remote {
                Label("\(info.behind) update\(info.behind == 1 ? "" : "s") on GitHub, latest from \(remote.device), \(ago(remote.date))", systemImage: "arrow.down.circle")
                    .foregroundStyle(.orange)
            }
            let count = state.changeCount
            if count > 0 {
                Label("\(count) change\(count == 1 ? "" : "s") not on GitHub yet", systemImage: "arrow.up.circle")
                    .foregroundStyle(.orange)
            }
            if info.kind == .upToDate {
                Label("No updates", systemImage: "checkmark").foregroundStyle(.green)
            }
        }
    }

    private func versions(_ info: SyncInfo) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
            GridRow {
                Text("This Mac").foregroundStyle(.secondary)
                Text(commit(info.local))
            }
            GridRow {
                Text("GitHub").foregroundStyle(.secondary)
                Text(info.remoteBranchExists ? commit(info.remote) : "branch “\(info.branch)” not on GitHub yet")
            }
            GridRow {
                Text("Checked").foregroundStyle(.secondary)
                Text(ago(info.checkedAt))
            }
        }
        .font(.caption)
    }

    private func commit(_ c: CommitInfo?) -> String {
        guard let c else { return "nothing saved yet" }
        return "\(c.hash) · \(c.device) · \(ago(c.date))"
    }
}

// MARK: - Diff

/// Full-screen view of the same changes, with the raw diff for the curious.
struct DiffSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var side: ChangeSide = .mine
    @State private var raw: [FileDiff] = []
    @State private var technical = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Changes").font(.headline)
                Picker("", selection: $side) { ForEach(ChangeSide.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                Spacer()
                Toggle("Technical", isOn: $technical).toggleStyle(.button).buttonStyle(.glass)
                Button("Done") { dismiss() }.buttonStyle(.glass)
            }
            .padding()
            Divider()
            if technical {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(raw) { file in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(file.path).font(.subheadline.bold())
                                DiffText(text: file.text)
                            }
                        }
                    }
                    .padding()
                }
            } else {
                Form { Section { ChangeList(side: side, onNavigate: { dismiss() }) } }
                    .formStyle(.grouped)
            }
        }
        .frame(width: 720, height: 560, alignment: .top)
        .task(id: side) {
            guard let sync = state.sync else { return }
            let s = side
            raw = await Task.detached { s == .mine ? sync.localDiff() : sync.incomingDiff() }.value
        }
    }
}

struct DiffText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                Text(line.isEmpty ? " " : line)
                    .font(.caption.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .background(background(line))
            }
        }
        .textSelection(.enabled)
        .clipShape(.rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
    }

    private func background(_ line: String) -> Color {
        if line.hasPrefix("+") { return .green.opacity(0.18) }
        if line.hasPrefix("-") { return .red.opacity(0.18) }
        if line.hasPrefix("@@") { return .blue.opacity(0.12) }
        return .clear
    }
}

// MARK: - Conflicts

/// One conflicted file: what each side did, and which version to keep.
struct ConflictCard: View {
    @EnvironmentObject var state: AppState
    let conflict: ConflictInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if let profile = conflict.profile { ProfileChip(name: profile, showName: true) }
                Text(conflict.profile == nil ? conflict.file : "settings, software and layout")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 12) {
                side("This Mac", systemImage: "laptopcomputer", changes: conflict.mine, text: conflict.mineText, mine: true)
                side("GitHub", systemImage: "icloud", changes: conflict.theirs, text: conflict.theirsText, mine: false)
            }
        }
        .padding(.vertical, 6)
    }

    private func side(_ title: String, systemImage: String, changes: [PlanChange], text: String, mine: Bool) -> some View {
        let selected = state.conflictChoices[conflict.file] == mine
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: systemImage).font(.subheadline.bold())
                Spacer()
                if selected {
                    Button("Keeping this") { state.conflictChoices[conflict.file] = mine }.buttonStyle(.glassProminent)
                } else {
                    Button("Keep this") { state.conflictChoices[conflict.file] = mine }.buttonStyle(.glass)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                if conflict.profile != nil {
                    if changes.isEmpty { Text("No changes of its own").font(.caption).foregroundStyle(.secondary) }
                    ForEach(changes.prefix(12)) { change in
                        HStack(spacing: 6) {
                            Image(systemName: change.kind.symbol).foregroundStyle(change.kind.color)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(change.title).font(.caption)
                                if let detail = change.detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
                            }
                        }
                    }
                    if changes.count > 12 { Text("and \(changes.count - 12) more…").font(.caption).foregroundStyle(.secondary) }
                } else {
                    Text(text).font(.caption.monospaced()).lineLimit(8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
        }
        .frame(maxWidth: .infinity)
    }
}
