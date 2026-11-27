import Foundation

public struct ShellResult {
    public let status: Int32
    public let out: String
    public let err: String
    public init(status: Int32, out: String, err: String) {
        self.status = status
        self.out = out
        self.err = err
    }
    public var ok: Bool { status == 0 }
    public var combined: String { [out, err].filter { !$0.isEmpty }.joined(separator: "\n") }
}

public enum Shell {
    public static let brewPaths = ["/opt/homebrew/bin", "/usr/local/bin"]

    public static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = brewPaths.joined(separator: ":")
        env["PATH"] = extra + ":/usr/bin:/bin:/usr/sbin:/sbin:" + (env["PATH"] ?? "")
        // Screenshot mode: stand-in tools (brew, mas, code, ...) come first, see Demo.swift.
        if let tools = env["IGNITION_TOOLS"], !tools.isEmpty { env["PATH"] = tools + ":" + (env["PATH"] ?? "") }
        return env
    }

    /// Runs a command through `/usr/bin/env` so Homebrew binaries are found.
    @discardableResult
    public static func run(
        _ command: String,
        _ args: [String] = [],
        env: [String: String] = [:],
        cwd: URL? = nil,
        input: String? = nil,
        pty: Bool = false,
        onLine: ((String) -> Void)? = nil
    ) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command] + args
        if pty {
            // Through a pseudo-terminal, so the tool believes it talks to a person and prints each line as it happens
            // instead of keeping its output until it exits (Homebrew does the latter into a pipe).
            process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
            process.arguments = ["-q", "/dev/null", "/usr/bin/env", command] + args
        }
        var merged = environment
        for (k, v) in env { merged[k] = v }
        process.environment = merged
        if let cwd { process.currentDirectoryURL = cwd }

        let inPipe = Pipe()
        if input != nil { process.standardInput = inPipe }
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let lock = NSLock()
        var outData = Data()
        var errData = Data()
        var outBuffer = ""

        func flushLines(_ chunk: Data) {
            guard let onLine, var text = String(data: chunk, encoding: .utf8) else { return }
            if pty { text = Shell.cleanTerminalText(text) }
            lock.lock()
            outBuffer += text
            var lines = outBuffer.components(separatedBy: "\n")
            outBuffer = lines.removeLast()
            lock.unlock()
            for line in lines where !line.isEmpty { onLine(line) }
        }

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { return }
            lock.lock(); outData.append(data); lock.unlock()
            flushLines(data)
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { return }
            lock.lock(); errData.append(data); lock.unlock()
            flushLines(data)
        }

        // Block on a semaphore instead of waitUntilExit(), which spins the run loop and
        // can re-enter SwiftUI view updates when called on the main thread.
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return ShellResult(status: 127, out: "", err: "\(error.localizedDescription)")
        }
        if let input {
            inPipe.fileHandleForWriting.write(Data(input.utf8))
            try? inPipe.fileHandleForWriting.close()
        }
        finished.wait()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        outData.append(outPipe.fileHandleForReading.readDataToEndOfFile())
        errData.append(errPipe.fileHandleForReading.readDataToEndOfFile())
        if let onLine, !outBuffer.isEmpty { onLine(outBuffer) }

        return ShellResult(
            status: process.terminationStatus,
            out: (String(data: outData, encoding: .utf8).map { pty ? Shell.cleanTerminalText($0) : $0 } ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            err: String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        )
    }

    /// Terminal output as plain lines: colour codes removed, and a progress bar that redraws itself with "\r" no longer
    /// turns into one very long line (only its last state is kept).
    static func cleanTerminalText(_ text: String) -> String {
        var out = text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "\r\n", with: "\n")
        // "10%\r20%\r30%\n" shows as its last part.
        out = out.components(separatedBy: "\n").map { line in line.components(separatedBy: "\r").last(where: { !$0.isEmpty }) ?? "" }.joined(separator: "\n")
        return out
    }

    /// Runs a shell script as administrator. The password is asked once and kept in memory.
    @discardableResult
    public static func runPrivileged(_ script: String) -> ShellResult {
        Privileged.run(script)
    }

    /// Fallback: the system prompt, which asks again on every call.
    @discardableResult
    static func runPrivilegedViaOsascript(_ script: String) -> ShellResult {
        let escaped = script
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return run("osascript", ["-e", "do shell script \"\(escaped)\" with administrator privileges"])
    }

    /// Whether a command exists on the PATH Ignition uses. Looks at the folders directly: no process is started,
    /// so it is cheap enough to call from a view.
    public static func which(_ tool: String) -> Bool {
        path(of: tool) != nil
    }

    /// Full path of a command on the PATH Ignition uses (nil: not found).
    public static func path(of tool: String) -> String? {
        if tool.contains("/") { return FileManager.default.isExecutableFile(atPath: tool) ? tool : nil }
        let dirs = (environment["PATH"] ?? "/usr/bin:/bin").split(separator: ":").map(String.init)
        return dirs.lazy.map { $0 + "/" + tool }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public func expandTilde(_ path: String) -> String {
    if path == "~" { return AppPaths.home }
    if path.hasPrefix("~/") { return AppPaths.home + String(path.dropFirst(1)) }
    return (path as NSString).expandingTildeInPath
}

/// "/Users/me/Documents" becomes "~/Documents".
public func collapseTilde(_ path: String) -> String {
    let home = AppPaths.home
    if path == home { return "~" }
    return path.hasPrefix(home + "/") ? "~" + String(path.dropFirst(home.count)) : path
}
