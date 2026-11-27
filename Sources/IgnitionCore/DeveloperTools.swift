import Foundation

/// Apple's Command Line Tools: a fresh Mac has none, and without them `git` (GitHub sync) and Homebrew do not work.
public enum DeveloperTools {
    /// The tools are there when `xcode-select` points at a folder that really holds `git`.
    public static var isInstalled: Bool {
        let r = Shell.run("xcode-select", ["-p"])
        guard r.ok, !r.out.isEmpty else { return false }
        return FileManager.default.isExecutableFile(atPath: r.out + "/usr/bin/git")
    }

    /// The message shown while the tools install, in plain words.
    public static let waitMessage = "Setting up Apple's developer tools, which GitHub needs. One moment, this takes a few minutes. If macOS asks, click Install."

    /// Asks macOS to install the tools (it shows its own Install window, no password needed), then waits until they
    /// are there. Returns false when they are still missing after `timeout` seconds, or when the user cancelled.
    public static func install(timeout: TimeInterval = 60 * 60, log: ((String) -> Void)? = nil) -> Bool {
        if isInstalled { return true }
        log?("Installing the Command Line Tools…")
        // Exits with an error when an install is already requested or running: that is fine, we just wait for it.
        Shell.run("xcode-select", ["--install"])
        let start = Date()
        while Date().timeIntervalSince(start) < timeout {
            if isInstalled { return true }
            Thread.sleep(forTimeInterval: 3)
        }
        return isInstalled
    }
}
