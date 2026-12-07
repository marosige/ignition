import Foundation
import CryptoKit

/// A tool or app that comes straight from a public GitHub repository, for what neither Homebrew nor the App Store has.
/// Ignition only downloads and places files: it never runs an install script of the repository.
public struct GitHubTool: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// "owner/repository"
    public var repo: String
    /// The command (or app) name on this Mac.
    public var name: String
    /// A script or program inside the repository. Nil: the download of the newest release.
    public var file: String?
    /// Branch, tag or commit of `file`. Nil: the default branch.
    public var ref: String?
    public var id: String { name }

    public init(repo: String, name: String? = nil, file: String? = nil, ref: String? = nil) {
        self.repo = repo
        self.file = file
        self.ref = ref
        self.name = name ?? Self.defaultName(repo: repo, file: file)
    }

    static func defaultName(repo: String, file: String?) -> String {
        guard let file else { return repo.components(separatedBy: "/").last ?? repo }
        let last = (file as NSString).lastPathComponent
        let base = (last as NSString).deletingPathExtension
        return base.isEmpty ? last : base
    }

    /// Reads what a person types or pastes: "owner/repo", a repository link, or the link of one file in it.
    public static func parse(_ input: String) -> GitHubTool? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://", "www."] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        if let cut = text.firstIndex(where: { $0 == "?" || $0 == "#" }) { text = String(text[..<cut]) }
        let raw = text.hasPrefix("raw.githubusercontent.com/")
        if raw { text.removeFirst("raw.githubusercontent.com/".count) }
        else if text.hasPrefix("github.com/") { text.removeFirst("github.com/".count) }
        var parts = text.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let owner = parts.removeFirst()
        var repository = parts.removeFirst()
        if repository.hasSuffix(".git") { repository.removeLast(4) }
        var tool = GitHubTool(repo: owner + "/" + repository)
        if !parts.isEmpty {
            if !raw {
                guard parts.removeFirst() == "blob" else { return nil }
            }
            if parts.count > 3, parts[0] == "refs", parts[1] == "heads" || parts[1] == "tags" { parts.removeFirst(2) }
            guard parts.count >= 2 else { return nil }
            let ref = parts.removeFirst()
            tool = GitHubTool(repo: tool.repo, file: parts.joined(separator: "/"), ref: ref == "HEAD" ? nil : ref)
        }
        return tool.isValid ? tool : nil
    }

    /// Checked again before every install: profile.json is a text file anyone with access to the repository can edit,
    /// and these values become URLs and file names.
    public var isValid: Bool {
        func matches(_ value: String, _ pattern: String) -> Bool {
            value.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
        }
        let word = "[A-Za-z0-9_][A-Za-z0-9._-]*"
        guard matches(repo, "[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._-]+"),
              !repo.hasSuffix("/."), !repo.hasSuffix("/.."),
              matches(name, word) else { return false }
        if let ref, !matches(ref, word) { return false }
        if let file {
            let parts = file.components(separatedBy: "/")
            if parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return false }
        }
        return true
    }

    public var homepage: URL? { URL(string: "https://github.com/\(repo)") }

    var rawURL: URL? {
        guard let file else { return nil }
        var url = URL(string: "https://raw.githubusercontent.com/\(repo)/\(ref ?? "HEAD")")
        for part in file.components(separatedBy: "/") { url?.appendPathComponent(part) }
        return url
    }
}

public struct GitHubError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browser_download_url: URL
    }
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]
}

/// Which download of a release fits this Mac.
enum ReleaseAsset {
    static var thisArch: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }

    static func isArchive(_ name: String) -> Bool {
        [".zip", ".tar.gz", ".tgz", ".tar.xz", ".tar.bz2"].contains { name.lowercased().hasSuffix($0) }
    }

    /// The best name for this Mac, nil when nothing fits. Disk images and installer packages are not handled.
    static func pick(_ names: [String], arch: String = thisArch) -> String? {
        let otherSystems: Set = ["linux", "windows", "win", "win32", "win64", "freebsd", "openbsd", "netbsd", "android", "ios"]
        let otherFiles = [".sha256", ".sha512", ".md5", ".asc", ".sig", ".pem", ".txt", ".md", ".json", ".yml", ".yaml",
                          ".exe", ".msi", ".deb", ".rpm", ".apk", ".appimage", ".dmg", ".pkg", ".gz.sha256"]
        let scored: [(name: String, score: Int)] = names.compactMap { name in
            let lower = name.lowercased().replacingOccurrences(of: "x86_64", with: "x64")
            let tokens = Set(lower.split(whereSeparator: { "-_. ".contains($0) }).map(String.init))
            guard tokens.isDisjoint(with: otherSystems), !otherFiles.contains(where: lower.hasSuffix) else { return nil }
            // An archive, a script, or a bare program (no extension, apart from dots in a version number).
            let ext = (lower as NSString).pathExtension
            guard isArchive(lower) || ext == "sh" || ext.isEmpty || ext.contains("-") || ext.contains("_") else { return nil }
            let arm = !tokens.isDisjoint(with: ["arm64", "aarch64"])
            let intel = !tokens.isDisjoint(with: ["x64", "amd64", "intel"])
            let universal = !tokens.isDisjoint(with: ["universal", "universal2", "all"])
            let mine = arch == "arm64" ? arm : intel
            if (arm || intel), !mine, !universal { return nil }
            var score = 0
            if !tokens.isDisjoint(with: ["darwin", "macos", "mac", "osx", "apple"]) { score += 4 }
            if mine { score += 2 }
            if universal { score += 1 }
            return (name, score)
        }
        return scored.sorted { ($0.score, $1.name.count, $1.name) > ($1.score, $0.name.count, $0.name) }.first?.name
    }
}

/// Installs, updates and removes GitHub tools. Commands go into ~/bin (with a link where the shell already looks),
/// apps into ~/Applications. Anything replaced is kept in the backup folder.
public struct GitHubInstaller {
    public typealias Fetch = (URL) throws -> Data

    /// What was installed from where (this Mac only, never in the config repo).
    public struct Receipt: Codable, Equatable, Sendable {
        public var repo: String
        public var version: String
        public var path: String
    }

    public enum Outcome: Equatable, Sendable {
        case installed(String), upToDate(String)
    }

    var home: URL
    var receiptsFile: URL
    var backups: URL
    /// A folder every shell has on its PATH (Homebrew's bin). Nil: no link is made.
    var linkDirectory: URL?
    var fetch: Fetch
    var trash: (URL) throws -> Void
    /// False in a test run: nothing may be written into the real home folder.
    var writable = true

    public static var standard: GitHubInstaller {
        let fakeHome = ProcessInfo.processInfo.environment["IGNITION_HOME"]?.isEmpty == false
        let sandboxed = fakeHome || AppPaths.isTestRun
        return GitHubInstaller(
            home: URL(fileURLWithPath: AppPaths.home, isDirectory: true),
            receiptsFile: AppPaths.support.appendingPathComponent("github-installed.json"),
            backups: AppPaths.backups,
            linkDirectory: sandboxed ? nil : Shell.brewPaths.first { FileManager.default.isWritableFile(atPath: $0) }
                .map { URL(fileURLWithPath: $0, isDirectory: true) },
            fetch: download,
            trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
            writable: !AppPaths.isTestRun || fakeHome)
    }

    private var bin: URL { home.appendingPathComponent("bin", isDirectory: true) }
    private var applications: URL { home.appendingPathComponent("Applications", isDirectory: true) }
    private var fm: FileManager { .default }

    // MARK: What is here

    public func receipts() -> [String: Receipt] {
        guard let data = try? Data(contentsOf: receiptsFile) else { return [:] }
        return (try? JSONDecoder().decode([String: Receipt].self, from: data)) ?? [:]
    }

    private func save(_ receipts: [String: Receipt]) throws {
        try fm.createDirectory(at: receiptsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(receipts).write(to: receiptsFile, options: .atomic)
    }

    /// Where the tool is on this Mac, whether Ignition put it there or not.
    public func installedPath(_ tool: GitHubTool) -> String? {
        guard tool.isValid else { return nil }
        var places: [String] = []
        if let receipt = receipts()[tool.name] { places.append(receipt.path) }
        places += [bin.appendingPathComponent(tool.name).path,
                   applications.appendingPathComponent(tool.name + ".app").path,
                   "/Applications/\(tool.name).app"]
        return places.first { fm.fileExists(atPath: $0) }
    }

    // MARK: Finding out what a repository offers

    /// Completes a tool that was named by its repository only: the newest release if it has a download for this Mac,
    /// else a script of the same name at the top of the repository.
    public func resolve(_ tool: GitHubTool) throws -> GitHubTool {
        guard tool.isValid else { throw GitHubError("That is not a GitHub repository.") }
        if tool.file != nil {
            _ = try fileData(tool)
            return tool
        }
        if let release = try newestRelease(tool), ReleaseAsset.pick(release.assets.map(\.name)) != nil { return tool }
        struct Entry: Decodable { let name: String; let type: String }
        let data = try fetch(api(tool, "contents"))
        let files = try JSONDecoder().decode([Entry].self, from: data).filter { $0.type == "file" }.map(\.name)
        let short = tool.name.lowercased()
        let named = ["", ".sh", ".py", ".rb"].lazy.compactMap { ext in files.first { $0.lowercased() == short + ext } }.first
        let scripts = files.filter { $0.hasSuffix(".sh") && !$0.lowercased().hasPrefix("install") }
        guard let file = named ?? (scripts.count == 1 ? scripts[0] : nil) else {
            throw GitHubError("\(tool.repo) has no release download for this Mac and no script named \(tool.name). Paste the link of the file to install (github.com/\(tool.repo)/blob/main/…).")
        }
        var found = tool
        found.file = file
        guard found.isValid else { throw GitHubError("\(file) cannot be installed.") }
        return found
    }

    private func api(_ tool: GitHubTool, _ path: String) -> URL {
        URL(string: "https://api.github.com/repos/\(tool.repo)/\(path)")!
    }

    private func newestRelease(_ tool: GitHubTool) throws -> GitHubRelease? {
        let data = try fetch(api(tool, "releases"))
        let releases = try JSONDecoder().decode([GitHubRelease].self, from: data).filter { !$0.draft }
        return releases.first { !$0.prerelease } ?? releases.first
    }

    private func fileData(_ tool: GitHubTool) throws -> Data {
        guard let url = tool.rawURL else { throw GitHubError("No file to download.") }
        let data = try fetch(url)
        guard Self.isProgram(data) else { throw GitHubError("\(tool.file ?? "") is not a script or program.") }
        return data
    }

    /// Starts like something that can be run: "#!" or a Mach-O program.
    static func isProgram(_ data: Data) -> Bool {
        if data.starts(with: Data("#!".utf8)) { return true }
        let magics: [[UInt8]] = [[0xcf, 0xfa, 0xed, 0xfe], [0xce, 0xfa, 0xed, 0xfe], [0xca, 0xfe, 0xba, 0xbe]]
        return magics.contains { data.starts(with: $0) }
    }

    // MARK: Install

    /// Installs the newest version, or says that it is here already.
    @discardableResult
    public func install(_ tool: GitHubTool, log: (String) -> Void = { _ in }) throws -> Outcome {
        guard tool.isValid else { throw GitHubError("\(tool.repo) is not a valid GitHub entry.") }
        guard writable else { throw GitHubError("This is a test run: nothing is installed.") }
        let work = fm.temporaryDirectory.appendingPathComponent("ignition-github-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        return tool.file == nil ? try installRelease(tool, work: work, log: log) : try installFile(tool, work: work, log: log)
    }

    private func installFile(_ tool: GitHubTool, work: URL, log: (String) -> Void) throws -> Outcome {
        let data = try fileData(tool)
        let version = SHA256.hash(data: data).prefix(4).map { String(format: "%02x", $0) }.joined()
        let target = bin.appendingPathComponent(tool.name)
        if (try? Data(contentsOf: target)) == data {
            try finish(tool, version: version, at: target, log: log)
            return .upToDate(version)
        }
        let staged = work.appendingPathComponent(tool.name)
        try data.write(to: staged)
        try place(command: staged, as: tool, log: log)
        try finish(tool, version: version, at: target, log: log)
        return .installed(version)
    }

    private func installRelease(_ tool: GitHubTool, work: URL, log: (String) -> Void) throws -> Outcome {
        guard let release = try newestRelease(tool) else { throw GitHubError("\(tool.repo) has no release.") }
        if let receipt = receipts()[tool.name], receipt.repo == tool.repo, receipt.version == release.tag_name,
           fm.fileExists(atPath: receipt.path) {
            return .upToDate(release.tag_name)
        }
        guard let pick = ReleaseAsset.pick(release.assets.map(\.name)),
              let asset = release.assets.first(where: { $0.name == pick }) else {
            throw GitHubError("The newest release of \(tool.repo) (\(release.tag_name)) has no zip, tar or program for this Mac.")
        }
        log("Downloading \(asset.name) (\(release.tag_name))")
        let archive = work.appendingPathComponent("download")
        try fetch(asset.browser_download_url).write(to: archive)
        var program = archive
        var app: URL?
        if ReleaseAsset.isArchive(asset.name) {
            let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
            try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
            let result = asset.name.lowercased().hasSuffix(".zip")
                ? Shell.run("/usr/bin/ditto", ["-x", "-k", archive.path, unpacked.path])
                : Shell.run("/usr/bin/tar", ["-xf", archive.path, "-C", unpacked.path])
            guard result.ok else { throw GitHubError("Could not unpack \(asset.name): \(result.combined)") }
            let content = contents(of: unpacked)
            app = content.apps.first
            if app == nil {
                let programs = content.files.filter { url in
                    (try? FileHandle(forReadingFrom: url).read(upToCount: 4)).map(Self.isProgram) ?? false
                }
                guard let found = programs.first(where: { $0.lastPathComponent == tool.name }) ?? (programs.count == 1 ? programs[0] : nil) else {
                    throw GitHubError("\(asset.name) holds no app and no program named \(tool.name).")
                }
                program = found
            }
        } else if !Self.isProgram((try? Data(contentsOf: archive)) ?? Data()) {
            throw GitHubError("\(asset.name) is not a script or program.")
        }
        let target: URL
        if let app {
            target = applications.appendingPathComponent(app.lastPathComponent, isDirectory: true)
            try fm.createDirectory(at: applications, withIntermediateDirectories: true)
            try backUp(target)
            try fm.moveItem(at: app, to: target)
            // Marked like a download from a browser, so macOS checks the app before it first opens.
            let mark = "0081;\(String(Int(Date().timeIntervalSince1970), radix: 16));Ignition;"
            Shell.run("/usr/bin/xattr", ["-w", "com.apple.quarantine", mark, target.path])
        } else {
            target = bin.appendingPathComponent(tool.name)
            try place(command: program, as: tool, log: log)
        }
        try finish(tool, version: release.tag_name, at: target, log: log)
        return .installed(release.tag_name)
    }

    /// Apps and plain files in an unpacked download. Links are left out: they could point anywhere.
    private func contents(of folder: URL) -> (apps: [URL], files: [URL]) {
        var apps: [URL] = [], files: [URL] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
        guard let walk = fm.enumerator(at: folder, includingPropertiesForKeys: keys) else { return ([], []) }
        for case let url as URL in walk {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true { continue }
            if values?.isDirectory == true, url.pathExtension == "app" {
                apps.append(url)
                walk.skipDescendants()
            } else if values?.isRegularFile == true {
                files.append(url)
            }
        }
        return (apps.sorted { $0.path < $1.path }, files.sorted { $0.path < $1.path })
    }

    private func place(command staged: URL, as tool: GitHubTool, log: (String) -> Void) throws {
        let target = bin.appendingPathComponent(tool.name)
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
        try backUp(target)
        try fm.moveItem(at: staged, to: target)
    }

    /// Moves what is at `url` into the backup folder.
    private func backUp(_ url: URL) throws {
        guard (try? fm.attributesOfItem(atPath: url.path)) != nil else { return }
        let folder = backups.appendingPathComponent("github-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(4))", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.moveItem(at: url, to: folder.appendingPathComponent(url.lastPathComponent))
    }

    /// Links a command where the shell looks, and writes the receipt.
    private func finish(_ tool: GitHubTool, version: String, at target: URL, log: (String) -> Void) throws {
        if target.pathExtension != "app" { link(tool.name, to: target, log: log) }
        var all = receipts()
        all[tool.name] = Receipt(repo: tool.repo, version: version, path: target.path)
        try save(all)
    }

    private func link(_ name: String, to target: URL, log: (String) -> Void) {
        guard let linkDirectory else { return }
        let link = linkDirectory.appendingPathComponent(name)
        if let current = try? fm.destinationOfSymbolicLink(atPath: link.path), current == target.path { return }
        // Something else has that name (a Homebrew tool, perhaps): it stays.
        guard (try? fm.attributesOfItem(atPath: link.path)) == nil else {
            log("\(link.path) exists already: \(name) is in ~/bin only")
            return
        }
        do { try fm.createSymbolicLink(atPath: link.path, withDestinationPath: target.path) }
        catch { log("\(name) is in ~/bin; add that folder to your PATH to run it by name") }
    }

    // MARK: Uninstall

    /// Moves the tool to the Trash and forgets it.
    public func uninstall(_ tool: GitHubTool) throws {
        guard writable else { throw GitHubError("This is a test run: nothing is removed.") }
        guard let path = installedPath(tool) else { throw GitHubError("\(tool.name) is not installed.") }
        if let linkDirectory {
            let link = linkDirectory.appendingPathComponent(tool.name)
            if (try? fm.destinationOfSymbolicLink(atPath: link.path)) == path { try fm.removeItem(at: link) }
        }
        try trash(URL(fileURLWithPath: path))
        var all = receipts()
        all[tool.name] = nil
        try save(all)
    }

    // MARK: Network

    /// Public repositories only, without any token: the one Ignition has is for the config repository.
    static func download(_ url: URL) throws -> Data {
        guard url.scheme == "https" else { throw GitHubError("Only https downloads are allowed.") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        request.setValue("Ignition", forHTTPHeaderField: "User-Agent")
        final class Box: @unchecked Sendable { var result: Result<Data, Error> = .failure(GitHubError("No answer from GitHub.")) }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error { box.result = .failure(error) }
            else if status == 200, let data { box.result = .success(data) }
            else if status == 404 { box.result = .failure(GitHubError("Not found on GitHub (only public repositories work): \(url.path)")) }
            else if status == 403 || status == 429 { box.result = .failure(GitHubError("GitHub refuses more requests for now. Try again in an hour.")) }
            else { box.result = .failure(GitHubError("GitHub answered \(status) for \(url.path)")) }
            done.signal()
        }.resume()
        done.wait()
        return try box.result.get()
    }
}
