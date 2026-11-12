import Foundation

/// How Ignition gets administrator rights.
public enum PrivilegedMode: String {
    /// The user types the Mac password into Ignition once; it is kept in memory until the app quits.
    case remember
    /// macOS asks every time, in its own dialog; Ignition never sees the password.
    case system
}

/// Runs commands as root through `sudo -S`. The password comes from `passwordProvider`
/// (a dialog in the app), is asked once and only lives in memory until the app quits.
public enum Privileged {
    /// The user's choice (nil until they have picked one). Stored in the app's preferences.
    public static var mode: PrivilegedMode? {
        get { UserDefaults.standard.string(forKey: "privilegedMode").flatMap(PrivilegedMode.init(rawValue:)) }
        set {
            UserDefaults.standard.set(newValue?.rawValue, forKey: "privilegedMode")
            if newValue != .remember { forget() }
        }
    }

    /// Asks the user which of the two they want (shown the first time administrator rights are needed).
    public static var modeProvider: (() -> PrivilegedMode?)?

    /// The mode to use now, asking once if there is no choice yet. Nil when the user cancels.
    private static func resolvedMode() -> PrivilegedMode? {
        if let mode { return mode }
        guard let modeProvider else { return .remember }
        guard let chosen = modeProvider() else { return nil }
        mode = chosen
        return chosen
    }

    /// Asks the user for their password. `retry` is true after a wrong one.
    public static var passwordProvider: ((_ retry: Bool) -> String?)?

    private static var password: String?
    private static let lock = NSLock()

    public static func forget() {
        lock.lock(); password = nil; lock.unlock()
    }

    private static var secretFile: URL { AppPaths.support.appendingPathComponent(".askpass-secret") }

    /// Environment for tools that call `sudo` themselves without a terminal (Homebrew removing or
    /// installing apps with system files): `SUDO_ASKPASS` points at a tiny script that hands over the
    /// password the app already asked for. Nil when no valid password could be obtained.
    ///
    /// Homebrew keeps only a short list of environment variables when it runs, so the password cannot
    /// travel in one of them: the script reads it from a private file (mode 0600) that `clearAskpass()` removes.
    public static func askpassEnvironment() -> [String: String]? {
        guard let chosen = resolvedMode() else { return nil }
        let script = AppPaths.support.appendingPathComponent("askpass.sh")
        if chosen == .system {
            // macOS' own dialog, every time: osascript asks and sudo gets the answer; Ignition never holds it.
            let text = "#!/bin/sh\n/usr/bin/osascript -e 'text returned of (display dialog \"Homebrew needs your Mac password to continue.\" default answer \"\" with hidden answer with title \"Ignition\" with icon caution)' 2>/dev/null\n"
            do {
                try FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
                try text.write(to: script, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            } catch { return nil }
            return ["SUDO_ASKPASS": script.path]
        }
        guard passwordProvider != nil, run("/usr/bin/true").ok else { return nil }
        lock.lock(); let current = password; lock.unlock()
        guard let current, !current.isEmpty else { return nil }
        do {
            try FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: secretFile.path, contents: Data((current + "\n").utf8),
                                           attributes: [.posixPermissions: 0o600])
            try "#!/bin/sh\ncat '\(secretFile.path)'\n".write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch { return nil }
        return ["SUDO_ASKPASS": script.path]
    }

    /// Like `askpassEnvironment()`, for tools that call a plain `sudo` themselves (mas does). `sudo` only reads a
    /// password through the askpass helper when it is started with `-A`, so a tiny `sudo` that adds `-A` is put
    /// first on the PATH for that tool.
    public static func askpassEnvironmentWithSudoShim() -> [String: String]? {
        guard var env = askpassEnvironment() else { return nil }
        let dir = AppPaths.support.appendingPathComponent("bin", isDirectory: true)
        let shim = dir.appendingPathComponent("sudo")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try "#!/bin/sh\nexec /usr/bin/sudo -A \"$@\"\n".write(to: shim, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shim.path)
        } catch { return nil }
        env["PATH"] = dir.path + ":" + (Shell.environment["PATH"] ?? "/usr/bin:/bin")
        return env
    }

    /// Runs `body` with the askpass environment plus the `sudo` shim; does not run it when no password is available.
    public static func withRequiredSudoShim<T>(cancelled: @autoclosure () -> T, _ body: ([String: String]) -> T) -> T {
        cancelledByUser = false
        guard let env = askpassEnvironmentWithSudoShim() else {
            cancelledByUser = true
            return cancelled()
        }
        defer { clearAskpass() }
        return body(env)
    }

    public static func clearAskpass() {
        try? FileManager.default.removeItem(at: secretFile)
    }

    /// Set when the user turned the password prompt down (or no password could be obtained).
    public static var cancelledByUser = false

    /// Like `withAskpass`, but does not run `body` at all when no password is available: a change that
    /// needs administrator rights is not started half way. Returns `cancelled` instead.
    public static func withRequiredAskpass<T>(_ needed: Bool, cancelled: @autoclosure () -> T,
                                               _ body: ([String: String]) -> T) -> T {
        guard needed else { return body([:]) }
        cancelledByUser = false
        guard let env = askpassEnvironment() else {
            cancelledByUser = true
            return cancelled()
        }
        defer { clearAskpass() }
        return body(env)
    }

    /// Runs `body` with the askpass environment (empty when not needed or no password), then removes the secret.
    public static func withAskpass<T>(_ needed: Bool = true, _ body: ([String: String]) -> T) -> T {
        let env = needed ? (askpassEnvironment() ?? [:]) : [:]
        defer { if !env.isEmpty { clearAskpass() } }
        return body(env)
    }

    public static func run(_ script: String) -> ShellResult {
        guard let chosen = resolvedMode() else { return ShellResult(status: 1, out: "", err: "Cancelled") }
        // "Ask macOS every time": the system dialog, nothing is kept.
        if chosen == .system { return Shell.runPrivilegedViaOsascript(script) }
        guard let provider = passwordProvider else { return Shell.runPrivilegedViaOsascript(script) }
        var retry = false
        for _ in 0..<3 {
            lock.lock(); var current = password; lock.unlock()
            if current == nil {
                guard let entered = provider(retry), !entered.isEmpty else {
                    return ShellResult(status: 1, out: "", err: "Cancelled")
                }
                lock.lock(); password = entered; lock.unlock()
                current = entered
            }
            let result = Shell.run("sudo", ["-S", "-p", "", "/bin/sh", "-c", script], input: (current ?? "") + "\n")
            if result.ok { return result }
            let text = result.err.lowercased()
            if text.contains("incorrect password") || text.contains("try again") || text.contains("sorry") {
                forget()
                retry = true
                continue
            }
            return result
        }
        return ShellResult(status: 1, out: "", err: "Wrong password")
    }
}
