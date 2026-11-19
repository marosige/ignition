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

    /// Asks where to save the backup, then writes it.
    func saveBackupToZip() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = BackupService.suggestedName()
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        panel.message = "Choose where to keep your Ignition backup. A cloud folder such as iCloud Drive works well."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try BackupService.export(to: url)
            let now = Date()
            UserDefaults.standard.set(now, forKey: "lastBackupDate")
            lastBackup = now
            backupMessage = "Saved \(count) profile\(count == 1 ? "" : "s") to “\(url.lastPathComponent)”."
            NSWorkspace.shared.activateFileViewerSelecting([url])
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

/// Save everything Ignition keeps to one ZIP file and load it back: for people who do not want a Git repository.
struct BackupView: View {
    @EnvironmentObject var state: AppState
    @State private var pendingRestore: (url: URL, profiles: Int)?
    @State private var confirmStopGitHub = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(state.usesGitHub
                     ? "Your setup is saved to GitHub. A ZIP backup is an extra copy you can keep anywhere."
                     : "Your setup stays on this Mac. Save it to a ZIP file to keep a copy, move it to another Mac or restore it later.")
                    .foregroundStyle(.secondary)

                card("Save a backup", symbol: "square.and.arrow.up", color: .accentColor) {
                    Text("Everything Ignition keeps, all your profiles with their settings, software lists, Dock layout, folders and dotfiles, goes into one ZIP file.")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button { state.saveBackupToZip() } label: { Label("Save to ZIP…", systemImage: "archivebox") }
                            .buttonStyle(.glassProminent).controlSize(.large)
                            .disabled(!state.hasConfig)
                        if let last = state.lastBackup {
                            Text("Last backup \(ago(last))").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("No backup yet").font(.caption).foregroundStyle(.orange)
                        }
                    }
                    if let message = state.backupMessage {
                        Label(message, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                    }
                }

                card("Load a backup", symbol: "square.and.arrow.down", color: .orange) {
                    Text("Pick a ZIP file you saved before. It replaces the profiles on this Mac with the ones in the file. Apply then sets this Mac up from them.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button { pendingRestore = state.chooseBackupFile() } label: { Label("Load from ZIP…", systemImage: "tray.and.arrow.down") }
                        .buttonStyle(.glass).controlSize(.large)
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

                card(state.usesGitHub ? "GitHub sync" : "Sync with GitHub instead", symbol: "icloud", color: .green) {
                    if state.usesGitHub {
                        Text("Ignition saves your setup to a private GitHub repository and loads it on your other Macs. You can stop using it and keep working locally with ZIP backups; the data on this Mac stays.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Stop Syncing with GitHub…") { confirmStopGitHub = true }.buttonStyle(.glass)
                    } else {
                        Text("Prefer automatic syncing between your Macs? Connect a private GitHub repository: Ignition saves there and loads from there, with a clear list of every change.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Use GitHub…") {
                            state.setSyncMode("github")
                            state.navigate(to: .sync)
                            state.showConnection = true
                        }
                        .buttonStyle(.glass)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Backup")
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
        .confirmationDialog("Stop syncing with GitHub?", isPresented: $confirmStopGitHub, titleVisibility: .visible) {
            Button("Stop Syncing") { state.setSyncMode("local") }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The GitHub Sync page and its button go away. Your data stays on this Mac, and nothing on GitHub is deleted. You can switch it on again here.")
        }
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
