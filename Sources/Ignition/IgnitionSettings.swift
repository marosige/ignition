import SwiftUI
import AppKit
import IgnitionCore

/// Ignition's own settings, laid out like System Settings: a page in the main window
/// (Ignition › Settings…, ⌘,). The toolbar's back button returns to where you came from.
struct IgnitionSettingsView: View {
    @EnvironmentObject var state: AppState
    @State private var confirmClear = false
    @State private var confirmUninstall = false

    var body: some View {
        Form {
            Section("Ignition") {
                UpdateRow()
                AdminPasswordRow()
            }
            Section {
                Toggle(isOn: Binding(get: { !state.simpleMode }, set: { state.multipleProfiles = $0 })) {
                    HStack(spacing: 12) {
                        Image(systemName: "square.stack.3d.up").font(.title3).foregroundStyle(.secondary).frame(width: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Use profiles").font(.headline)
                            Text(state.profileNames.count > 1
                                 ? "You have \(state.profileNames.count) profiles, so profiles stay on."
                                 : "Keep separate sets of apps and settings, for example a shared base plus extras for some Macs.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .toggleStyle(.switch)
                .disabled(state.profileNames.count > 1)
            } header: {
                Text("Profiles")
            }
            Section {
                PermissionsList()
            } header: {
                Text("Permissions")
            } footer: {
                Text("Granted in System Settings › Privacy & Security. Ignition works without the optional one.")
            }
            Section {
                LabeledContent {
                    Button("Clear…") { confirmClear = true }
                } label: {
                    Text("Clear local data")
                    Text("Removes everything Ignition keeps on this Mac and restarts it as on the first launch.")
                }
                LabeledContent {
                    Button("Uninstall…", role: .destructive) { confirmUninstall = true }
                } label: {
                    Text("Uninstall Ignition")
                    Text("Clears the local data and moves Ignition to the Trash.")
                }
            } header: {
                Text("Start Over")
            } footer: {
                Text("Apps, settings and files that Apply set up stay as they are. Linked dotfiles are turned into ordinary files first, so they keep working.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .confirmationDialog("Clear all local Ignition data?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear and Restart", role: .destructive) { AppReset.perform(uninstall: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(lossWarning)
        }
        .confirmationDialog("Uninstall Ignition?", isPresented: $confirmUninstall, titleVisibility: .visible) {
            Button("Clear Data and Move to Trash", role: .destructive) { AppReset.perform(uninstall: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(lossWarning + " The login script Ignition installed is removed too.")
        }
    }

    /// What is lost for good: unsaved GitHub changes, or (without GitHub) the setup itself unless it was backed up.
    private var lossWarning: String {
        if state.usesGitHub {
            let n = state.changedFiles.count
            return n > 0 ? "\(n) change\(n == 1 ? "" : "s") not yet saved to GitHub will be lost." : "Your setup stays on GitHub."
        }
        return state.lastBackup == nil
            ? "Your setup is only on this Mac and has never been backed up. Save a backup first, or it is lost."
            : "Your setup is deleted from this Mac. Your last backup (\(ago(state.lastBackup!))) is not touched."
    }
}

enum AppReset {
    /// Removes Ignition's local data, then quits (and starts again, or moves the app to the Trash).
    /// The files are deleted by a small script after the app has quit, so nothing is written back on exit.
    @MainActor
    static func perform(uninstall: Bool) {
        let startup = expandTilde("~/Library/LaunchAgents/me.marosi.ignition.startup.plist")
        // A test run never touches the real login script.
        if !AppPaths.isTestRun, FileManager.default.fileExists(atPath: startup) {
            Shell.run("launchctl", ["bootout", "gui/\(getuid())", startup])
        }
        Keychain.save("", account: "github-token")
        Privileged.forget()
        // Linked dotfiles point into the data that is about to be deleted: replace each link with a real copy.
        for entry in Dotfiles.scan(profiles: ConfigStore.profileNames(), copyFiles: []) where entry.state == .linked {
            try? FileManager.default.removeItem(at: entry.destination)
            try? FileManager.default.copyItem(at: entry.source, to: entry.destination)
        }

        let bundleID = Bundle.main.bundleIdentifier ?? "me.marosi.ignition"
        let appPath = Bundle.main.bundlePath
        let pid = ProcessInfo.processInfo.processIdentifier
        var script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.3; done\n"
        script += "rm -rf \(Shell.quote(AppPaths.support.path))\n"
        if !AppPaths.isTestRun { script += "rm -rf \(Shell.quote(expandTilde("~/.ignition"))) \(Shell.quote(startup))\n" }
        if AppPaths.isTestRun {
            AppPaths.defaults.removePersistentDomain(forName: "ignition.test-run")
        } else {
            script += "/usr/bin/defaults delete \(bundleID) 2>/dev/null\n"
            script += "rm -f \(Shell.quote(expandTilde("~/Library/Preferences/\(bundleID).plist")))\n"
        }
        if uninstall {
            let trash = expandTilde("~/.Trash")
            script += "dest=\(Shell.quote(trash))/Ignition.app\n[ -e \"$dest\" ] && dest=\(Shell.quote(trash))/Ignition-$(date +%s).app\n"
            script += "mv \(Shell.quote(appPath)) \"$dest\"\n"
        } else {
            script += "open \(Shell.quote(appPath))\n"
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", script]
        task.standardOutput = nil
        task.standardError = nil
        try? task.run()
        NSApp.terminate(nil)
    }
}
