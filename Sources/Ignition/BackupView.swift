import SwiftUI
import AppKit
import UniformTypeIdentifiers
import IgnitionCore

// MARK: - State

extension AppState {
    /// Sync through a GitHub repository (the default), or work locally and keep ZIP backups.
    var usesGitHub: Bool { device.syncMode != "local" }

    func setSyncMode(_ mode: String) {
        device.syncMode = mode
        saveDevice()
    }

    /// The folder the last backup went to (nil: none yet).
    var lastBackupFolder: URL? {
        UserDefaults.standard.string(forKey: "lastBackupFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }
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
            UserDefaults.standard.set(now, forKey: "lastBackupDate")
            UserDefaults.standard.set(url.deletingLastPathComponent().path, forKey: "lastBackupFolder")
            lastBackup = now
            backupMessage = "Saved \(count) profile\(count == 1 ? "" : "s") to “\(url.lastPathComponent)”."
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
        panel.message = "Choose an Ignition backup (ZIP file)."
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
        if hasConfig {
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
            refreshChanges()
            refreshLive()
            backupMessage = "Loaded \(count) profile\(count == 1 ? "" : "s") from “\(url.lastPathComponent)”."
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Page

/// The "ZIP file" side of Save & Sync: save everything Ignition keeps to one file and load it back.
struct BackupView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Your setup stays on this Mac. Save it to a ZIP file to keep a copy, move it to another Mac or restore it later.")
                    .foregroundStyle(.secondary)

                card("Backup file", symbol: "archivebox", color: .accentColor) {
                    Text("Everything Ignition keeps, all your profiles with their settings, software lists, Dock layout, folders and dotfiles, goes into one ZIP file. Loading a file replaces the profiles on this Mac, and Apply then sets the Mac up from them.")
                        .font(.callout).foregroundStyle(.secondary)
                    ZipButtons()
                }

                card("Where your data is", symbol: "folder", color: .secondary) {
                    Text(BackupService.dataFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.callout.monospaced()).textSelection(.enabled)
                    Button { NSWorkspace.shared.activateFileViewerSelecting([BackupService.dataFolder]) } label: {
                        Label("Show in Finder", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.glass)
                    .disabled(!FileManager.default.fileExists(atPath: BackupService.dataFolder.path))
                    Text("Tip: keep the ZIP in iCloud Drive, Dropbox or on a USB stick. Load it on another Mac to get the same setup there.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Save & Sync")
    }

    private func card<Content: View>(_ title: String, symbol: String, color: Color,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.title3).foregroundStyle(color).frame(width: 26)
                Text(title).font(.headline)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

/// Save to ZIP and Load from ZIP, with the last backup time and the confirmation before loading.
struct ZipButtons: View {
    @EnvironmentObject var state: AppState
    @State private var pendingRestore: (url: URL, profiles: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button { state.saveBackupToZip() } label: { Label("Save to ZIP…", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.glassProminent).controlSize(.large)
                    .disabled(!state.hasConfig)
                Button { pendingRestore = state.chooseBackupFile() } label: { Label("Load from ZIP…", systemImage: "tray.and.arrow.down") }
                    .buttonStyle(.glass).controlSize(.large)
            }
            if let last = state.lastBackup {
                Text("Last backup \(ago(last))").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("No backup yet").font(.caption).foregroundStyle(.orange)
            }
            if let message = state.backupMessage {
                Label(message, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
            }
        }
        .confirmationDialog(
            "Replace your profiles with this backup?",
            isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
            titleVisibility: .visible
        ) {
            Button("Replace with the Backup", role: .destructive) {
                if let file = pendingRestore { state.restoreBackup(from: file.url) }
                pendingRestore = nil
            }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: {
            if let file = pendingRestore {
                Text("“\(file.url.lastPathComponent)” has \(file.profiles) profile\(file.profiles == 1 ? "" : "s"). The profiles now on this Mac are replaced. Save a backup first if you are not sure.")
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
            if state.usesGitHub { SyncView() } else { BackupView().toolbar { BarePageToolbar() } }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            modeBar
        }
    }

    private var modeBar: some View {
        HStack(spacing: 10) {
            Text("Keep my setup in").font(.callout).foregroundStyle(.secondary)
            Picker("", selection: Binding(
                get: { state.usesGitHub },
                set: { github in
                    state.setSyncMode(github ? "github" : "local")
                    if github, state.device.repository.isEmpty { state.showConnection = true }
                })) {
                Label("GitHub", systemImage: "icloud").tag(true)
                Label("A ZIP file", systemImage: "archivebox").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
            Text(state.usesGitHub
                 ? "Syncs through a private repository of yours."
                 : "No account needed: save and load a file.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 24).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }
}
