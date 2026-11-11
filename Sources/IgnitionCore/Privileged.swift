import Foundation

/// Runs commands as root through `sudo -S`. The password comes from `passwordProvider`
/// (a dialog in the app), is asked once and only lives in memory until the app quits.
public enum Privileged {
    /// Asks the user for their password. `retry` is true after a wrong one.
    public static var passwordProvider: ((_ retry: Bool) -> String?)?

    private static var password: String?
    private static let lock = NSLock()

    public static func forget() {
        lock.lock(); password = nil; lock.unlock()
    }

    /// Environment for tools that call `sudo` themselves without a terminal (Homebrew removing or
    /// installing apps with system files): `SUDO_ASKPASS` points at a tiny script that hands over the
    /// password the app already asked for. Nil when no valid password could be obtained.
    public static func askpassEnvironment() -> [String: String]? {
        guard passwordProvider != nil, run("/usr/bin/true").ok else { return nil }
        lock.lock(); let current = password; lock.unlock()
        guard let current, !current.isEmpty else { return nil }
        let script = AppPaths.support.appendingPathComponent("askpass.sh")
        do {
            try FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
            // The script holds no secret: the password travels in the environment of the tool.
            try "#!/bin/sh\nprintf '%s\\n' \"$IGNITION_SUDO_PW\"\n".write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch { return nil }
        return ["SUDO_ASKPASS": script.path, "IGNITION_SUDO_PW": current]
    }

    public static func run(_ script: String) -> ShellResult {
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
