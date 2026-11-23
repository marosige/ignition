import Foundation
import AppKit

/// An app in macOS's "Allow in the Menu Bar" list on this Mac.
public struct MenuBarItem: Identifiable, Equatable, Sendable {
    public let bundleID: String
    public let name: String
    /// Where the app is, when it is (still) installed.
    public let path: String?
    public var visibility: MenuBarVisibility
    public var id: String { bundleID }

    public init(bundleID: String, name: String, path: String?, visibility: MenuBarVisibility) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
        self.visibility = visibility
    }
}

/// One app Apply has to switch.
public struct MenuBarChange: Equatable, Sendable {
    public let item: MenuBarItem
    public let wanted: MenuBarVisibility
}

/// What Ignition can do with the list on this Mac.
public enum MenuBarAccess: Equatable, Sendable {
    case items([MenuBarItem])
    /// Only apps with Full Disk Access may read it.
    case noAccess
    /// The file is not laid out the way Ignition knows (another macOS version): never written.
    case unknownFormat

    public var items: [MenuBarItem]? { if case .items(let list) = self { return list } else { return nil } }
}

/// Reads and sets "Allow in the Menu Bar" (System Settings > Menu Bar, macOS 26).
///
/// macOS has no command or API for it. Control Center keeps the list in its group container under
/// `trackedApplications`: a property list inside the property list, a flat array of alternating keys
/// (`{bundle: {_0: <bundle id>}}`) and values (`{isAllowed, location, menuItemLocations}`). Apple does not document it,
/// so everything that does not look exactly like that is refused, and only `isAllowed` is ever changed.
public enum MenuBarStore {
    static let key = "trackedApplications"
    /// One change at a time: the next one starts from what the last one wrote.
    private static let lock = NSLock()

    /// A test run works on a file of its own, never on this Mac's.
    static var file: URL {
        if AppPaths.isTestRun { return AppPaths.support.appendingPathComponent("menu-bar-test.plist") }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
    }

    public enum Failure: LocalizedError, Equatable {
        case unknownFormat, noAccess, notKept, notWritten(String)

        public var errorDescription: String? {
            switch self {
            case .unknownFormat: return "This version of macOS keeps the menu bar list in a way Ignition does not know. Nothing was changed."
            case .noAccess: return "Setting which apps show in the menu bar needs Full Disk Access."
            case .notKept: return "macOS did not keep the menu bar change. Switch it in System Settings › Menu Bar."
            case .notWritten(let why): return "The menu bar list could not be changed: \(why)"
            }
        }
    }

    // MARK: The file's layout (pure)

    private static func unpack(_ data: Data) throws -> (outer: [String: Any], list: [Any]) {
        guard let outer = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let inner = outer[key] as? Data,
              let list = (try? PropertyListSerialization.propertyList(from: inner, format: nil)) as? [Any],
              list.count.isMultiple(of: 2) else { throw Failure.unknownFormat }
        for i in stride(from: 0, to: list.count, by: 2) {
            guard let location = list[i] as? [String: Any], let value = list[i + 1] as? [String: Any],
                  isBool(value["isAllowed"]) else { throw Failure.unknownFormat }
            // The value repeats its key; when it does not, the pairs are not what they seem.
            if let repeated = value["location"] {
                guard let repeated = repeated as? [String: Any], NSDictionary(dictionary: repeated).isEqual(to: location) else {
                    throw Failure.unknownFormat
                }
            }
        }
        return (outer, list)
    }

    private static func isBool(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func bundleID(_ location: Any) -> String? {
        ((location as? [String: Any])?["bundle"] as? [String: Any])?["_0"] as? String
    }

    /// Bundle id to whether it may show in the menu bar. Entries of another kind are left out.
    static func parse(_ data: Data) throws -> [String: Bool] {
        let list = try unpack(data).list
        var out: [String: Bool] = [:]
        for i in stride(from: 0, to: list.count, by: 2) {
            guard let id = bundleID(list[i]), let allowed = (list[i + 1] as? [String: Any])?["isAllowed"] as? Bool else { continue }
            out[id] = allowed
        }
        guard !out.isEmpty else { throw Failure.unknownFormat }
        return out
    }

    /// The same file with other `isAllowed` values, and nothing else different. Unknown bundle ids are ignored.
    static func updating(_ data: Data, _ changes: [String: Bool]) throws -> Data {
        let (outer, list) = try unpack(data)
        var newList = list
        for i in stride(from: 0, to: list.count, by: 2) {
            guard let id = bundleID(list[i]), let allowed = changes[id], var value = list[i + 1] as? [String: Any] else { continue }
            value["isAllowed"] = allowed
            newList[i + 1] = value
        }
        var newOuter = outer
        newOuter[key] = try PropertyListSerialization.data(fromPropertyList: newList, format: .binary, options: 0)
        let out = try PropertyListSerialization.data(fromPropertyList: newOuter, format: .binary, options: 0)

        // Read it back: the same apps with the wanted values, and everything else untouched.
        let before = try parse(data), after = try parse(out)
        guard after == before.merging(changes.filter { before[$0.key] != nil }, uniquingKeysWith: { $1 }) else { throw Failure.unknownFormat }
        var rest = outer, newRest = try unpack(out).outer
        rest[key] = nil
        newRest[key] = nil
        guard NSDictionary(dictionary: rest).isEqual(to: newRest) else { throw Failure.unknownFormat }
        return out
    }

    /// The tracked app a saved name stands for. `bundleID`: the id of the app with that name on this Mac, if any.
    static func match(_ name: String, in items: [MenuBarItem], bundleID: String?) -> MenuBarItem? {
        items.first { $0.bundleID == bundleID } ?? items.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    // MARK: This Mac

    /// The list on this Mac. Never brings up a permission prompt: it is only opened once Full Disk Access is there.
    public static func access() -> MenuBarAccess {
        guard AppPaths.isTestRun || FullDiskAccess.granted == true else { return .noAccess }
        guard let data = try? Data(contentsOf: file) else { return AppPaths.isTestRun ? .noAccess : .unknownFormat }
        guard let allowed = try? parse(data) else { return .unknownFormat }
        return .items(allowed.map { id, allowed in
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            return MenuBarItem(bundleID: id, name: url?.deletingPathExtension().lastPathComponent ?? id, path: url?.path,
                               visibility: allowed ? .allowed : .hidden)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
    }

    private static func installedBundleID(_ name: String) -> String? {
        Setup.appPath(named: name).flatMap { Bundle(path: $0)?.bundleIdentifier }
    }

    /// The app is on this Mac.
    public static func isInstalled(_ name: String) -> Bool { Setup.appPath(named: name) != nil }

    /// The saved apps this Mac has differently.
    public static func changes(_ wanted: [String: MenuBarVisibility], in items: [MenuBarItem]) -> [MenuBarChange] {
        wanted.sorted { $0.key < $1.key }.compactMap { name, visibility in
            guard let item = match(name, in: items, bundleID: installedBundleID(name)), item.visibility != visibility else { return nil }
            return MenuBarChange(item: item, wanted: visibility)
        }
    }

    /// Saved as hidden and installed, but macOS does not list them yet: it does once they have shown an icon.
    public static func notListedYet(_ wanted: [String: MenuBarVisibility], in items: [MenuBarItem]) -> [String] {
        wanted.filter { $0.value == .hidden }.keys.sorted().filter { name in
            guard let id = installedBundleID(name) else { return false }
            return match(name, in: items, bundleID: id) == nil
        }
    }

    /// The saved name that stands for this app, if one does.
    public static func savedName(for item: MenuBarItem, in wanted: [String: MenuBarVisibility]) -> String? {
        wanted.keys.first { $0.caseInsensitiveCompare(item.name) == .orderedSame }
    }

    /// Sets the apps (bundle id to allowed), restarts Control Center so it reads them, and checks that they stayed.
    /// Takes a few seconds; not for the main thread.
    public static func set(_ changes: [String: Bool]) throws {
        lock.lock()
        defer { lock.unlock() }
        guard AppPaths.isTestRun || FullDiskAccess.granted == true else { throw Failure.noAccess }
        func content() throws -> Data {
            do { return try Data(contentsOf: file) } catch { throw Failure.notWritten(error.localizedDescription) }
        }
        func differing(_ data: Data) throws -> [String: Bool] {
            let now = try parse(data)
            return changes.filter { now[$0.key] != nil && now[$0.key] != $0.value }
        }
        guard try !differing(content()).isEmpty else { return }

        // Once more if macOS put the old list back.
        for _ in 0..<2 {
            try whileControlCenterStandsStill {
                let data = try content()
                let wanted = try differing(data)
                guard !wanted.isEmpty else { return }
                let updated = try updating(data, wanted)
                do {
                    try backUp(data)
                    try replace(with: updated)
                } catch { throw Failure.notWritten(error.localizedDescription) }
            }
            for attempt in 0..<10 {
                if !AppPaths.isTestRun { Thread.sleep(forTimeInterval: attempt == 0 ? 2 : 1) }
                if let data = try? content(), let left = try? differing(data), left.isEmpty { return }
            }
        }
        throw Failure.notKept
    }

    /// Control Center holds the list and writes it whenever it likes, and the preferences daemon holds it as well. So
    /// Control Center is paused, what it wrote last gets a moment to reach the file, and after the change both are
    /// restarted without a chance to write what they remember. macOS starts both again at once.
    private static func whileControlCenterStandsStill(_ change: () throws -> Void) throws {
        guard !AppPaths.isTestRun else { return try change() }
        Shell.run("killall", ["-STOP", "ControlCenter"])
        Thread.sleep(forTimeInterval: 0.5)
        do { try change() } catch {
            // Nothing was written: it just goes on.
            Shell.run("killall", ["-CONT", "ControlCenter"])
            throw error
        }
        Shell.run("killall", ["-9", "cfprefsd"])
        Shell.run("killall", ["-9", "ControlCenter"])
    }

    /// The whole file in one step, so it is never half written, keeping its permissions.
    private static func replace(with data: Data) throws {
        let fm = FileManager.default
        let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: file, create: true)
        defer { try? fm.removeItem(at: folder) }
        let temp = folder.appendingPathComponent(file.lastPathComponent)
        try data.write(to: temp)
        _ = try fm.replaceItemAt(file, withItemAt: temp)
    }

    /// The file as it was before a change, on this Mac only. The last three are kept.
    private static func backUp(_ data: Data) throws {
        let fm = FileManager.default
        let folder = AppPaths.support.appendingPathComponent("menu-bar-backup", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss-SSS"
        try data.write(to: folder.appendingPathComponent(formatter.string(from: Date()) + ".plist"), options: .atomic)
        let all = try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".plist") }.sorted()
        for old in all.dropLast(3) { try? fm.removeItem(at: folder.appendingPathComponent(old)) }
    }
}

/// Whether Ignition may read what only apps with Full Disk Access may. Never brings up a prompt.
public enum FullDiskAccess {
    /// Nil: there is nothing to try it on.
    public static var granted: Bool? {
        let fm = FileManager.default
        for folder in ["Library/Safari", "Library/Application Support/com.apple.TCC"] {
            let path = NSHomeDirectory() + "/" + folder
            guard fm.fileExists(atPath: path) else { continue }
            return (try? fm.contentsOfDirectory(atPath: path)) != nil
        }
        return nil
    }
}

extension Setup {
    /// Shows and hides menu bar apps the way the profiles say. Apps macOS does not list here are left alone.
    public static func applyMenuBar(_ wanted: [String: MenuBarVisibility], log: Log) -> Bool {
        switch MenuBarStore.access() {
        case .noAccess, .unknownFormat:
            // Nothing Ignition can do: Apply lists them to switch by hand.
            return true
        case .items(let items):
            let changes = MenuBarStore.changes(wanted, in: items)
            guard !changes.isEmpty else { return true }
            do {
                try MenuBarStore.set(Dictionary(changes.map { ($0.item.bundleID, $0.wanted == .allowed) }, uniquingKeysWith: { $1 }))
                for change in changes { log("✓ Menu bar: \(change.item.name) \(change.wanted.label.lowercased())") }
                return true
            } catch {
                log("✗ Menu bar: \(error.localizedDescription)")
                return false
            }
        }
    }
}
