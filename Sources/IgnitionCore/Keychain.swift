import Foundation
import Security

/// Stores secrets in the login keychain.
///
/// The app is ad-hoc signed, so every build looks like a different app to the keychain and
/// would ask for the login password again (twice: once for the item, once for its key). The
/// secret is therefore saved with an access list that trusts Apple's `/usr/bin/security` tool,
/// and read through that tool, whose identity never changes. Each secret is read at most once
/// per launch.
public enum Keychain {
    private static let service = "me.marosi.ignition"
    private static let securityTool = "/usr/bin/security"
    private static let lock = NSLock()
    private static var cache: [String: String?] = [:]

    /// The keychain item name for an account.
    private static func item(_ account: String) -> String { account + ".cli" }

    public static func save(_ value: String, account: String) {
        guard !AppPaths.isTestRun else { return }
        lock.lock(); defer { lock.unlock() }
        cache[account] = value
        _ = runTool(["delete-generic-password", "-s", service, "-a", item(account)])
        guard !value.isEmpty else { return }
        add(value, account: item(account))
    }

    public static func load(account: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let cached = cache[account] { return cached }
        let found = read(item(account))
        cache[account] = found
        return found
    }

    // MARK: Through the security tool (no prompt: it is on the item's access list)

    private static func runTool(_ args: [String]) -> (status: Int32, out: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: securityTool)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    private static func read(_ account: String) -> String? {
        let result = runTool(["find-generic-password", "-s", service, "-a", account, "-w"])
        guard result.status == 0 else { return nil }
        let value = result.out.trimmingCharacters(in: .newlines)
        return value.isEmpty ? nil : value
    }

    // MARK: Direct access

    private static func add(_ value: String, account: String) {
        var item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(value.utf8),
        ]
        var tool: SecTrustedApplication?
        var access: SecAccess?
        if SecTrustedApplicationCreateFromPath(securityTool, &tool) == errSecSuccess, let tool,
           SecAccessCreate("Ignition" as CFString, [tool] as CFArray, &access) == errSecSuccess, let access {
            item[kSecAttrAccess as String] = access
        }
        SecItemAdd(item as CFDictionary, nil)
    }
}
