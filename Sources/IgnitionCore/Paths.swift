import Foundation

public enum AppPaths {
    /// The home folder. `IGNITION_HOME` points it somewhere else (screenshot mode); macOS ignores $HOME here.
    public static var home: String {
        if let override = ProcessInfo.processInfo.environment["IGNITION_HOME"], !override.isEmpty { return override }
        return NSHomeDirectory()
    }
    /// `IGNITION_SUPPORT_DIR=/tmp/x` runs Ignition on a separate, empty data folder (and its own preferences and
    /// no saved token), while it still reads this Mac's real settings, Dock and apps: a first launch to try things out.
    public static let testFolder: String? = ProcessInfo.processInfo.environment["IGNITION_SUPPORT_DIR"].flatMap { $0.isEmpty ? nil : $0 }
    public static var isTestRun: Bool { testFolder != nil }
    /// Ignition's own preferences (a separate set in a test run).
    public static let defaults: UserDefaults = testFolder != nil ? (UserDefaults(suiteName: "ignition.test-run") ?? .standard) : .standard

    public static var support: URL {
        let url = testFolder.map { URL(fileURLWithPath: expandTilde($0), isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Ignition", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// Local clone of the private config repository.
    public static var repo: URL { support.appendingPathComponent("repo", isDirectory: true) }
    /// Folder inside the repo that holds Ignition's data (configurable, default `ignition`).
    public static var configFolder = "ignition"
    public static var configRoot: URL { repo.appendingPathComponent(configFolder, isDirectory: true) }

    /// Trims slashes and refuses paths that would leave the repo.
    public static func normalizeFolder(_ input: String) -> String {
        let parts = input.split(separator: "/").map(String.init).filter { $0 != "." && $0 != ".." && !$0.isEmpty }
        return parts.isEmpty ? "ignition" : parts.joined(separator: "/")
    }
    public static var profiles: URL { configRoot.appendingPathComponent("profiles", isDirectory: true) }
    public static var device: URL { support.appendingPathComponent("device.json") }
    public static var cache: URL {
        let url = support.appendingPathComponent("cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    public static var generatedBrewfile: URL { support.appendingPathComponent("Brewfile") }
    public static var backups: URL {
        URL(fileURLWithPath: expandTilde("~/.ignition-backup"), isDirectory: true)
    }

    public static func profileDir(_ name: String) -> URL {
        profiles.appendingPathComponent(name, isDirectory: true)
    }
    public static func profileFile(_ name: String) -> URL {
        profileDir(name).appendingPathComponent("profile.json")
    }
    public static func dotfilesDir(_ name: String) -> URL {
        profileDir(name).appendingPathComponent("dotfiles", isDirectory: true)
    }
}
