import SwiftUI
import AppKit
import UniformTypeIdentifiers
import IgnitionCore

// MARK: - State

extension AppState {
    /// Sync through a GitHub repository (the default), or work locally and keep ZIP backups.
    /// Sync through GitHub when chosen, or when an older setup already has a repository; else backup files.
    var usesGitHub: Bool { device.syncMode == "github" || (device.syncMode == nil && !device.repository.isEmpty) }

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
            let count = try BackupService.export(to: url)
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
        navigate(to: .apply)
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

/// The "backup file" side of Save & Sync: collect, save everything to one file, load it back.
struct BackupView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Form {
            Section {
                ZipButtons()
            } header: {
                Text("Backup File")
            } footer: {
                Text("Keep the file somewhere safe, such as iCloud Drive, a USB drive or a network share. Restoring replaces the setup on this Mac; nothing changes on the Mac itself until you apply it.")
            }
            Section {
                Label("Apps and tools, settings, Dock layout, Finder favorites, login items, folders and the configuration files you saved.",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.primary)
                Label("Not included: documents, photos, projects and other personal files. Copy them separately, for example with Time Machine.",
                      systemImage: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            } header: {
                Text("What a Backup Contains")
            }
            Section("Stored on This Mac") {
                LabeledContent {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([BackupService.dataFolder]) }
                        .disabled(!FileManager.default.fileExists(atPath: BackupService.dataFolder.path))
                } label: {
                    Text(BackupService.dataFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.callout.monospaced()).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Backup")
    }
}

/// Save to ZIP and Load from ZIP, with the last backup time and the confirmation before loading.
struct ZipButtons: View {
    @EnvironmentObject var state: AppState
    @State private var pendingRestore: (url: URL, profiles: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: state.lastBackup == nil ? "externaldrive.badge.exclamationmark" : "externaldrive.badge.checkmark")
                    .font(.title2).foregroundStyle(state.lastBackup == nil ? Color.orange : Color.green).frame(width: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.lastBackup.map { "Last backup \(ago($0))" } ?? "No backup yet").font(.headline)
                    if let message = state.backupMessage {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { pendingRestore = state.chooseBackupFile() } label: { Text("Restore…") }
                Button { state.saveBackupToZip() } label: { Text("Back Up…") }
                    .buttonStyle(.glassProminent)
                    .disabled(!state.hasConfig)
            }
        }
        .confirmationDialog(
            "Replace your setup with this backup?",
            isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
            titleVisibility: .visible
        ) {
            Button("Replace", role: .destructive) {
                if let file = pendingRestore { state.restoreBackup(from: file.url) }
                pendingRestore = nil
            }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: {
            if let file = pendingRestore {
                Text(state.simpleMode && file.profiles == 1
                     ? "The setup on this Mac is replaced with the one in “\(file.url.lastPathComponent)”. Back up first if you are not sure."
                     : "“\(file.url.lastPathComponent)” has \(file.profiles) profiles. They replace the profiles on this Mac. Back up first if you are not sure.")
            }
        }
    }
}

// MARK: - The combined page

/// One place to keep your setup safe: sync with a private GitHub repository, or save it to a ZIP file.
struct SaveSyncView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Group {
            if state.usesGitHub { SyncView() } else { BackupView() }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            modeBar
        }
    }

    private var modeBar: some View {
        HStack(spacing: 10) {
            Text("Keep the setup in").font(.callout).foregroundStyle(.secondary)
            Picker("", selection: Binding(
                get: { state.usesGitHub },
                set: { github in
                    state.setSyncMode(github ? "github" : "local")
                    if github, state.device.repository.isEmpty { state.showConnection = true }
                })) {
                Label("GitHub", systemImage: "icloud").tag(true)
                Label("A backup file", systemImage: "externaldrive").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
            Text(state.usesGitHub
                 ? "Syncs through a private repository of yours."
                 : "No account needed. Stays on this Mac until you back it up.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 24).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }
}
