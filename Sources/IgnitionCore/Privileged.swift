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

    private static var secretFile: URL { AppPaths.support.appendingPathComponent(".askpass-secret") }

    /// Environment for tools that call `sudo` themselves without a terminal (Homebrew removing or
    /// installing apps with system files): `SUDO_ASKPASS` points at a tiny script that hands over the
    /// password the app already asked for. Nil when no valid password could be obtained.
    ///
    /// Homebrew keeps only a short list of environment variables when it runs, so the password cannot
    /// travel in one of them: the script reads it from a private file (mode 0600) that `clearAskpass()` removes.
    public static func askpassEnvironment() -> [String: String]? {
        guard passwordProvider != nil, run("/usr/bin/true").ok else { return nil }
        lock.lock(); let current = password; lock.unlock()
        guard let current, !current.isEmpty else { return nil }
        let script = AppPaths.support.appendingPathComponent("askpass.sh")
        do {
            try FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: secretFile.path, contents: Data((current + "\n").utf8),
                                           attributes: [.posixPermissions: 0o600])
            try "#!/bin/sh\ncat '\(secretFile.path)'\n".write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch { return nil }
        return ["SUDO_ASKPASS": script.path]
    }

    public static func clearAskpass() {
        try? FileManager.default.removeItem(at: secretFile)
    }

    /// Runs `body` with the askpass environment (empty when not needed or no password), then removes the secret.
    public static func withAskpass<T>(_ needed: Bool = true, _ body: ([String: String]) -> T) -> T {
        let env = needed ? (askpassEnvironment() ?? [:]) : [:]
        defer { if !env.isEmpty { clearAskpass() } }
        return body(env)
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
