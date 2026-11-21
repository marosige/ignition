import Foundation

/// Saves everything Ignition would put on GitHub (profiles and the dotfiles in them) to a single ZIP file,
/// and loads it back. For people who do not want a Git repository.
public enum BackupService {
    public struct BackupError: LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    /// Where the data lives on this Mac (the folder that would be synced).
    public static var dataFolder: URL { AppPaths.configRoot }

    /// A file name like `Ignition-backup-2026-11-19.zip`.
    public static func suggestedName(now: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return "Ignition-backup-\(f.string(from: now)).zip"
    }

    /// Zips the data folder to `destination`. Returns how many profiles it holds.
    @discardableResult
    public static func export(to destination: URL) throws -> Int {
        let fm = FileManager.default
        let root = dataFolder
        guard fm.fileExists(atPath: AppPaths.profiles.path), !ConfigStore.profileNames().isEmpty else {
            throw BackupError(message: "There is nothing to back up yet: no profiles on this Mac.")
        }
        try? fm.removeItem(at: destination)
        let r = Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", root.path, destination.path])
        guard r.ok, fm.fileExists(atPath: destination.path) else {
            throw BackupError(message: "Could not create the ZIP file." + (r.combined.isEmpty ? "" : "\n\n" + r.combined))
        }
        saveSnapshot()
        return ConfigStore.profileNames().count
    }

    /// Looks into a backup without changing anything: how many profiles it holds (nil: not an Ignition backup).
    public static func inspect(_ zip: URL) -> Int? {
        guard let extracted = try? extract(zip) else { return nil }
        defer { try? FileManager.default.removeItem(at: extracted.temp) }
        return extracted.profileCount
    }

    /// Replaces this Mac's profiles with the ones in the backup. Returns how many profiles were loaded.
    @discardableResult
    public static func restore(from zip: URL) throws -> Int {
        let fm = FileManager.default
        let extracted = try extract(zip)
        defer { try? fm.removeItem(at: extracted.temp) }
        let dest = dataFolder
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.copyItem(at: extracted.root, to: dest)
        saveSnapshot()
        return extracted.profileCount
    }

    // MARK: The state at the last backup (for the change log)

    /// A copy of the data as it was when the last backup was saved or restored.
    public static var snapshotFolder: URL { AppPaths.support.appendingPathComponent("last-backup", isDirectory: true) }

    public static func saveSnapshot() {
        let fm = FileManager.default
        try? fm.removeItem(at: snapshotFolder)
        try? fm.copyItem(at: dataFolder, to: snapshotFolder)
    }

    public static var hasSnapshot: Bool { FileManager.default.fileExists(atPath: snapshotFolder.appendingPathComponent("profiles").path) }

    public static func snapshotProfileNames() -> [String] {
        let dir = snapshotFolder.appendingPathComponent("profiles")
        let kids = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return kids.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("profile.json").path) }.map(\.lastPathComponent)
    }

    public static func snapshotProfile(_ name: String) -> Profile? {
        let file = snapshotFolder.appendingPathComponent("profiles/\(name)/profile.json")
        return (try? Data(contentsOf: file)).flatMap { try? ConfigStore.profile(from: $0) }
    }

    /// Dotfiles of a profile that differ from the snapshot: status "A" (new), "M" (changed) or "D" (gone), with the path
    /// the diff views expect (`…/<profile>/dotfiles/<file>`).
    public static func dotfileChanges(profile name: String) -> [(status: String, path: String)] {
        let fm = FileManager.default
        func files(_ folder: URL) -> [String: URL] {
            var out: [String: URL] = [:]
            guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                             options: [.producesRelativePathURLs]) else { return out }
            for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                if [".DS_Store", ".gitkeep"].contains(url.lastPathComponent) { continue }
                out[url.relativePath] = folder.appendingPathComponent(url.relativePath)
            }
            return out
        }
        let old = files(snapshotFolder.appendingPathComponent("profiles/\(name)/dotfiles"))
        let new = files(AppPaths.dotfilesDir(name))
        var out: [(String, String)] = []
        func path(_ rel: String) -> String { "profiles/\(name)/dotfiles/\(rel)" }
        for (rel, url) in new.sorted(by: { $0.key < $1.key }) {
            if let before = old[rel] { if !fm.contentsEqual(atPath: before.path, andPath: url.path) { out.append(("M", path(rel))) } }
            else { out.append(("A", path(rel))) }
        }
        for rel in old.keys.sorted() where new[rel] == nil { out.append(("D", path(rel))) }
        return out
    }

    // MARK: Reading a backup

    private struct Extracted {
        let temp: URL
        /// The folder that holds `profiles/`.
        let root: URL
        let profileCount: Int
    }

    private static func extract(_ zip: URL) throws -> Extracted {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("ignition-backup-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        let r = Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, temp.path])
        guard r.ok else {
            try? fm.removeItem(at: temp)
            throw BackupError(message: "That file could not be opened as a ZIP.")
        }
        guard let root = findRoot(in: temp, depth: 0) else {
            try? fm.removeItem(at: temp)
            throw BackupError(message: "This ZIP does not look like an Ignition backup (no profiles inside).")
        }
        let profiles = (try? fm.contentsOfDirectory(at: root.appendingPathComponent("profiles"), includingPropertiesForKeys: nil)) ?? []
        let count = profiles.filter { fm.fileExists(atPath: $0.appendingPathComponent("profile.json").path) }.count
        return Extracted(temp: temp, root: root, profileCount: count)
    }

    /// The folder that has a `profiles` folder with at least one `profile.json` (a few levels down at most).
    private static func findRoot(in folder: URL, depth: Int) -> URL? {
        let fm = FileManager.default
        let profiles = folder.appendingPathComponent("profiles")
        if let kids = try? fm.contentsOfDirectory(at: profiles, includingPropertiesForKeys: nil),
           kids.contains(where: { fm.fileExists(atPath: $0.appendingPathComponent("profile.json").path) }) {
            return folder
        }
        guard depth < 3 else { return nil }
        for child in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where child.lastPathComponent != "__MACOSX" && !child.lastPathComponent.hasPrefix(".") {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue,
               let found = findRoot(in: child, depth: depth + 1) { return found }
        }
        return nil
    }
}
