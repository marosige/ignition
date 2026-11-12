import SwiftUI
import AppKit
import IgnitionCore

/// Ignition's own settings: opens from the app menu (Ignition > Settings…, Cmd+,) or from the Overview.
struct IgnitionSettingsView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Settings").font(.largeTitle.bold())
                UpdateRow()
                AdminPasswordRow()
                PermissionsCard()
                ResetCard()
            }
            .padding(28)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 560, idealHeight: 760)
    }
}

/// Start over on this Mac: clear Ignition's local data, or remove Ignition completely.
struct ResetCard: View {
    @EnvironmentObject var state: AppState
    @State private var confirmClear = false
    @State private var confirmUninstall = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.counterclockwise").font(.title3).foregroundStyle(.secondary).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Start over").font(.headline)
                    Text("Your profiles on GitHub and the files Apply put on this Mac are not touched.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                Button("Clear Local Data…") { confirmClear = true }.buttonStyle(.glass)
                Button("Uninstall Ignition…", role: .destructive) { confirmUninstall = true }.buttonStyle(.glass)
            }
            Text("Local data: the GitHub connection and token, this Mac's device settings, the local copy of the repo, caches and Ignition's preferences. Ignition restarts like on the first launch.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .confirmationDialog("Clear all local Ignition data?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear and Restart", role: .destructive) { AppReset.perform(uninstall: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(unsavedWarning + "The next launch starts with the GitHub connection step.")
        }
        .confirmationDialog("Uninstall Ignition?", isPresented: $confirmUninstall, titleVisibility: .visible) {
            Button("Clear Data and Move Ignition to the Trash", role: .destructive) { AppReset.perform(uninstall: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(unsavedWarning + "It also removes the login script Ignition installed. Dotfiles, settings and apps that Apply set up stay as they are.")
        }
    }

    private var unsavedWarning: String {
        let n = state.changedFiles.count
        return n > 0 ? "\\(n) change\\(n == 1 ? "" : "s") that you have not saved to GitHub will be lost. " : ""
    }
}

enum AppReset {
    /// Removes Ignition's local data, then quits (and starts again, or moves the app to the Trash).
    /// The files are deleted by a small script after the app has quit, so nothing is written back on exit.
    @MainActor
    static func perform(uninstall: Bool) {
        let startup = expandTilde("~/Library/LaunchAgents/me.marosi.ignition.startup.plist")
        if FileManager.default.fileExists(atPath: startup) {
            Shell.run("launchctl", ["bootout", "gui/\\(getuid())", startup])
        }
        Keychain.save("", account: "github-token")
        Privileged.forget()

        let bundleID = Bundle.main.bundleIdentifier ?? "me.marosi.ignition"
        let appPath = Bundle.main.bundlePath
        let pid = ProcessInfo.processInfo.processIdentifier
        var script = "while kill -0 \\(pid) 2>/dev/null; do sleep 0.3; done\\n"
        script += "rm -rf \\(Shell.quote(AppPaths.support.path))\\n"
        script += "rm -rf \\(Shell.quote(expandTilde("~/.ignition"))) \\(Shell.quote(startup))\\n"
        script += "/usr/bin/defaults delete \\(bundleID) 2>/dev/null\\n"
        script += "rm -f \\(Shell.quote(expandTilde("~/Library/Preferences/\\(bundleID).plist")))\\n"
        if uninstall {
            let trash = expandTilde("~/.Trash")
            script += "dest=\\(Shell.quote(trash))/Ignition.app\\n[ -e \\"$dest\\" ] && dest=\\(Shell.quote(trash))/Ignition-$(date +%s).app\\n"
            script += "mv \\(Shell.quote(appPath)) \\"$dest\\"\\n"
        } else {
            script += "open \\(Shell.quote(appPath))\\n"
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
