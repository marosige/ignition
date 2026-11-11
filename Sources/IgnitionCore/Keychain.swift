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

    /// Items written by this scheme. Older schemes used the plain name or ".open".
    private static func current(_ account: String) -> String { account + ".cli" }
    private static func previous(_ account: String) -> String { account + ".open" }

    public static func save(_ value: String, account: String) {
        lock.lock(); defer { lock.unlock() }
        cache[account] = value
        removeAll(account)
        guard !value.isEmpty else { return }
        add(value, account: current(account))
    }

    public static func load(account: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let cached = cache[account] { return cached }
        var found = read(current(account))
        if found == nil {
            // Older versions: ".open" is readable by the tool without a prompt; the plain
            // name may ask once. Move whatever is found to the current scheme.
            if let old = read(previous(account)) ?? readDirect(account) {
                found = old
                removeAll(account)
                add(old, account: current(account))
            }
        }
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

    private static func removeAll(_ account: String) {
        for name in [current(account), previous(account), account] {
            _ = runTool(["delete-generic-password", "-s", service, "-a", name])
        }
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

    /// Items from the oldest version, saved under the plain name for the app itself.
    private static func readDirect(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
