import SwiftUI
import AppKit
import UniformTypeIdentifiers
import IgnitionCore

// MARK: - State

extension AppState {
    /// Signed in to GitHub (the repository is connected): then the app talks about Save & Sync everywhere, and the
    /// backup file is one more thing inside it. Without it, it is always Backup.
    var usesGitHub: Bool { connected }

    /// What the Save & Sync page shows: the GitHub side (sync, or the sign-in while it is chosen) or the backup file.
    var showsGitHubPage: Bool {
        connected ? device.syncMode != "local" : device.syncMode == "github"
    }

    func setSyncMode(_ mode: String) {
        device.syncMode = mode
        saveDevice()
    }

    /// The folder the last backup went to (nil: none yet).
    var lastBackupFolder: URL? {
        AppPaths.defaults.string(forKey: "lastBackupFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// Saves the backup: asks where when `ask` is true or there is no known folder yet, else straight into the
    /// folder of the last backup (the toolbar's one-click "Back up").
    func saveBackupToZip(ask: Bool = true) {
        var target: URL?
        if !ask, let folder = lastBackupFolder {
            target = folder.appendingPathComponent(BackupService.suggestedName())
        } else {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = BackupService.suggestedName()
            panel.allowedContentTypes = [.zip]
            panel.canCreateDirectories = true
            panel.message = "Choose where to keep your Ignition backup. A cloud folder such as iCloud Drive works well."
            if let folder = lastBackupFolder { panel.directoryURL = folder }
            guard panel.runModal() == .OK, let url = panel.url else { return }
            target = url
        }
        guard let url = target else { return }
        do {
            let pending = changesSinceBackup()
            let count = try BackupService.export(to: url)
            recordBackup(file: url.lastPathComponent, changes: pending)
            let now = Date()
            AppPaths.defaults.set(now, forKey: "lastBackupDate")
            AppPaths.defaults.set(profilesFingerprint, forKey: "lastBackupFingerprint")
            AppPaths.defaults.set(url.deletingLastPathComponent().path, forKey: "lastBackupFolder")
            lastBackup = now
            backupMessage = "Saved to “\(url.lastPathComponent)”" + (simpleMode ? "." : " (\(count) profile\(count == 1 ? "" : "s")).")
            if ask { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Asks for a backup file and checks that it is one. Nil when cancelled or not an Ignition backup.
    func chooseBackupFile() -> (url: URL, profiles: Int)? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose an Ignition backup file (.zip)."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let count = BackupService.inspect(url), count > 0 else {
            errorMessage = "“\(url.lastPathComponent)” does not look like an Ignition backup: it has no profiles inside."
            return nil
        }
        return (url, count)
    }

    /// Asks for a backup file and, when this Mac already has a setup, confirms before replacing it.
    func restoreBackupInteractively() {
        guard let file = chooseBackupFile() else { return }
        if profiles.values.contains(where: { $0 != Profile() }) {
            let alert = NSAlert()
            alert.messageText = "Replace your setup with this backup?"
            alert.informativeText = "The setup on this Mac is replaced with the one in “\(file.url.lastPathComponent)”. Nothing on the Mac changes until you apply it."
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        restoreBackup(from: file.url)
        // Several profiles and this Mac never chose which ones it follows: ask right here, then apply.
        if needsProfileChoice { askProfiles = true } else { navigate(to: profileNames.count > 1 ? .profiles : .apply) }
    }

    /// Replaces this Mac's profiles with the ones in the backup.
    func restoreBackup(from url: URL) {
        do {
            let count = try BackupService.restore(from: url)
            reloadProfiles()
            // The setup now is exactly that backup: it counts as backed up, as of the file's date.
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            AppPaths.defaults.set(date, forKey: "lastBackupDate")
            AppPaths.defaults.set(url.deletingLastPathComponent().path, forKey: "lastBackupFolder")
            AppPaths.defaults.set(profilesFingerprint, forKey: "lastBackupFingerprint")
            lastBackup = date
            refreshChanges()
            refreshLive()
            backupMessage = "Restored from “\(url.lastPathComponent)”" + (simpleMode ? "." : " (\(count) profile\(count == 1 ? "" : "s")).")
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Page

/// One saved backup, with what changed in it compared with the one before.
struct BackupHistoryEntry: Codable, Identifiable {
    var date: Date
    var file: String
    var changes: [String]
    var id: Date { date }
}

extension AppState {
    var backupHistory: [BackupHistoryEntry] {
        get {
            guard let data = AppPaths.defaults.data(forKey: "backupHistory") else { return [] }
            return (try? JSONDecoder().decode([BackupHistoryEntry].self, from: data)) ?? []
        }
        set { AppPaths.defaults.set(try? JSONEncoder().encode(Array(newValue.prefix(30))), forKey: "backupHistory") }
    }

    /// What differs from the last backup, in the same plain terms as the GitHub change list.
    func changesSinceBackup() -> [PlanChange] {
        var names = Set(profileNames)
        if BackupService.hasSnapshot { names.formUnion(BackupService.snapshotProfileNames()) }
        return ProfileDelta.joiningRenames(names.sorted().map { name in
            let old = BackupService.hasSnapshot ? BackupService.snapshotProfile(name) : nil
            let new = profiles[name]
            let dot = BackupService.hasSnapshot ? BackupService.dotfileChanges(profile: name) : []
            return ProfileDelta(name: name, old: old, new: new, dotfiles: dot)
        }).flatMap { planChanges($0) }
    }

    /// Writes the change log entry for a backup that was just saved (call before the snapshot is replaced).
    func recordBackup(file: String, changes: [PlanChange]) {
        var history = backupHistory
        history.insert(BackupHistoryEntry(date: Date(), file: file, changes: changes.map(\.title)), at: 0)
        backupHistory = history
    }
}

/// The "backup file" side of Save & Sync: save and restore, what changed since the last backup, and the history.
struct BackupView: View {
    @EnvironmentObject var state: AppState
    @State private var changes: [PlanChange] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                BackupHeader()
                VStack(alignment: .leading, spacing: 8) {
                    Text(state.lastBackup == nil ? "To Back Up" : "Changes Since the Last Backup")
                        .font(.headline).foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        if changes.isEmpty {
                            Label(state.lastBackup == nil ? "Nothing saved yet" : "Nothing changed since the last backup",
                                  systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.secondary).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            ForEach(Array(changes.enumerated()), id: \.element.id) { index, change in
                                if index > 0 { Divider() }
                                HStack(spacing: 10) {
                                    Image(systemName: change.kind.symbol).foregroundStyle(change.kind.color)
                                    Image(systemName: change.symbol).foregroundStyle(.secondary).frame(width: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(change.title)
                                        if let detail = change.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                    if !state.simpleMode { ProfileChip(name: change.profile, showName: true) }
                                }
                                .padding(.horizontal, 14).padding(.vertical, 8)
                            }
                        }
                    }
                    .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12))
                }
                if !state.backupHistory.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("History").font(.headline).foregroundStyle(.secondary)
                        VStack(spacing: 0) {
                            ForEach(Array(state.backupHistory.enumerated()), id: \.element.id) { index, entry in
                                if index > 0 { Divider() }
                                DisclosureGroup {
                                    ForEach(Array(entry.changes.prefix(40).enumerated()), id: \.offset) { _, title in
                                        Text(title).font(.callout).foregroundStyle(.secondary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    if entry.changes.count > 40 { Text("and \(entry.changes.count - 40) more").font(.caption).foregroundStyle(.tertiary) }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                            Text(entry.file).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text("\(entry.changes.count) change\(entry.changes.count == 1 ? "" : "s")")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .disabled(entry.changes.isEmpty)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                            }
                        }
                        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12))
                    }
                }
            }
            .padding(.horizontal, 28).padding(.bottom, 40)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Backup")
        .task(id: "\(state.profilesFingerprint)|\(state.lastBackup?.timeIntervalSince1970 ?? 0)") {
            changes = await Task.detached { await MainActor.run { state.changesSinceBackup() } }.value
        }
    }
}

/// The top of both sides of Save & Sync (backup file, GitHub sign-in): the same icon, title and subtitle in the
/// same place, so switching the segment changes the content and nothing else.
struct SyncHeader: View {
    let symbol: String
    let color: Color
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: symbol)
                .font(.system(size: 40)).foregroundStyle(.white)
                .frame(width: 84, height: 84)
                .background(color.opacity(0.85), in: .rect(cornerRadius: 24))
            VStack(spacing: 6) {
                Text(title).font(.largeTitle.bold())
                Text(subtitle).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }
}

/// The backup side's header with its two actions.
struct BackupHeader: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 22) {
            SyncHeader(symbol: "externaldrive.fill", color: .accentColor,
                       title: state.lastBackup.map { "Last backup \(ago($0))" } ?? "No backup yet",
                       subtitle: state.backupMessage ?? "Save your setup to a file, and restore it on this or another Mac.")
            HStack(spacing: 12) {
                Button { state.restoreBackupInteractively() } label: {
                    Label("Restore…", systemImage: "arrow.down.doc").frame(minWidth: 110)
                }
                .buttonStyle(.glass)
                Button { state.saveBackupToZip() } label: {
                    Label("Back Up…", systemImage: "externaldrive.badge.plus").frame(minWidth: 110)
                }
                .buttonStyle(.glassProminent)
                .disabled(!state.hasConfig)
            }
            .controlSize(.large)
            InfoBox("Keep the file off this Mac, for example in iCloud Drive or on a USB drive.")
                .frame(maxWidth: 520)
        }
    }
}

// MARK: - The combined page

/// One place to keep your setup safe. The segment in the toolbar picks where: a backup file (the default) or
/// a private GitHub repository. Without a connection the GitHub side is a full page to set it up.
struct SaveSyncView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Group {
            if !state.showsGitHubPage { BackupView() }
            else if state.sync == nil || !state.connected { ConnectionSheet(inline: true) }
            else { SyncView() }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Keep the setup in", selection: Binding(
                    get: { state.showsGitHubPage },
                    set: { state.setSyncMode($0 ? "github" : "local") })) {
                    Text("Backup File").tag(false)
                    Text("GitHub").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Keep the setup in a backup file, or sync it through a private GitHub repository")
            }
        }
        .sheet(isPresented: $state.justConnected) { ConnectedSheet() }
    }
}
