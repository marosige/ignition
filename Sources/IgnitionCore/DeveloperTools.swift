import Foundation

/// What Ignition itself needs on a Mac before it can sync with GitHub or install apps.
public enum Dependency: Equatable, Sendable {
    /// Apple's Command Line Tools (they bring `git`).
    case developerTools
    case homebrew

    public var title: String {
        switch self {
        case .developerTools: return "Apple's developer tools"
        case .homebrew: return "Homebrew"
        }
    }

    /// Which dependency a raw error message says is missing, if any: "env: brew: No such file or directory",
    /// "xcode-select: note: No developer tools were found…", "xcrun: error: invalid active developer path…".
    public static func missing(in message: String) -> Dependency? {
        let text = message.lowercased()
        let tools = ["no developer tools were found", "xcode-select: note", "invalid active developer path",
                     "git: no such file or directory", "git: command not found", "command not found: git"]
        if tools.contains(where: text.contains) { return .developerTools }
        let brew = ["brew: no such file or directory", "brew: command not found", "command not found: brew"]
        if brew.contains(where: text.contains) { return .homebrew }
        return nil
    }
}

/// Apple's Command Line Tools: a fresh Mac has none, and without them `git` (GitHub sync) and Homebrew do not work.
public enum DeveloperTools {
    /// The tools are there when `xcode-select` points at a folder that really holds `git`.
    public static var isInstalled: Bool {
        let r = Shell.run("/usr/bin/xcode-select", ["-p"])
        guard r.ok, !r.out.isEmpty else { return false }
        return FileManager.default.isExecutableFile(atPath: r.out + "/usr/bin/git")
    }

    /// The message shown while the tools install, in plain words.
    public static let waitMessage = "Setting up Apple's developer tools. One moment, this takes a few minutes. If macOS asks, click Install."

    /// Xcode (when it is installed) refuses to work until its license is accepted, and Homebrew stops with
    /// "You have not agreed to the Xcode license". Accepts it for the user (asks for the Mac password once).
    /// Nothing to do, and true, without full Xcode or when it is accepted already.
    public static func acceptXcodeLicense(log: ((String) -> Void)? = nil) -> Bool {
        let check = Shell.run("/usr/bin/xcodebuild", ["-license", "check"])
        guard !check.ok, check.combined.lowercased().contains("license") else { return true }
        log?("Accepting the Xcode license…")
        let result = Shell.runPrivileged("/usr/bin/xcodebuild -license accept")
        if !result.ok { log?("✗ The Xcode license was not accepted: \(result.combined)") }
        return result.ok
    }

    /// macOS's own installer window, started by `xcode-select --install`.
    private static var installerIsRunning: Bool {
        Shell.run("/usr/bin/pgrep", ["-f", "Install Command Line Developer Tools"]).ok
    }

    private static let lock = NSLock()

    /// Asks macOS to install the tools (it shows its own Install window, no password needed), then waits until they
    /// are there. Returns false when the window was closed without installing, or after `timeout` seconds.
    /// Callers that arrive while an install runs wait for that one.
    public static func install(timeout: TimeInterval = 60 * 60, log: ((String) -> Void)? = nil) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isInstalled { return true }
        log?("Installing Apple's developer tools (click Install if macOS asks)…")
        // Exits with an error when an install was already requested: that is fine, we wait for that one.
        Shell.run("/usr/bin/xcode-select", ["--install"])
        let start = Date()
        var seenInstaller = false
        while Date().timeIntervalSince(start) < timeout {
            if isInstalled { return true }
            if installerIsRunning {
                seenInstaller = true
            } else if seenInstaller || Date().timeIntervalSince(start) > 30 {
                // The window is gone (Cancel, or done a moment ago), or it never came up: one last look.
                Thread.sleep(forTimeInterval: 3)
                return isInstalled
            }
            Thread.sleep(forTimeInterval: 3)
        }
        return isInstalled
    }
}
