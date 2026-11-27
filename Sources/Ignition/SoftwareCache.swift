import Foundation
import IgnitionCore

// MARK: - Names and descriptions saved with the profiles

/// The name and description of a software item, as the lists show it.
struct SoftwareInfo: Codable, Equatable {
    var name: String
    var desc: String
}

/// Names and descriptions of everything the profiles list, saved next to the app icons
/// (`<config>/icons/software.json`). A Mac that has not loaded the Homebrew catalog yet, or does not have an app,
/// still shows what it is; App Store descriptions need no lookup. Older versions leave the file alone (they only
/// touch the .png files there), and like the icons it never counts as a change to save.
enum SoftwareInfoStore {
    static var file: URL { AppPaths.configRoot.appendingPathComponent("icons/software.json") }

    static func load() -> [String: SoftwareInfo] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: SoftwareInfo].self, from: data)) ?? [:]
    }

    /// Writes the file only when its content changes, so git sees no change otherwise.
    static func save(_ info: [String: SoftwareInfo]) {
        guard info != load() else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(info) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// What to save: every item a profile lists. What is saved stays as it is; this Mac only fills in what is missing
    /// (an App Store description comes in the Mac's own language, and Macs that each wrote their own would change
    /// the file back and forth with every save).
    static func merged(saved: [String: SoftwareInfo], profiles: [Profile], known: (String) -> SoftwareInfo?) -> [String: SoftwareInfo] {
        var out: [String: SoftwareInfo] = [:]
        // When nothing better is known: the name the profile itself keeps.
        var fallback: [String: String] = [:]
        for pk in profiles.map(\.packages) {
            for m in pk.mas { fallback["mas:\(m.id)"] = m.name }
            for e in pk.manual { fallback["manual:\(e.name)"] = e.name }
            for i in pk.ignored { fallback[i.key] = i.title }
        }
        for pk in profiles.map(\.packages) {
            let keys = pk.casks.map { "cask:\($0.name)" } + pk.brews.map { "formula:\($0.name)" }
                + pk.mas.map { "mas:\($0.id)" } + pk.manual.map { "manual:\($0.name)" } + pk.ignored.map(\.key)
            for key in keys where out[key] == nil {
                let found = known(key), old = saved[key]
                guard let name = old?.name ?? found?.name ?? fallback[key] else { continue }
                let desc = old.map(\.desc).flatMap { $0.isEmpty ? nil : $0 } ?? found?.desc ?? ""
                out[key] = SoftwareInfo(name: name, desc: desc)
            }
        }
        return out
    }
}

// MARK: - This Mac's software lists, kept between launches

/// What was last read from this Mac (Homebrew, App Store, apps from other sources), so the lists show at once on
/// launch while they are read again in the background. Only on this Mac (in the cache folder), never synced.
struct SoftwareSnapshot: Codable {
    struct Package: Codable {
        var cask: Bool
        var token: String
        var name: String
        var desc: String
        var homepage: String
        var version: String

        init(_ p: BrewPackage) {
            cask = p.kind == .cask; token = p.token; name = p.name; desc = p.desc; homepage = p.homepage; version = p.version
        }
        var package: BrewPackage {
            BrewPackage(kind: cask ? .cask : .formula, token: token, name: name, desc: desc, homepage: homepage, version: version)
        }
    }
    struct App: Codable { var name: String; var path: String }

    var installed: [Package]
    var mas: [MasEntry]
    var masDescriptions: [Int: String]
    var otherApps: [App]
    var otherMatches: [String: Package]

    static var file: URL { AppPaths.cache.appendingPathComponent("software.json") }

    static func load() -> SoftwareSnapshot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(SoftwareSnapshot.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: Self.file, options: .atomic)
    }
}
