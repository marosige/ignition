import Foundation

public struct BrewPackage: Identifiable, Hashable {
    public enum Kind: String { case formula, cask }
    public let kind: Kind
    public let token: String
    public var name: String
    public var desc: String
    public var homepage: String
    public var version: String
    public var id: String { "\(kind.rawValue):\(token)" }

    public init(kind: Kind, token: String, name: String? = nil, desc: String = "", homepage: String = "", version: String = "") {
        self.kind = kind
        self.token = token
        self.name = name ?? token
        self.desc = desc
        self.homepage = homepage
        self.version = version
    }
}

public enum Brew {
    public static var executable: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    public static var isInstalled: Bool { executable != nil }

    /// Installs Homebrew (and Apple's developer tools it needs) when it is missing, so that no action fails with
    /// "brew: No such file or directory". Nil when Homebrew is there; otherwise the failure to hand back.
    public static func ensureInstalled(log: @escaping (String) -> Void = { _ in }) -> ShellResult? {
        if isInstalled { return nil }
        guard DeveloperTools.install(log: log) else {
            return ShellResult(status: 1, out: "", err: "Apple's developer tools must be installed first. Open the Overview and click Install, then try again.")
        }
        if installHomebrew(log: log) { return nil }
        if Privileged.cancelledByUser { return ShellResult(status: 130, out: "", err: "Cancelled") }
        return ShellResult(status: 1, out: "", err: "Homebrew must be installed first, and it could not be installed by itself. Open the Overview and click Install, or install it from brew.sh, then try again.")
    }

    /// One Homebrew installer at a time: the one started at launch, by Apply, or by a button.
    private static let installLock = NSLock()

    /// Runs the official Homebrew installer without Terminal. The installer asks for administrator rights through
    /// the same password Ignition already knows how to ask for (`SUDO_ASKPASS`), so nothing is typed anywhere else.
    /// Returns false when it failed or no password was given. Callers that arrive while it runs wait for it.
    public static func installHomebrew(log: @escaping (String) -> Void) -> Bool {
        installLock.lock()
        defer { installLock.unlock() }
        if isInstalled { return true }
        log("Installing Homebrew… one moment, this takes a few minutes.")
        let script = "/bin/bash -c \"$(/usr/bin/curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
        let r = Privileged.withRequiredAskpass(true, cancelled: ShellResult(status: 130, out: "", err: "Cancelled")) { sudo in
            var env = sudo
            env["NONINTERACTIVE"] = "1"
            return Shell.run("/bin/bash", ["-c", script], env: env, onLine: log)
        }
        return r.ok && isInstalled
    }

    // MARK: Catalog

    private struct RawFormula: Decodable {
        let name: String
        let desc: String?
        let homepage: String?
        let versions: Versions?
        struct Versions: Decodable { let stable: String? }
    }
    private struct RawCask: Decodable {
        let token: String
        let name: [String]?
        let desc: String?
        let homepage: String?
        let version: String?
    }

    /// Downloads (and caches for a day) the public Homebrew indexes.
    /// The catalog from Homebrew's site, kept on disk. `maxAge`: how old the kept copy may be (`.infinity`: any age,
    /// downloaded only when there is none).
    public static func loadCatalog(forceRefresh: Bool = false, maxAge: TimeInterval = 86_400) async throws -> [BrewPackage] {
        async let formulae = fetch("formula", refresh: forceRefresh, maxAge: maxAge)
        async let casks = fetch("cask", refresh: forceRefresh, maxAge: maxAge)
        let (f, c) = try await (formulae, casks)
        let decoder = JSONDecoder()
        let rawF = try decoder.decode([RawFormula].self, from: f)
        let rawC = try decoder.decode([RawCask].self, from: c)
        var out: [BrewPackage] = []
        out.reserveCapacity(rawF.count + rawC.count)
        for r in rawC {
            out.append(BrewPackage(kind: .cask, token: r.token, name: r.name?.first ?? r.token,
                                   desc: r.desc ?? "", homepage: r.homepage ?? "", version: r.version ?? ""))
        }
        for r in rawF {
            out.append(BrewPackage(kind: .formula, token: r.name, name: r.name,
                                   desc: r.desc ?? "", homepage: r.homepage ?? "", version: r.versions?.stable ?? ""))
        }
        return out
    }

    /// How old the kept catalog is (nil: there is none).
    public static func catalogAge() -> TimeInterval? {
        let ages = ["formula", "cask"].map { kind -> TimeInterval? in
            let path = AppPaths.cache.appendingPathComponent("\(kind).json").path
            guard let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { return nil }
            return Date().timeIntervalSince(date)
        }
        guard let a = ages[0], let b = ages[1] else { return nil }
        return max(a, b)
    }

    private static func fetch(_ kind: String, refresh: Bool, maxAge: TimeInterval) async throws -> Data {
        let file = AppPaths.cache.appendingPathComponent("\(kind).json")
        if !refresh,
           let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
           let date = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(date) < maxAge,
           let data = try? Data(contentsOf: file) {
            return data
        }
        let url = URL(string: "https://formulae.brew.sh/api/\(kind).json")!
        let (data, _) = try await URLSession.shared.data(from: url)
        try? data.write(to: file, options: .atomic)
        return data
    }

    public static func search(_ query: String, in catalog: [BrewPackage], kinds: Set<BrewPackage.Kind>, limit: Int = 80) -> [BrewPackage] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        var scored: [(Int, BrewPackage)] = []
        for p in catalog where kinds.contains(p.kind) {
            let token = p.token.lowercased()
            let name = p.name.lowercased()
            var score = 0
            if token == q || name == q { score = 100 }
            else if token.hasPrefix(q) || name.hasPrefix(q) { score = 80 }
            else if token.contains(q) || name.contains(q) { score = 60 }
            else if p.desc.lowercased().contains(q) { score = 20 }
            if score > 0 { scored.append((score + (p.kind == .cask ? 1 : 0), p)) }
        }
        return scored.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.token < $1.1.token }
            .prefix(limit).map(\.1)
    }

    // MARK: Installed

    public static func installed() -> [BrewPackage] {
        guard isInstalled else { return [] }
        let r = Shell.run("brew", ["info", "--json=v2", "--installed"])
        guard r.ok, let data = r.out.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var out: [BrewPackage] = []
        for f in (json["formulae"] as? [[String: Any]]) ?? [] {
            let name = f["name"] as? String ?? ""
            let version = ((f["installed"] as? [[String: Any]])?.first?["version"] as? String) ?? ""
            let onRequest = ((f["installed"] as? [[String: Any]])?.last?["installed_on_request"] as? Bool) ?? true
            guard onRequest else { continue } // hide pure dependencies
            out.append(BrewPackage(kind: .formula, token: name, name: name, desc: f["desc"] as? String ?? "",
                                   homepage: f["homepage"] as? String ?? "", version: version))
        }
        for c in (json["casks"] as? [[String: Any]]) ?? [] {
            let token = c["token"] as? String ?? ""
            let name = (c["name"] as? [String])?.first ?? token
            out.append(BrewPackage(kind: .cask, token: token, name: name, desc: c["desc"] as? String ?? "",
                                   homepage: c["homepage"] as? String ?? "", version: c["installed"] as? String ?? ""))
        }
        return out.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// The installed .app of a cask, so it can be opened.
    public static func appURL(forCask token: String) -> URL? {
        let r = Shell.run("brew", ["info", "--json=v2", "--cask", token])
        guard r.ok, let data = r.out.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cask = (json["casks"] as? [[String: Any]])?.first,
              let artifacts = cask["artifacts"] as? [[String: Any]] else { return nil }
        var names: [String] = []
        for artifact in artifacts {
            for entry in (artifact["app"] as? [Any]) ?? [] {
                if let name = entry as? String { names.append(name) }
            }
        }
        let dirs = ["/Applications", expandTilde("~/Applications")]
        for name in names {
            for dir in dirs {
                let path = dir + "/" + (name as NSString).lastPathComponent
                if FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
            }
        }
        return nil
    }

    // MARK: Updates

    public struct Outdated: Hashable {
        public let key: String      // "cask:token" or "formula:token"
        public let from: String
        public let to: String
    }

    /// Refreshes Homebrew's package index (`brew update`).
    @discardableResult
    public static func refreshIndex() -> ShellResult { Shell.run("brew", ["update", "--quiet"]) }

    /// Installed packages that have a newer version.
    public static func outdated() -> [Outdated] {
        guard isInstalled else { return [] }
        let r = Shell.run("brew", ["outdated", "--json=v2"])
        guard r.ok, let data = r.out.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        func versions(_ value: Any?) -> String {
            if let list = value as? [String] { return list.joined(separator: ", ") }
            return value as? String ?? ""
        }
        var out: [Outdated] = []
        for f in (json["formulae"] as? [[String: Any]]) ?? [] {
            out.append(Outdated(key: "formula:\(f["name"] as? String ?? "")",
                                from: versions(f["installed_versions"]), to: f["current_version"] as? String ?? ""))
        }
        for c in (json["casks"] as? [[String: Any]]) ?? [] {
            out.append(Outdated(key: "cask:\(c["name"] as? String ?? "")",
                                from: versions(c["installed_versions"]), to: c["current_version"] as? String ?? ""))
        }
        return out
    }

    /// Upgrades one package, or everything when `package` is nil.
    @discardableResult
    public static func upgrade(_ package: BrewPackage?, log: @escaping (String) -> Void) -> ShellResult {
        if let failure = ensureInstalled(log: log) { return failure }
        guard let package else {
            return Privileged.withAskpass { Shell.run("brew", ["upgrade"], env: $0, onLine: log) }
        }
        return Privileged.withRequiredAskpass(package.kind == .cask,
                                              cancelled: ShellResult(status: 130, out: "", err: "Cancelled")) { env in
            let first = Shell.run("brew", ["upgrade"] + (package.kind == .cask ? ["--cask"] : []) + [package.token],
                                  env: env, onLine: log)
            // An app that was installed by hand (or by an installer) blocks `brew upgrade`:
            // "It seems there is already an App at …". Installing over it with --force takes it over.
            let text = first.combined.lowercased()
            if !first.ok, package.kind == .cask,
               text.contains("already an app") || text.contains("already exists") || text.contains("is already installed") {
                log("Retrying: replacing the existing app with --force…")
                return Shell.run("brew", ["install", "--cask", "--force", package.token], env: env, onLine: log)
            }
            return first
        }
    }

    // MARK: Actions

    /// Lets Homebrew take over an app that is already in /Applications (`--adopt`), instead of failing.
    @discardableResult
    public static func adopt(_ p: BrewPackage) -> ShellResult {
        if let failure = ensureInstalled() { return failure }
        return Privileged.withRequiredAskpass(true, cancelled: ShellResult(status: 130, out: "", err: "Cancelled")) { env in
            Shell.run("brew", ["install", "--cask", "--adopt", p.token], env: env)
        }
    }

    @discardableResult
    public static func install(_ p: BrewPackage, log: @escaping (String) -> Void) -> ShellResult {
        if let failure = ensureInstalled(log: log) { return failure }
        return Privileged.withRequiredAskpass(p.kind == .cask, cancelled: ShellResult(status: 130, out: "", err: "Cancelled")) { env in
            Shell.run("brew", ["install"] + (p.kind == .cask ? ["--cask"] : []) + [p.token], env: env, onLine: log)
        }
    }

    @discardableResult
    public static func uninstall(_ p: BrewPackage, log: @escaping (String) -> Void) -> ShellResult {
        // Apps (casks) often touch system files, so Homebrew runs `sudo` for them. There is no terminal
        // here, so give it the password the app asked for.
        Privileged.withRequiredAskpass(p.kind == .cask, cancelled: ShellResult(status: 130, out: "", err: "Cancelled")) { env in
            Shell.run("brew", ["uninstall"] + (p.kind == .cask ? ["--cask"] : []) + [p.token], env: env, onLine: log)
        }
    }

    // MARK: Brewfile

    public static func brewfile(for packages: Packages) -> String {
        var lines: [String] = ["# Generated by Ignition – do not edit, change it in the app."]
        func block(_ title: String, _ rows: [String]) {
            guard !rows.isEmpty else { return }
            lines.append("")
            lines.append("# \(title)")
            lines += rows
        }
        func row(_ kind: String, _ e: PackageEntry) -> String {
            "\(kind) \"\(e.name)\"" + (e.comment.map { " # \($0)" } ?? "")
        }
        block("Taps", packages.taps.map { "tap \"\($0)\"" })
        block("Formulae", packages.brews.map { row("brew", $0) })
        block("Casks", packages.casks.map { row("cask", $0) })
        block("Mac App Store", packages.mas.map { "mas \"\($0.name)\", id: \($0.id)" })
        block("VS Code extensions", packages.vscode.map { row("vscode", $0) })
        return lines.joined(separator: "\n") + "\n"
    }
}

public enum Mas {
    public static var isInstalled: Bool { Shell.which("mas") }

    /// Whether an Apple Account is signed in to the App Store. Read from the media-services preferences macOS keeps
    /// (the account number of the last active user, 0 or missing when nobody is signed in); never written.
    public static var signedIn: Bool {
        guard let status = CFPreferencesCopyAppValue("ICDefaultsCachedSubscriptionStatus" as CFString,
                                                     "com.apple.itunescloud" as CFString) as? [String: Any],
              let dsid = status["lastKnownActiveDSID"] as? NSNumber else { return false }
        return dsid.int64Value != 0
    }

    public static func installed() -> [MasEntry] {
        parse(Shell.run("mas", ["list"]).out)
    }

    public static func search(_ query: String) -> [MasEntry] {
        parse(Shell.run("mas", ["search", query]).out)
    }

    private static func parse(_ text: String) -> [MasEntry] {
        text.components(separatedBy: "\n").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(of: " "), let id = Int(trimmed[..<space]) else { return nil }
            var name = trimmed[trimmed.index(after: space)...].trimmingCharacters(in: .whitespaces)
            if let paren = name.lastIndex(of: "("), name.hasSuffix(")") {
                name = name[..<paren].trimmingCharacters(in: .whitespaces)
            }
            return MasEntry(id: id, name: name)
        }
    }

    /// App Store apps with a newer version: (id, from, to).
    public static func outdated() -> [(id: Int, from: String, to: String)] {
        guard isInstalled else { return [] }
        return Shell.run("mas", ["outdated"]).out.components(separatedBy: "\n").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(of: " "), let id = Int(trimmed[..<space]) else { return nil }
            var from = "", to = ""
            if let open = trimmed.lastIndex(of: "("), trimmed.hasSuffix(")") {
                let parts = trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)].components(separatedBy: "->")
                if parts.count == 2 { from = parts[0].trimmingCharacters(in: .whitespaces); to = parts[1].trimmingCharacters(in: .whitespaces) }
            }
            return (id, from, to)
        }
    }

    /// mas 7 needs root for installing and updating and calls `sudo` itself without `-A`, so it cannot ask for a
    /// password here. Run it as root ourselves: `sudo -A mas …` with the askpass helper.
    private static func sudoMas(_ script: (_ mas: String) -> String, log: @escaping (String) -> Void) -> ShellResult {
        guard let path = Shell.path(of: "mas") else { return ShellResult(status: 127, out: "", err: "mas is not installed") }
        // As root through Ignition's administrator route: macOS's own password window, or the password typed
        // into Ignition, depending on the Settings choice.
        Privileged.cancelledByUser = false
        let result = Privileged.run(script(Shell.quote(path)))
        let text = (result.err + result.out).lowercased()
        if text.contains("cancelled") || text.contains("user canceled") || text.contains("(-128)") { Privileged.cancelledByUser = true }
        for line in result.out.components(separatedBy: "\n") where !line.isEmpty { log(line) }
        return result
    }

    @discardableResult
    public static func upgrade(_ id: Int?, log: @escaping (String) -> Void) -> ShellResult {
        sudoMas({ "\($0) upgrade" + (id.map { " \($0)" } ?? "") }, log: log)
    }

    /// `install` only works for apps the Apple ID has already gotten; a free app it has never had needs `get`.
    @discardableResult
    public static func install(_ id: Int, log: @escaping (String) -> Void) -> ShellResult {
        install([id], log: log)
    }

    /// Several apps under one administrator prompt.
    @discardableResult
    public static func install(_ ids: [Int], log: @escaping (String) -> Void) -> ShellResult {
        let result = sudoMas({ mas in
            ids.map { "{ \(mas) install \($0) || \(mas) get \($0) || echo \(failedMarker)\($0); }" }.joined(separator: "; ")
        }, log: { if !$0.hasPrefix(failedMarker) { log($0) } })
        guard result.ok, !failedIDs(in: result).isEmpty else { return result }
        return ShellResult(status: 1, out: result.out, err: result.err)
    }

    static let failedMarker = "IGNITION-MAS-FAILED:"

    /// The ids an `install` run could not install (`mas list` lags behind right after an install, so its output is used).
    public static func failedIDs(in result: ShellResult) -> Set<Int> {
        Set(result.out.components(separatedBy: "\n").compactMap { line in
            line.hasPrefix(failedMarker) ? Int(line.dropFirst(failedMarker.count)) : nil
        })
    }

    /// `mas uninstall` needs administrator rights.
    @discardableResult
    public static func uninstall(_ id: Int) -> ShellResult {
        guard let path = Shell.path(of: "mas") else { return ShellResult(status: 127, out: "", err: "mas is not installed") }
        return Shell.runPrivileged("\(Shell.quote(path)) uninstall \(id)")
    }
}
