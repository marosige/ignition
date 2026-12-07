import SwiftUI
import AppKit
import IgnitionCore

// MARK: - What a package is, across Homebrew, the App Store and VS Code

/// A software page the detail area can show.
enum PackagePage: Hashable {
    case brew(BrewPackage)
    case appStore(MasEntry)
}

enum PackageRef: Hashable {
    case cask(String), formula(String), mas(Int, String), vscode(String)
    /// An extension or plugin of another tool (tool id from `ExtensionTool`, extension id).
    case plugin(String, String)
    /// An app installed from the web (not Homebrew, not the App Store), remembered by its name.
    case manual(String)
    /// A tool installed straight from a GitHub repository.
    case github(GitHubTool)

    var title: String {
        switch self {
        case .cask(let t), .formula(let t), .vscode(let t), .plugin(_, let t), .manual(let t): return t
        case .mas(_, let name): return name
        case .github(let tool): return tool.name
        }
    }

    func contains(in p: Packages) -> Bool {
        switch self {
        case .cask(let t): return p.casks.contains { $0.name == t }
        case .formula(let t): return p.brews.contains { $0.name == t }
        case .mas(let id, _): return p.mas.contains { $0.id == id }
        case .vscode(let t): return p.vscode.contains { $0.name == t }
        case .plugin(let tool, let t): return (p.extensions[tool] ?? []).contains { $0.name == t }
        case .manual(let t): return p.manual.contains { $0.name == t }
        case .github(let tool): return p.github.contains { $0.name == tool.name }
        }
    }

    func add(to p: inout Packages, comment: String?) {
        guard !contains(in: p) else { return }
        switch self {
        case .cask(let t): p.casks.append(PackageEntry(name: t, comment: comment))
        case .formula(let t): p.brews.append(PackageEntry(name: t, comment: comment))
        case .mas(let id, let name): p.mas.append(MasEntry(id: id, name: name))
        case .vscode(let t): p.vscode.append(PackageEntry(name: t, comment: comment))
        case .plugin(let tool, let t): p.extensions[tool, default: []].append(PackageEntry(name: t, comment: comment))
        case .manual(let t): p.manual.append(PackageEntry(name: t, comment: comment))
        case .github(let tool): p.github.append(tool)
        }
    }

    func remove(from p: inout Packages) {
        switch self {
        case .cask(let t): p.casks.removeAll { $0.name == t }
        case .formula(let t): p.brews.removeAll { $0.name == t }
        case .mas(let id, _): p.mas.removeAll { $0.id == id }
        case .vscode(let t): p.vscode.removeAll { $0.name == t }
        case .plugin(let tool, let t):
            p.extensions[tool]?.removeAll { $0.name == t }
            if p.extensions[tool]?.isEmpty == true { p.extensions[tool] = nil }
        case .manual(let t): p.manual.removeAll { $0.name == t }
        case .github(let tool): p.github.removeAll { $0.name == tool.name }
        }
    }
}

extension PackageRef {
    /// Tools Ignition itself needs (dockutil, mas, mysides): installed by Apply, never planned in a profile.
    var isIgnitionTool: Bool {
        switch self {
        case .cask(let t): return Packages.ignitionTools.casks.contains { $0.name == t }
        case .formula(let t): return Packages.ignitionTools.brews.contains { $0.name == t }
        default: return false
        }
    }
}

extension PackageRef {
    var isAppStore: Bool { if case .mas = self { return true } else { return false } }
}

extension PackageRef {
    /// Stable key for update/working state (matches BrewPackage.id for Homebrew items).
    var key: String {
        switch self {
        case .cask(let t): return "cask:\(t)"
        case .formula(let t): return "formula:\(t)"
        case .mas(let id, _): return "mas:\(id)"
        case .vscode(let t): return "vscode:\(t)"
        case .plugin(let tool, let t): return "plugin:\(tool):\(t)"
        case .manual(let t): return "manual:\(t)"
        case .github(let tool): return "github:\(tool.name)"
        }
    }
}

/// Homebrew cask versions can carry build ids after a comma ("6.1,1791918634,98465…"): show the version.
func shortVersion(_ version: String) -> String {
    version.components(separatedBy: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? version
}

struct UpdateInfo: Hashable {
    let from: String
    let to: String
}

extension BrewPackage {
    var ref: PackageRef { kind == .cask ? .cask(token) : .formula(token) }
}

// MARK: - Store

@MainActor
final class BrewStore: ObservableObject {
    @Published var catalog: [BrewPackage] = []
    /// Bumped whenever something the Installed list is built from changes, so the list is rebuilt only then.
    private(set) var dataVersion = 0
    @Published var installed: [BrewPackage] = [] { didSet { dataVersion &+= 1 } }
    @Published var masInstalled: Set<Int> = []
    @Published var masEntries: [MasEntry] = [] { didSet { dataVersion &+= 1 } }
    @Published var vscodeInstalled: Set<String> = []
    /// The `code` command (or the app) exists on this Mac.
    @Published var vscodeAvailable = false
    /// Apps in the Applications folder that neither Homebrew nor the App Store manages.
    @Published var otherApps: [OtherApp] = [] { didSet { dataVersion &+= 1 } }
    /// Of those, the ones Homebrew has a cask for (by app name).
    @Published var otherMatches: [String: BrewPackage] = [:] {
        didSet {
            dataVersion &+= 1
            rowVersion &+= 1
            var byCask: [String: [String]] = [:]
            for (app, cask) in otherMatches { byCask[cask.token, default: []].append(app) }
            webAppsByCask = byCask.mapValues { $0.sorted() }
        }
    }
    /// Bumped when something a software row shows besides the list itself changes (working, updates…), so the list
    /// redraws its rows only then.
    private(set) var rowVersion = 0
    /// The other way round: cask token to the apps from the web it has.
    private(set) var webAppsByCask: [String: [String]] = [:]
    /// Names and descriptions saved with the profiles (see `SoftwareInfoStore`).
    @Published var savedInfo: [String: SoftwareInfo] = [:] { didSet { dataVersion &+= 1 } }
    private var infoTask: Task<Void, Never>?
    private var snapshotTask: Task<Void, Never>?

    /// Starts with what this Mac had last time, so the lists show at once; they are read again in the background.
    init() {
        guard let snapshot = SoftwareSnapshot.load() else { return }
        installed = snapshot.installed.map(\.package)
        masEntries = snapshot.mas
        masInstalled = Set(snapshot.mas.map(\.id))
        masDescriptions = snapshot.masDescriptions
        otherApps = snapshot.otherApps.map { OtherApp(name: $0.name, path: $0.path) }
        otherMatches = snapshot.otherMatches.mapValues(\.package)
        var byCask: [String: [String]] = [:]
        for (app, cask) in otherMatches { byCask[cask.token, default: []].append(app) }
        webAppsByCask = byCask.mapValues { $0.sorted() }
    }

    /// Keeps what was just read from this Mac for the next launch (written in the background, a moment later).
    private func saveSnapshot() {
        snapshotTask?.cancel()
        snapshotTask = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            let snapshot = SoftwareSnapshot(
                installed: installed.map(SoftwareSnapshot.Package.init), mas: masEntries, masDescriptions: masDescriptions,
                otherApps: otherApps.map { .init(name: $0.name, path: $0.path) },
                otherMatches: otherMatches.mapValues(SoftwareSnapshot.Package.init))
            await Task.detached(priority: .utility) { snapshot.save() }.value
        }
    }

    /// Reads the names and descriptions saved with the profiles (another Mac may have added some).
    func reloadSavedInfo() async {
        let info = await Task.detached(priority: .utility) { SoftwareInfoStore.load() }.value
        if info != savedInfo { savedInfo = info }
    }

    /// Saves the names and descriptions of what the profiles list, a moment after the lists settle.
    func saveSoftwareInfo(state: AppState) {
        infoTask?.cancel()
        infoTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, !state.profiles.isEmpty, !state.someUnreadable else { return }
            let catalog = self.catalog, installed = self.installed, mas = masEntries, descriptions = masDescriptions
            let profiles = Array(state.profiles.values), saved = savedInfo
            let info = await Task.detached(priority: .utility) { () -> [String: SoftwareInfo] in
                var byID: [String: BrewPackage] = [:]
                for p in catalog { byID[p.id] = p }
                for p in installed where byID[p.id] == nil { byID[p.id] = p }
                let masNames = Dictionary(mas.map { ("mas:\($0.id)", $0.name) }, uniquingKeysWith: { a, _ in a })
                let merged = SoftwareInfoStore.merged(saved: saved, profiles: profiles) { key in
                    if let p = byID[key] { return SoftwareInfo(name: p.name, desc: p.desc) }
                    if key.hasPrefix("mas:"), let id = Int(key.dropFirst(4)), let name = masNames[key] ?? saved[key]?.name {
                        return SoftwareInfo(name: name, desc: descriptions[id] ?? "")
                    }
                    return nil
                }
                SoftwareInfoStore.save(merged)
                return merged
            }.value
            guard !Task.isCancelled else { return }
            if info != savedInfo { savedInfo = info }
        }
    }
    /// Installed extensions per tool id, lowercased (only tools that can say).
    @Published var pluginsInstalled: [String: Set<String>] = [:]
    /// Their names, per tool id: id (lowercased) to name (JetBrains plugins have one besides the id).
    @Published var pluginTitles: [String: [String: String]] = [:]
    /// Tools (by id) that are on this Mac.
    @Published var toolsInstalled: Set<String> = []
    @Published var loading = false
    /// This Mac was looked at once since launch: until then the software lists show placeholders, not "nothing".
    @Published var hasLooked = false
    @Published var loadError: String?
    @Published var logs: [String: [String]] = [:]
    @Published var working: Set<String> = [] { didSet { rowVersion &+= 1 } }
    @Published var updates: [String: UpdateInfo] = [:] { didSet { rowVersion &+= 1 } }
    @Published var checkingUpdates = false
    /// The item(s) being updated right now (during "Update All": the one brew is on).
    @Published var updatingNow: Set<String> = [] { didSet { rowVersion &+= 1 } }
    /// What was just updated: item key to the version it now has (shown until the next update run).
    @Published var updatedTo: [String: String] = [:] { didSet { rowVersion &+= 1 } }
    /// App Store descriptions (id to first lines), fetched on demand for the Installed list.
    @Published var masDescriptions: [Int: String] = [:] { didSet { dataVersion &+= 1 } }
    /// When the software lists were last read from this Mac.
    private var lastRefresh: Date?
    /// Counts uninstalls of GitHub tools, so their page looks again.
    @Published var githubRemovals = 0
    /// The look at the Mac that is running, and whether another one was asked for meanwhile.
    private var refreshTask: Task<Void, Never>?
    private var refreshAgain = false
    private var masDescriptionRequested = Set<Int>()

    func loadMasDescription(_ id: Int) async {
        guard masDescriptionRequested.insert(id).inserted else { return }
        // Saved with the profiles already: no need to ask the App Store.
        if let saved = savedInfo["mas:\(id)"]?.desc, !saved.isEmpty { return }
        guard let text = await AppStoreCatalog.lookup(id: id)?.description else { return }
        masDescriptions[id] = text.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var lastUpgradeKey: String?
    @Published var lastUpdateCheck: Date?
    /// Why the last update failed (shown in an alert on the Installed page).
    @Published var updateError: String?
    /// Items whose update failed: key to the log, shown as a red pill that opens it (to copy and pass on).
    @Published var updateFailures: [String: String] = [:] { didSet { rowVersion &+= 1 } }

    var installedIDs: Set<String> { Set(installed.map(\.id)) }

    func loadCatalog(force: Bool = false) async {
        guard catalog.isEmpty || force else { return }
        loading = true
        defer { loading = false }
        // The kept copy is used whatever its age; an old one is replaced in the background.
        do { catalog = try await Brew.loadCatalog(forceRefresh: force, maxAge: .infinity); loadError = nil }
        catch { loadError = error.localizedDescription }
        updateOtherMatches()
        if !force, (Brew.catalogAge() ?? 0) > 86_400 {
            Task { [weak self] in
                guard let fresh = try? await Brew.loadCatalog(forceRefresh: true), let self else { return }
                if fresh != self.catalog { self.catalog = fresh; self.updateOtherMatches() }
            }
        }
    }

    /// Only what changed is stored: an unchanged list does not touch the screen, a changed one lets the rows that
    /// differ come and go instead of reloading everything.
    func refreshInstalled() async {
        let fresh = await Task.detached { Brew.installed() }.value
        if fresh != installed { installed = fresh }
    }

    /// Shows what is cached right away and looks at the Mac in the background, unless that was done a moment ago.
    func refreshIfStale(maxAge: TimeInterval = 30) async {
        if let last = lastRefresh, Date().timeIntervalSince(last) < maxAge { return }
        await refreshEverything()
    }

    /// Also looks at the App Store and VS Code (slower, used by the profile software page). A call while one is
    /// running waits for it and has it look once more, so what an install or update just changed is always seen.
    func refreshEverything() async {
        if let running = refreshTask {
            refreshAgain = true
            await running.value
            return
        }
        let task = Task {
            repeat {
                refreshAgain = false
                await readEverything()
            } while refreshAgain
            lastRefresh = Date()
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    private func readEverything() async {
        await reloadSavedInfo()
        await refreshInstalled()
        let result = await Task.detached { () -> ([MasEntry], Set<String>) in
            let mas = Mas.isInstalled ? Mas.installed() : []
            let code = Shell.which("code")
                ? Set(Shell.run("code", ["--list-extensions"]).out.lowercased().components(separatedBy: "\n"))
                : []
            return (mas, code)
        }.value
        if masEntries != result.0 { masEntries = result.0 }
        let masIDs = Set(result.0.map(\.id))
        if masInstalled != masIDs { masInstalled = masIDs }
        let code = result.1.filter { !$0.isEmpty }
        if vscodeInstalled != code { vscodeInstalled = code }
        let codeAvailable = Shell.which("code") || FileManager.default.fileExists(atPath: "/Applications/Visual Studio Code.app")
        if vscodeAvailable != codeAvailable { vscodeAvailable = codeAvailable }
        // Apps from other sources before the extension tools: the Apps & Tools list waits for them, not for those.
        await refreshOtherApps()
        if !hasLooked { hasLooked = true }
        saveSnapshot()
        let tools = await Task.detached { () -> ([String], [String: [String: String]]) in
            var present: [String] = []
            var lists: [String: [String: String]] = [:]
            for tool in ExtensionTool.all where tool.isInstalled {
                present.append(tool.id)
                if tool.id != "vscode", let list = tool.listInstalledWithNames() { lists[tool.id] = list }
            }
            return (present, lists)
        }.value
        if toolsInstalled != Set(tools.0) { toolsInstalled = Set(tools.0) }
        let plugins = tools.1.mapValues { Set($0.keys) }
        if pluginsInstalled != plugins { pluginsInstalled = plugins }
        if pluginTitles != tools.1 { pluginTitles = tools.1 }
    }

    func isInstalled(_ ref: PackageRef) -> Bool {
        switch ref {
        case .cask(let t): return installedIDs.contains("cask:\(t)")
        case .formula(let t): return installedIDs.contains("formula:\(t)")
        case .mas(let id, _): return masInstalled.contains(id)
        case .vscode(let t): return vscodeInstalled.contains(t.lowercased())
        case .plugin(let tool, let t): return pluginsInstalled[tool]?.contains(t.lowercased()) ?? false
        case .manual(let t): return AppIconIndex.path(for: [t]) != nil
        case .github(let tool): return GitHubInstaller.standard.installedPath(tool) != nil
        }
    }

    // MARK: Updates

    func update(for ref: PackageRef) -> UpdateInfo? { updates[ref.key] }

    /// Asks Homebrew and the App Store what has a newer version. `refresh` updates Homebrew's index first.
    func checkUpdates(refresh: Bool, maxAge: TimeInterval = 0) async {
        if let last = lastUpdateCheck, maxAge > 0, Date().timeIntervalSince(last) < maxAge { return }
        checkingUpdates = true
        defer { checkingUpdates = false }
        let found = await Task.detached { () -> [String: UpdateInfo] in
            if refresh { Brew.refreshIndex() }
            var out: [String: UpdateInfo] = [:]
            for o in Brew.outdated() { out[o.key] = UpdateInfo(from: o.from, to: o.to) }
            for m in Mas.outdated() { out["mas:\(m.id)"] = UpdateInfo(from: m.from, to: m.to) }
            return out
        }.value
        // Pure dependencies (libraries pulled in by other tools) are hidden from the Installed list, so they
        // are not counted either: otherwise "1 update" would point at nothing you can see. `brew upgrade`
        // still brings them along.
        var next = found
        if !installed.isEmpty {
            let shown = Set(installed.map { $0.ref.key } + masEntries.map { "mas:\($0.id)" })
            next = found.filter { shown.contains($0.key) }
        }
        if next != updates { updates = next }
        lastUpdateCheck = Date()
    }

    /// Updates one item, or everything (`ref` nil).
    func upgrade(_ ref: PackageRef?, brew: BrewPackage?) async {
        let key = ref?.key ?? "all"
        working.insert(key)
        logs[key] = []
        let before = updates
        var failedLog: String?
        if let ref { updateFailures[ref.key] = nil } else { updateFailures = [:] }
        lastUpgradeKey = nil
        if let ref { updatingNow = [ref.key]; updatedTo[ref.key] = nil } else { updatingNow = []; updatedTo = [:] }
        let ok = await Task.detached { [weak self] () -> Bool in
            let log: (String) -> Void = { line in
                Task { @MainActor in
                    self?.logs[key, default: []].append(line)
                    if key == "all" { self?.noteProgress(line) }
                }
            }
            guard let ref else {
                let a = Brew.upgrade(nil, log: log).ok
                let b = Mas.isInstalled ? Mas.upgrade(nil, log: log).ok : true
                return a && b
            }
            switch ref {
            case .cask, .formula: return Brew.upgrade(brew, log: log).ok
            case .mas(let id, _): return Mas.upgrade(id, log: log).ok
            case .vscode, .plugin, .manual, .github: return true
            }
        }.value
        working.remove(key)
        updatingNow = []
        if !ok {
            let tail = (logs[key] ?? []).suffix(12).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if Privileged.cancelledByUser || tail.contains("no password was provided") {
                // The user said no to the password: nothing went wrong, so no error dialog.
                logs[key, default: []].append("Cancelled: no password, nothing was changed.")
            } else {
                logs[key, default: []].append("✗ the update did not finish")
                failedLog = (logs[key] ?? []).joined(separator: "\n")
            }
        }
        await refreshEverything()
        await checkUpdates(refresh: false)
        if let failedLog {
            // One item: its own pill. Everything: the items that are still outdated share the log.
            if let ref { updateFailures[ref.key] = failedLog } else { for key in updates.keys { updateFailures[key] = failedLog } }
        }
        // Whatever was outdated before and is not any more got its update.
        for (itemKey, info) in before where updates[itemKey] == nil { updatedTo[itemKey] = info.to }
    }

    /// Updates just these items, one after the other (used when the list is filtered).
    func upgrade(items: [(ref: PackageRef, brew: BrewPackage?)]) async {
        working.insert("all")
        logs["all"] = []
        updatedTo = [:]
        lastUpgradeKey = nil
        for item in items {
            let key = item.ref.key
            updateFailures[key] = nil
            updatingNow = [key]
            let ok = await Task.detached { [weak self] () -> Bool in
                let log: (String) -> Void = { line in Task { @MainActor in self?.logs["all", default: []].append(line) } }
                switch item.ref {
                case .cask, .formula: return Brew.upgrade(item.brew, log: log).ok
                case .mas(let id, _): return Mas.upgrade(id, log: log).ok
                case .vscode, .plugin, .manual, .github: return true
                }
            }.value
            if ok, let info = updates[key] {
                updatedTo[key] = info.to
                updates[key] = nil
            } else if !ok {
                let tail = (logs["all"] ?? []).suffix(12).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if Privileged.cancelledByUser || tail.contains("no password was provided") {
                    logs["all", default: []].append("Cancelled: no password, \(item.ref.title) was not changed.")
                } else {
                    logs["all", default: []].append("✗ \(item.ref.title) did not update")
                    updateFailures[key] = (logs["all"] ?? []).joined(separator: "\n")
                }
            }
        }
        working.remove("all")
        updatingNow = []
        await refreshEverything()
        await checkUpdates(refresh: false)
    }

    /// Reads brew's / mas's output during "Update All" to know which item is being updated, and
    /// marks the one before it as done.
    private func noteProgress(_ line: String) {
        var current: String?
        if let range = line.range(of: "==> Upgrading ") {
            var token = String(line[range.upperBound...]).components(separatedBy: " ").first ?? ""
            if token == "Cask", let next = String(line[range.upperBound...]).components(separatedBy: " ").dropFirst().first { token = next }
            if !token.isEmpty, Int(token) == nil {
                current = ["cask:\(token)", "formula:\(token)"].first { updates[$0] != nil }
            }
        }
        if current == nil, line.localizedCaseInsensitiveContains("upgrad") {
            // mas: the app's name appears in the line.
            current = masEntries.first { line.localizedCaseInsensitiveContains($0.name) && updates["mas:\($0.id)"] != nil }
                .map { "mas:\($0.id)" }
        }
        guard let current, current != lastUpgradeKey else { return }
        if let last = lastUpgradeKey, let info = updates[last] {
            updatedTo[last] = info.to
            updates[last] = nil
        }
        lastUpgradeKey = current
        updatingNow = [current]
    }

    // MARK: Install / uninstall (this Mac)

    /// Installs here. If `profile` is given the package is also added to it.
    func install(_ p: BrewPackage, addTo profile: String?, state: AppState) async {
        working.insert(p.id); logs[p.id] = []
        let id = p.id
        let result = await Task.detached { [weak self] in
            Brew.install(p) { line in Task { @MainActor in self?.logs[id, default: []].append(line) } }
        }.value
        working.remove(p.id)
        if !result.ok { logs[id, default: []].append("✗ " + result.combined) }
        await refreshInstalled()
        if result.ok, let profile { add(p.ref, comment: p.desc, to: profile, state: state) }
    }

    /// Installs an App Store app here and refreshes what is known to be installed.
    func installFromAppStore(_ entry: MasEntry) async -> ShellResult {
        let key = PackageRef.mas(entry.id, entry.name).key
        working.insert(key)
        let id = entry.id
        let result = await Task.detached { Mas.install(id) { _ in } }.value
        working.remove(key)
        await refreshEverything()
        return result
    }

    /// Uninstalls from this Mac; `removeFrom` lists profiles that should forget it too.
    func uninstall(_ p: BrewPackage, removeFrom: [String], state: AppState) async {
        working.insert(p.id); logs[p.id] = []
        let id = p.id
        let result = await Task.detached { [weak self] in
            Brew.uninstall(p) { line in Task { @MainActor in self?.logs[id, default: []].append(line) } }
        }.value
        working.remove(p.id)
        if !result.ok { logs[id, default: []].append("✗ " + result.combined) }
        await refreshInstalled()
        if result.ok { for name in removeFrom { remove(p.ref, from: name, state: state) } }
    }

    /// Uninstalls anything Ignition manages from this Mac; `removeFrom` profiles forget it too.
    func uninstall(_ ref: PackageRef, removeFrom: [String], state: AppState) async {
        // An app from the web: look up where it is now (on the main actor), then move it to the Trash.
        let manualPath: String? = {
            if case .manual(let name) = ref { return AppIconIndex.path(for: [name]) } else { return nil }
        }()
        let result = await Task.detached { () -> ShellResult in
            switch ref {
            case .cask(let t): return Brew.uninstall(BrewPackage(kind: .cask, token: t)) { _ in }
            case .formula(let t): return Brew.uninstall(BrewPackage(kind: .formula, token: t)) { _ in }
            case .mas(let id, _): return Mas.uninstall(id)
            case .vscode(let t): return Shell.run("code", ["--uninstall-extension", t])
            case .plugin(let tool, let t):
                return ExtensionTool.tool(tool)?.uninstall(t) ?? ShellResult(status: 1, out: "", err: "Remove it inside the app.")
            case .manual:
                guard let manualPath else { return ShellResult(status: 1, out: "", err: "The app was not found in Applications.") }
                return trashApp(at: manualPath)
            case .github(let tool):
                do { try GitHubInstaller.standard.uninstall(tool); return ShellResult(status: 0, out: "", err: "") }
                catch { return ShellResult(status: 1, out: "", err: error.localizedDescription) }
            }
        }.value
        await refreshEverything()
        if case .github = ref { githubRemovals += 1 }
        if result.ok { for name in removeFrom { remove(ref, from: name, state: state) } }
        else { state.errorMessage = Self.uninstallFailure(ref, result) }
    }

    /// What went wrong, in words a person can act on.
    private static func uninstallFailure(_ ref: PackageRef, _ result: ShellResult) -> String {
        let text = result.combined.trimmingCharacters(in: .whitespacesAndNewlines)
        var message = "Could not uninstall \(ref.title)."
        if text == "Cancelled" { return "Uninstall of \(ref.title) was cancelled (no password entered)." }
        if text.lowercased().contains("not permitted") || text.lowercased().contains("permission") {
            message += " macOS blocked it: open System Settings → Privacy & Security → App Management (or Full Disk Access), switch on Ignition, then quit and reopen Ignition and try again."
        }
        if !text.isEmpty { message += "\n\n" + String(text.suffix(600)) }
        return message
    }

    // MARK: Profiles

    /// The same app in both its forms: an app installed from the web here and the Homebrew cask that has it are
    /// one app for the profiles, whichever of the two a profile lists.
    func aliases(of ref: PackageRef) -> [PackageRef] {
        switch ref {
        case .manual(let name):
            if let cask = otherMatches[name] { return [ref, cask.ref] }
        case .cask(let token):
            return [ref] + (webAppsByCask[token] ?? []).map { PackageRef.manual($0) }
        default: break
        }
        return [ref]
    }

    /// Installed here from the web, though a profile lists it as this Homebrew cask: the app's name, else nil.
    func webInstall(ofCask token: String) -> String? {
        guard !installedIDs.contains("cask:\(token)") else { return nil }
        return webAppsByCask[token]?.first
    }

    /// Profiles that list the package (in either form): the ones on this Mac first, then the rest.
    func profiles(containing ref: PackageRef, state: AppState) -> [String] {
        let forms = aliases(of: ref), listing = state.membership.listing
        if forms.count == 1 { return listing[ref.key] ?? [] }
        let found = Set(forms.flatMap { listing[$0.key] ?? [] })
        return state.membershipOrder.filter(found.contains)
    }

    /// Saved in a profile this Mac follows.
    func isSaved(_ ref: PackageRef, state: AppState) -> Bool {
        profiles(containing: ref, state: state).contains(where: state.layers.contains)
    }

    /// Listed by some profile, used on this Mac or not.
    func isInAnyProfile(_ ref: PackageRef, state: AppState) -> Bool {
        !profiles(containing: ref, state: state).isEmpty
    }

    /// Profiles (on this Mac or not) that ignore the package.
    func ignoringProfiles(_ ref: PackageRef, state: AppState) -> [String] {
        let forms = aliases(of: ref), ignoring = state.membership.ignoring
        if forms.count == 1 { return ignoring[ref.key] ?? [] }
        let found = Set(forms.flatMap { ignoring[$0.key] ?? [] })
        return state.membershipOrder.filter(found.contains)
    }

    /// Ignored by a profile this Mac follows: it is no "not in a profile" case here.
    func isIgnored(_ ref: PackageRef, state: AppState) -> Bool {
        ignoringProfiles(ref, state: state).contains(where: state.layers.contains)
    }

    /// Installed here, and neither listed by a profile nor ignored by one of the profiles on this Mac.
    func isUnassigned(_ ref: PackageRef, state: AppState) -> Bool {
        !ref.isIgnitionTool && !isInAnyProfile(ref, state: state) && !isIgnored(ref, state: state)
    }

    func setIgnored(_ ref: PackageRef, _ on: Bool, in name: String, state: AppState) {
        guard var profile = state.profiles[name] else { return }
        let keys = Set(aliases(of: ref).map(\.key))
        profile.packages.ignored.removeAll { keys.contains($0.key) }
        if on {
            // Included or ignored, never both: ignoring takes it out of the profile.
            for form in aliases(of: ref) { form.remove(from: &profile.packages) }
            profile.packages.ignored.append(IgnoredItem(key: ref.key, title: ref.title))
            profile.packages.ignored.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
        state.profiles[name] = profile
        state.persist(name)
    }

    /// Adds many items to a profile with one write. Apps from the web that Homebrew has go in as Homebrew apps.
    func saveAll(_ refs: [PackageRef], to name: String, state: AppState) async {
        await loadCatalog()
        updateOtherMatches()
        guard var profile = state.profiles[name] else { return }
        for ref in refs where !ref.isIgnitionTool {
            var target = ref
            var comment: String?
            if case .manual(let app) = ref, let cask = otherMatches[app] { target = cask.ref; comment = cask.desc }
            if case .cask(let t) = ref { comment = installed.first { $0.token == t }?.desc }
            if case .formula(let t) = ref { comment = installed.first { $0.token == t }?.desc }
            let forms = aliases(of: ref) + aliases(of: target)
            profile.packages.ignored.removeAll { item in forms.contains { $0.key == item.key } }
            if !forms.contains(where: { $0.contains(in: profile.packages) }) {
                target.add(to: &profile.packages, comment: (comment?.isEmpty ?? true) ? nil : comment)
            }
        }
        state.profiles[name] = profile
        state.persist(name)
    }

    func add(_ ref: PackageRef, comment: String? = nil, to name: String, state: AppState) {
        guard var profile = state.profiles[name] else { return }
        let forms = aliases(of: ref)
        profile.packages.ignored.removeAll { item in forms.contains { $0.key == item.key } }
        // Listed already in its other form (from the web or Homebrew): one entry is enough.
        if !forms.contains(where: { $0.contains(in: profile.packages) }) {
            ref.add(to: &profile.packages, comment: (comment?.isEmpty ?? true) ? nil : comment)
        }
        state.profiles[name] = profile
        state.persist(name)
    }

    func remove(_ ref: PackageRef, from name: String, state: AppState) {
        guard var profile = state.profiles[name] else { return }
        for form in aliases(of: ref) { form.remove(from: &profile.packages) }
        state.profiles[name] = profile
        state.persist(name)
    }
}

// MARK: - Profile pills for a package

/// Which profiles want this package. Click a pill to remove it from that profile, + to add it to another.
struct PackagePills: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: BrewStore
    let ref: PackageRef
    var comment: String?
    var editable = true
    @State private var toolInfo = false
    @Environment(\.listHold) private var hold

    var body: some View {
        let _ = Bench.count("PackagePills")
        if ref.isIgnitionTool {
            Button { toolInfo = true } label: {
                HStack(spacing: 3) {
                    Image(systemName: "flame.fill")
                    Text("Ignition")
                }
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.orange.opacity(0.18), in: .capsule)
                .foregroundStyle(.orange)
            }
            .buttonStyle(.plain)
            .help("Why is this here?")
            .popover(isPresented: $toolInfo, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("A tool Ignition depends on").font(.headline)
                    Text("Ignition needs \(ref.title) to do its work, so it installs it by itself when needed. It does not have to be in a profile.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(16).frame(width: 280)
            }
        } else {
            planPills
        }
    }

    @ViewBuilder
    private var planPills: some View {
        let have = store.profiles(containing: ref, state: state)
        // Profiles that build on one that already has the package get it from there.
        let missing = state.profileNames.filter { name in
            !have.contains(name) && !state.resolve([name]).contains(where: have.contains)
        }
        let ignoring = store.ignoringProfiles(ref, state: state)
        // A profile can ignore what it does not list; one that lists it has no reason to.
        let ignoreTargets = state.profileNames.filter { !have.contains($0) && !ignoring.contains($0) }
        HStack(spacing: 5) {
            // Included and ignored together, each with icon and name while they fit in about 300 points, else the
            // icon (or first letter). Decided from the names, not by laying the pills out several times: rows are
            // drawn often and there are many of them.
            pills(have, ignoring: ignoring, names: namesFit(have + ignoring))
            if editable {
                AddPill(targets: missing, ignoreTargets: ignoreTargets, highlight: have.isEmpty && ignoring.isEmpty,
                        help: have.isEmpty ? "Not in any profile – add it to one" : "Add to another profile",
                        add: { name in hold?.touched(); store.add(ref, comment: comment, to: name, state: state) },
                        ignore: { name in hold?.touched(); store.setIgnored(ref, true, in: name, state: state) })
            }
        }
        // The pills get their room before the description does.
        .layoutPriority(1)
    }

    /// Whether pills with icon and name fit in about 300 points (caption2 semibold: ~6.5 points a letter, plus
    /// the icon, eye and padding).
    private func namesFit(_ profiles: [String]) -> Bool {
        let width = profiles.reduce(0.0) { sum, name in sum + 30 + min(120, Double(state.title(of: name).count) * 6.5) + 5 }
        return width <= 300
    }

    @ViewBuilder
    private func pills(_ have: [String], ignoring: [String], names: Bool) -> some View {
        ForEach(have, id: \.self) { name in
            if editable {
                PackagePill(ref: ref, profile: name, showName: names, comment: comment)
            } else {
                ProfileChip(name: name, dimmed: !state.layers.contains(name), showName: names)
            }
        }
        ForEach(ignoring, id: \.self) { name in
            if editable { IgnoredPill(ref: ref, profile: name, showName: names, comment: comment) }
            else { IgnoredChip(profile: name, showName: names) }
        }
    }
}

/// A profile that knows this software and does not want it: its chip, dimmed, with a crossed-out eye.
struct IgnoredChip: View {
    @EnvironmentObject var state: AppState
    let profile: String
    var showName = false

    var body: some View {
        IgnoredFace(look: state.look(of: profile), simple: state.simpleMode, showName: showName)
            .help("Ignored in \(state.title(of: profile))")
    }
}

/// Click to change which profiles include or ignore the software.
struct IgnoredPill: View {
    @EnvironmentObject var state: AppState
    let ref: PackageRef
    let profile: String
    var showName = false
    var comment: String?
    @State private var open = false
    @Environment(\.listHold) private var hold

    var body: some View {
        Button { hold?.touched(); open = true } label: { IgnoredChip(profile: profile, showName: showName) }
            .buttonStyle(.plain)
            .popover(isPresented: $open, arrowEdge: .bottom) { ProfileSwitchesPopover(ref: ref, comment: comment, onApply: { hold?.touched() }) }
            .onChange(of: open) { _, isOpen in hold.map { $0.open = max(0, $0.open + (isOpen ? 1 : -1)) } }
            .onDisappear { if open, let hold { hold.open = max(0, hold.open - 1) } }
    }
}

/// A profile that includes the software: click to move it, ignore it or take it out, profile by profile.
struct PackagePill: View {
    @EnvironmentObject var state: AppState
    let ref: PackageRef
    let profile: String
    var showName = false
    var comment: String?
    @State private var open = false
    @Environment(\.listHold) private var hold

    var body: some View {
        Button { hold?.touched(); open = true } label: {
            ProfileChip(name: profile, dimmed: !state.layers.contains(profile), showName: showName)
        }
        .buttonStyle(.plain)
        .help(state.simpleMode ? "Saved in your setup – click to change" : "In the \(state.title(of: profile)) profile – click to move, ignore or remove")
        .popover(isPresented: $open, arrowEdge: .bottom) { ProfileSwitchesPopover(ref: ref, comment: comment, onApply: { hold?.touched() }) }
            .onChange(of: open) { _, isOpen in hold.map { $0.open = max(0, $0.open + (isOpen ? 1 : -1)) } }
            .onDisappear { if open, let hold { hold.open = max(0, hold.open - 1) } }
    }
}

// MARK: - Uninstall button for lists

/// Trash button with the same question everywhere: remove from this Mac, and from the profiles?
struct UninstallButton: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: BrewStore
    let ref: PackageRef
    var assumeInstalled = false
    @State private var confirm = false

    var body: some View {
        let installed = (assumeInstalled || store.isInstalled(ref)) && !ref.isIgnitionTool
        let activeHave = store.profiles(containing: ref, state: state).filter { state.layers.contains($0) }
        if installed {
            Button { confirm = true } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Uninstall from this Mac")
                .confirmationDialog("Uninstall \(ref.title) from this Mac?", isPresented: $confirm) {
                    if activeHave.isEmpty {
                        Button("Uninstall", role: .destructive) {
                            Task { await store.uninstall(ref, removeFrom: [], state: state) }
                        }
                    } else {
                        Button("Uninstall and remove from \(activeHave.map(state.title(of:)).joined(separator: ", "))", role: .destructive) {
                            Task { await store.uninstall(ref, removeFrom: activeHave, state: state) }
                        }
                        Button(state.simpleMode ? "Uninstall, keep it saved" : "Uninstall, keep in profiles", role: .destructive) {
                            Task { await store.uninstall(ref, removeFrom: [], state: state) }
                        }
                    }
                } message: {
                    Text(activeHave.isEmpty ? (state.simpleMode ? "It is not saved in your setup." : "It is not in any profile on this Mac.")
                         : (state.simpleMode ? "If it stays saved, the next Apply installs it again." : "If it stays in a profile, the next Apply installs it again."))
                }
        }
    }
}

// MARK: - Discover

struct BrewDiscoverView: View {
    @EnvironmentObject var store: BrewStore
    @EnvironmentObject var state: AppState
    @EnvironmentObject var memory: DiscoverMemory
    @FocusState private var centerFocused: Bool
    @State private var centerText = ""
    @FocusState private var toolbarFocused: Bool

    /// Always both sources: Homebrew apps and tools, and the App Store.
    private var results: [BrewPackage] { Brew.search(memory.query, in: store.catalog, kinds: [.cask, .formula]) }
    private var showsStore: Bool { true }

    var body: some View {
        Group {
            if memory.query.isEmpty {
                startScreen
            } else if store.loading && store.catalog.isEmpty {
                SkeletonList(rows: 8)
            } else if results.isEmpty && (!showsStore || memory.storeResults.isEmpty) {
                ContentUnavailableView.search(text: memory.query)
            } else {
                Form {
                    if !results.isEmpty {
                        Section("Homebrew") {
                            ForEach(results) { p in
                                Button { state.path.append(.brew(p)) } label: {
                                    PackageRow(package: p, installed: store.installedIDs.contains(p.id))
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if showsStore, !memory.storeResults.isEmpty, memory.searchedStore == memory.query {
                        Section("Mac App Store") {
                            ForEach(memory.storeResults) { m in
                                HStack(spacing: 12) {
                                    SourceBadge(source: .appStore, names: [m.name])
                                    Button { state.path.append(.appStore(m)) } label: {
                                        Text(m.name).font(.headline).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    Spacer()
                                    PackagePills(ref: .mas(m.id, m.name))
                                    if store.masInstalled.contains(m.id) {
                                        // Installed: nothing to say, the uninstall button is enough.
                                    } else if store.working.contains(PackageRef.mas(m.id, m.name).key) {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Button("Get") {
                                            Task {
                                                let result = await store.installFromAppStore(m)
                                                if !result.ok {
                                                    state.errorMessage = result.combined.isEmpty ? "Could not install \(m.name)." : result.combined
                                                }
                                            }
                                        }
                                        .buttonStyle(.glassProminent)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
                .formStyle(.grouped)
            }
        }
        .navigationTitle("Install")
        .rememberScroll("discover")
        .searchable(text: $memory.query, placement: .toolbar, prompt: "Search apps and tools")
        .searchFocused($toolbarFocused)
        .onSubmit(of: .search) { searchStore() }
        // The App Store is searched as you type, a moment after you stop.
        .task(id: memory.query) {
            guard memory.query.count > 1 else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            searchStore()
        }

        .task {
            await store.loadCatalog()
            await store.refreshEverything()
        }
    }

    /// Before anything is typed: a search field in the middle as well as the one in the toolbar.
    private var startScreen: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text("Search Homebrew and the App Store").font(.title2.weight(.semibold))
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                // The big field searches when you press return, so typing never jumps elsewhere.
                TextField("", text: $centerText, prompt: Text("Search apps and tools"))
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($centerFocused)
                    .onSubmit {
                        let text = centerText.trimmingCharacters(in: .whitespaces)
                        guard !text.isEmpty else { return }
                        memory.query = text
                        searchStore()
                    }
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .frame(maxWidth: 440)
            .glassEffect(.regular, in: .capsule)
            Text("Try “firefox”, “raycast” or “ripgrep”.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { centerText = ""; centerFocused = true }
    }

    private func searchStore() {
        let q = memory.query
        guard showsStore, Mas.isInstalled, !q.isEmpty else { return }
        Task {
            memory.storeResults = await Task.detached { Mas.search(q) }.value
            memory.searchedStore = q
        }
    }
}

struct PackageRow: View {
    @EnvironmentObject var store: BrewStore
    @EnvironmentObject var state: AppState
    let package: BrewPackage
    let installed: Bool

    var body: some View {
        HStack(spacing: 12) {
            SourceBadge(source: package.kind == .cask ? .cask : .formula, names: [package.token, package.name])
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(package.name).font(.headline)
                    PackagePills(ref: package.ref, comment: package.desc, editable: false)
                }
                Text(package.desc).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if installed {
                UninstallButton(ref: package.ref, assumeInstalled: true)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Installed on this Mac

/// How a package got here, shown as an icon.
enum SoftwareSource {
    case cask, formula, appStore, vscode, other

    var symbol: String {
        switch self {
        case .cask: return "app.fill"
        case .formula: return "terminal.fill"
        case .appStore: return "bag.fill"
        case .vscode: return "chevron.left.forwardslash.chevron.right"
        case .other: return "globe"
        }
    }
    var label: String {
        switch self {
        case .cask: return "Homebrew app (cask)"
        case .formula: return "Homebrew command line tool"
        case .appStore: return "Mac App Store"
        case .vscode: return "VS Code extension"
        case .other: return "Installed from other sources"
        }
    }
    var tint: Color {
        switch self {
        case .cask: return .accentColor
        case .formula: return .secondary
        case .appStore: return .blue
        case .vscode: return .blue
        case .other: return .orange
        }
    }
}

/// A small colored status in a list row: a symbol and a word, close together (a `Label` leaves
/// a wide gap between them inside a form row).
struct StatusLabel: View {
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(text)
        }
        .font(.caption)
        .foregroundStyle(color)
    }
}

/// The software's own icon (or a terminal tile for command line tools) with a tiny mark in the
/// corner for where it comes from: a mug for Homebrew, a bag for the Mac App Store.
struct SourceBadge: View {
    let source: SoftwareSource
    var size: CGFloat = 34
    /// Names to look the real app icon up by (Homebrew token, title).
    var names: [String?] = []
    @EnvironmentObject private var state: AppState

    var body: some View {
        SoftwareIcon(source: source, size: size, names: names,
                     iconPath: SoftwareIcon.hasAppIcon(source) ? AppIconIndex.path(for: names) : nil,
                     revision: state.iconRevision)
            .help(source.label)
    }
}

/// `SourceBadge` drawn from plain values: the installed app's path (looked up by the list), else the icon saved with
/// the profiles, else a symbol.
struct SoftwareIcon: View {
    let source: SoftwareSource
    var size: CGFloat = 34
    var names: [String?] = []
    /// The installed app, for its real icon.
    let iconPath: String?
    /// Bumped when saved icons changed (redraws the ones shown from them).
    var revision = 0

    /// Sources whose icon is an app's own icon.
    static func hasAppIcon(_ source: SoftwareSource) -> Bool { source == .cask || source == .appStore || source == .other }

    /// The icon saved with the profiles (from the Mac that has the app), for software not installed here.
    private var savedImage: NSImage? {
        for name in names.compactMap({ $0 }) { if let image = AppIconStore.image(for: name) { return image } }
        return nil
    }

    @ViewBuilder
    private var savedOrFallback: some View {
        if let image = savedImage {
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: size, height: size).opacity(0.55).saturation(0.6)
        } else if source == .appStore {
            AppStoreLogo(size: size)
        } else {
            glassSymbol("app.dashed", tint: .orange, background: Color.orange.opacity(0.22))
        }
    }

    var body: some View {
        let _ = Bench.count("SoftwareIcon")
        ZStack(alignment: .bottomTrailing) {
            base
            if source != .vscode {
                mark.offset(x: size * 0.14, y: size * 0.14)
            }
        }
        .frame(width: size, height: size)
        .padding(.trailing, size * 0.1)
    }

    @ViewBuilder
    private var base: some View {
        switch source {
        case .formula:
            // Command line tools: a terminal tile, gray so it differs from the orange app fallback.
            glassSymbol(source.symbol, tint: .primary.opacity(0.7), background: Color.gray.opacity(0.28))
        case .vscode:
            glassSymbol(source.symbol, tint: .blue, background: Color.blue.opacity(0.22))
        case .cask, .appStore, .other:
            if let iconPath { AppIcon(path: iconPath, size: size) }
            else { savedOrFallback }
        }
    }

    /// Corner mark: the real Homebrew or App Store logo on a small round plate.
    private var mark: some View {
        let plate = size * 0.5
        return Group {
            if source == .appStore { AppStoreLogo(size: plate * 0.8) }
            else if source == .other { Image(systemName: "globe").font(.system(size: plate * 0.62)).foregroundStyle(.orange) }
            else { HomebrewMark(size: plate * 0.7) }
        }
        .frame(width: plate, height: plate)
        .background(Color(nsColor: .windowBackgroundColor), in: .circle)
        .overlay(Circle().strokeBorder(.quaternary, lineWidth: 0.5))
    }

    /// A symbol on a tinted tile. A plain fill, not glass: lists show hundreds of these, and each glass effect costs
    /// the window work on every redraw.
    private func glassSymbol(_ name: String, tint: Color, background: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.5))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(background, in: .rect(cornerRadius: size * 0.27))
            .overlay(RoundedRectangle(cornerRadius: size * 0.27).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
    }
}

/// One installed thing, whichever store it came from.
struct SoftwareItem: Identifiable, Equatable {
    let ref: PackageRef
    let name: String
    let desc: String
    let source: SoftwareSource
    var package: BrewPackage?
    /// On this Mac now. False for what a profile lists but this Mac lacks.
    var installed = true
    /// Listed under "Ignored": a profile knows it and does not want it.
    var ignored = false
    /// The same software can be in the list and under "Ignored" (included in one profile, ignored in another):
    /// the two rows need their own identity, or the list shows only one of them.
    var id: String { ignored ? "ignored|" + ref.key : ref.key }
}

extension PackageRef {
    /// The reference an ignore entry (`cask:slack`, `mas:497799835`…) stands for; nil for what is not software.
    init?(ignoredKey key: String, title: String) {
        guard let colon = key.firstIndex(of: ":") else { return nil }
        let kind = key[..<colon], rest = String(key[key.index(after: colon)...])
        switch kind {
        case "cask": self = .cask(rest)
        case "formula": self = .formula(rest)
        case "mas": guard let id = Int(rest) else { return nil }; self = .mas(id, title)
        case "manual": self = .manual(rest)
        default: return nil
        }
    }
}

/// All the software of this Mac and of the profiles in one list: what is installed here, and what profiles list
/// but this Mac lacks (marked "Not installed", with an Install button).
struct InstalledView: View {
    @EnvironmentObject var store: BrewStore
    @EnvironmentObject var state: AppState
    @EnvironmentObject var memory: InstalledMemory

    /// Which installed or listed state to show on a profile's page.
    enum StateFilter: String, CaseIterable, Identifiable {
        case all = "All", installed = "Installed", missing = "Not installed"
        var id: String { rawValue }
    }
    enum SourceFilter: String, CaseIterable, Identifiable {
        case all = "Everything", apps = "Apps", tools = "Command line", appStore = "App Store", other = "Other"
        var id: String { rawValue }
        var title: String { self == .all ? "All" : rawValue }
    }

    // MARK: Items

    /// The list is built in the background (see `InstalledList`); this is the last one built, and for what.
    @State private var built: InstalledList?
    @State private var builtSelection: String?

    /// What is chosen to be shown: switching it shows placeholders at once instead of the old list.
    private var selection: String { memory.scope == "~saved" ? "saved:\(memory.profile ?? "")" : "mac" }

    /// Changes whenever anything the list is made from changes, so it is built again.
    private var buildKey: String {
        "\(selection)#\(store.dataVersion)#\(store.catalog.count)#\(store.masInstalled.count)#\(state.planVersion)#\(state.profileNames.count)"
    }

    /// Placeholders: the list for this choice is not built yet, or this Mac was not looked at yet.
    /// Switched to another view a moment ago and its list is still being built: placeholders from now on. Until then
    /// the last list stays (a list that is ready within a few frames then simply replaces it, without a flash).
    @State private var placeholdersDue = false

    private var showsPlaceholders: Bool {
        if built == nil { return true }
        if builtSelection != selection { return placeholdersDue }
        if !store.hasLooked, store.installed.isEmpty, store.masEntries.isEmpty, store.otherApps.isEmpty { return true }
        return memory.scope == "~saved" && store.catalog.isEmpty && store.loading
    }

    private func buildList() async {
        let input = InstalledListInput(
            scope: memory.scope, profile: memory.profile, installed: store.installed, masEntries: store.masEntries,
            masDescriptions: store.masDescriptions, masInstalled: store.masInstalled, otherApps: store.otherApps,
            otherMatches: store.otherMatches, catalog: store.catalog, profiles: state.profiles,
            profileNames: state.profileNames, layers: state.layers, savedInfo: store.savedInfo)
        let chosen = selection
        let list = await Task.detached(priority: .userInitiated) { InstalledList.build(input) }.value
        guard !Task.isCancelled else { return }
        if builtSelection == chosen {
            // Same view, new data: rows that leave fade out and the ones below slide up, in one step with the
            // rows that stay a moment (so a leaving row never blinks out and back).
            withAnimation(.easeInOut(duration: 0.3)) {
                built = list
                builtVersion &+= 1
                noteListChange()
            }
        } else {
            // Another view: nothing of the last one stays behind.
            built = list
            builtVersion &+= 1
            builtSelection = chosen
            leaving = []
            lastShown = filtered
            lastChoices = choices
        }
        store.saveSoftwareInfo(state: state)
    }

    private var items: [SoftwareItem] { built?.items ?? [] }

    // MARK: Rows on their way out

    /// Rows a profile change took out of the list, still shown (dimmed) for a moment so a misclick can be undone.
    @State private var leaving: [SoftwareItem] = []
    /// What the list showed last time, and with which choices: a row that drops out while they stay the same left
    /// because of a profile change.
    @State private var lastShown: [SoftwareItem] = []
    @State private var lastChoices = ""
    /// When the leaving rows go; every touch of a pill or the + moves it later.
    @State private var releaseAt = Date.distantPast
    @State private var hold = ListHold()
    private static let linger: TimeInterval = 4

    /// Everything that decides what the list shows, apart from the data.
    private var choices: String {
        "\(selection)|\(memory.query)|\(memory.sourceFilter)|\(memory.stateFilter)|\(memory.updatesOnly)|\(memory.adoptableOnly)|\(memory.needsProfileOnly)|\(memory.profileOffOnly)"
    }

    /// The list with the leaving rows in their place.
    private var shown: [SoftwareItem] {
        let rows = filtered
        let present = Set(rows.map(\.ref.key))
        let extra = leaving.filter { !present.contains($0.ref.key) }
        guard !extra.isEmpty else { return rows }
        return (rows + extra).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func noteListChange() {
        let rows = filtered
        defer { lastShown = rows; lastChoices = choices }
        guard choices == lastChoices, !showsPlaceholders else { leaving = []; return }
        let present = Set(rows.map(\.ref.key))
        let gone = lastShown.filter { !present.contains($0.ref.key) }
        let known = Set(leaving.map(\.ref.key))
        leaving = leaving.filter { !present.contains($0.ref.key) } + gone.filter { !known.contains($0.ref.key) }
        if !gone.isEmpty { releaseAt = max(releaseAt, Date().addingTimeInterval(Self.linger)) }
    }

    /// The ignored ones the search and the source filter let through (under the "Ignored" header, below the list).
    private var ignoredShown: [SoftwareItem] {
        guard memory.scope == "~saved", !memory.updatesOnly, !memory.adoptableOnly else { return [] }
        return (built?.ignored ?? []).filter { item in
            guard memory.query.isEmpty || item.name.localizedCaseInsensitiveContains(memory.query) || item.desc.localizedCaseInsensitiveContains(memory.query) else { return false }
            switch memory.sourceFilter {
            case .all: return true
            case .apps: return item.source == .cask
            case .tools: return item.source == .formula
            case .appStore: return item.source == .appStore
            case .other: return item.source == .other
            }
        }
    }

    private func itemCount(_ profile: String) -> Int {
        guard let pk = state.profiles[profile]?.packages else { return 0 }
        return pk.casks.count + pk.brews.count + pk.mas.count + pk.manual.count
    }

    /// Installed here, but in no profile at all.
    private func needsProfile(_ item: SoftwareItem) -> Bool {
        built?.unassigned.contains(item.ref.key) ?? false
    }

    /// Installed here and in a profile, but only in profiles that are switched off on this Mac.
    private func isProfileOff(_ item: SoftwareItem) -> Bool {
        built?.profileOff.contains(item.ref.key) ?? false
    }

    /// The tab for those: only when some profile is off here and has something installed here.
    private var offersProfileOff: Bool { state.layers.count < state.profileNames.count && !(built?.profileOff.isEmpty ?? true) }

    /// `filtered`, worked out once per change of what it depends on: a redraw asks for it many times (the list, the
    /// toolbar, the empty states), and with hundreds of rows each time counts.
    private final class FilterMemo {
        var key = ""
        var rows: [SoftwareItem] = []
        var keys = Set<String>()
        /// Bumped when the rows (not only their data) changed.
        var version = 0
    }
    @State private var filterMemo = FilterMemo()
    /// Bumped whenever a new list is built.
    @State private var builtVersion = 0

    /// Stable order: rows never jump when you add something to a profile.
    private var filtered: [SoftwareItem] {
        let key = "\(builtVersion)|\(choices)|\(store.rowVersion)"
        if filterMemo.key == key { return filterMemo.rows }
        let rows = computeFiltered()
        let keys = Set(rows.map(\.ref.key))
        if keys != filterMemo.keys || rows.count != filterMemo.rows.count { filterMemo.version &+= 1 }
        filterMemo.key = key
        filterMemo.rows = rows
        filterMemo.keys = keys
        return rows
    }

    private func computeFiltered() -> [SoftwareItem] {
        items.filter { item in
            guard memory.query.isEmpty || item.name.localizedCaseInsensitiveContains(memory.query) || item.desc.localizedCaseInsensitiveContains(memory.query) else { return false }
            if memory.updatesOnly, store.updates[item.ref.key] == nil, store.updatedTo[item.ref.key] == nil { return false }
            if memory.adoptableOnly, !(item.source == .other && store.otherMatches[item.name] != nil) { return false }
            switch memory.sourceFilter {
            case .all: break
            case .apps: if item.source != .cask { return false }
            case .tools: if item.source != .formula { return false }
            case .appStore: if item.source != .appStore { return false }
            case .other: if item.source != .other { return false }
            }
            if memory.scope == nil {
                if memory.profileOffOnly { return isProfileOff(item) }
                return !memory.needsProfileOnly || needsProfile(item)
            }
            switch memory.stateFilter {
            case .all: return true
            case .installed: return item.installed
            case .missing: return !item.installed
            }
        }
    }

    var body: some View {
        let _ = Bench.count("InstalledView")
        Group {
            if showsPlaceholders { SkeletonList() } else { list }
        }
        .profileFilterBar(visible: memory.scope == "~saved", selection: $memory.profile, count: { name in
            name.map(itemCount) ?? (built?.allSavedCount ?? 0)
        })
        .safeAreaBar(edge: .top, spacing: 0) {
            // On "This Mac" the bar under the toolbar offers what there is to do.
            if memory.scope == nil, !memory.needsProfileOnly, !memory.profileOffOnly,
               !store.updates.isEmpty || adoptableCount > 0 || memory.updatesOnly || memory.adoptableOnly {
                extrasBar.padding(.horizontal, 24).padding(.top, 2).padding(.bottom, 8).frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Apps & Tools")
        // The green "Updated to …" only lives while you stay here; later the description is back.
        .onDisappear { store.updatedTo = [:]; store.updateFailures = [:] }
        .alert("Update failed", isPresented: Binding(get: { store.updateError != nil }, set: { if !$0 { store.updateError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.updateError ?? "")
        }
        .rememberScroll("installed")
        .toolbar { PageToolbar {
            ToolbarItem(placement: .principal) { scopePicker }
            if memory.scope == nil, !memory.updatesOnly, !memory.adoptableOnly, !unsavedShown.isEmpty {
                ToolbarItem(placement: .primaryAction) { saveAllButton }
            }
            if memory.updatesOnly, !store.updates.isEmpty {
                ToolbarItem(placement: .primaryAction) { updateAllButton }
            }
            if memory.adoptableOnly, !adoptableShown.isEmpty || store.working.contains("adopt-all") {
                ToolbarItem(placement: .primaryAction) { useHomebrewAllButton }
            }

        } }
        .task(id: buildKey) { await buildList() }
        .task(id: selection) {
            placeholdersDue = false
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            placeholdersDue = true
        }
        .environment(\.listHold, hold)
        .onAppear {
            hold.touched = { [self] in
                if releaseAt > Date() || !leaving.isEmpty { releaseAt = Date().addingTimeInterval(Self.linger) }
            }
            lastShown = filtered; lastChoices = choices
        }
        .onChange(of: filterMemo.version) { noteListChange() }
        .onChange(of: choices) { noteListChange() }
        .task(id: releaseAt) {
            let wait = releaseAt.timeIntervalSinceNow
            guard wait > 0 else { return }
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            // A pill's popover is still open: wait for it.
            if hold.open > 0 { releaseAt = Date().addingTimeInterval(1); return }
            withAnimation(.easeInOut(duration: 0.3)) { leaving = [] }
        }
        .task {
            // The catalog is what tells which apps from the web Homebrew can take over ("Use Homebrew").
            // What is cached shows at once; the Mac is looked at again in the background only when the cache is old.
            async let catalog: Void = store.loadCatalog()
            await store.refreshIfStale()
            await catalog
            store.updateOtherMatches()
            await store.checkUpdates(refresh: false, maxAge: 300)
        }
    }

    /// The list itself, once it is built. Its content is a value compared with the last one (`SoftwareListContent`):
    /// a change elsewhere in the app redraws this page but leaves the list and its rows alone.
    private var list: some View {
        let rows = filtered
        let ignored = ignoredShown
        let all = shown
        let empty: SoftwareListContent.Empty? = {
            if items.isEmpty && ignored.isEmpty { return memory.scope == "~saved" ? .noneSaved : .noneInstalled }
            if all.isEmpty && ignored.isEmpty { return memory.updatesOnly ? .allUpdated : memory.adoptableOnly ? .allAdopted : .nothing }
            return nil
        }()
        let context = rowContext
        return SoftwareListContent(
            rows: all, staying: filterMemo.keys, ignored: ignored, includedCount: rows.count,
            profileOffInfo: memory.profileOffOnly, empty: empty, context: context,
            rowVersion: "\(store.rowVersion)|\(state.planVersion)",
            model: { item, leaving in rowModel(item, leaving: leaving, context: context) }, actions: rowActions)
            .equatable()
    }

    // MARK: Scope picker ("Show: This Mac / Base / Personal / Work")

    /// Apps installed from the web that Homebrew has a cask for: worth letting Homebrew manage them.
    private var adoptableCount: Int { store.otherApps.filter { store.otherMatches[$0.name] != nil }.count }

    /// The listed apps (search and filters applied) that Homebrew can take over.
    private var adoptableShown: [BrewPackage] {
        filtered.filter { $0.source == .other }.compactMap { store.otherMatches[$0.name] }
    }

    @ViewBuilder
    private var useHomebrewAllButton: some View {
        if store.working.contains("adopt-all") {
            ProgressView().controlSize(.small)
        } else {
            let packages = adoptableShown
            Button { Task { await store.adoptAll(packages, state: state) } } label: {
                Label("Use Homebrew for All (\(packages.count))", systemImage: "shippingbox")
            }
            .labelStyle(.titleAndIcon)
            .help("Let Homebrew manage every app in the list")
        }
    }

    /// What the list shows, in the middle of the toolbar: this Mac, what is saved, or what is not.
    @ViewBuilder
    private var scopePicker: some View {
        Picker("Show", selection: Binding<String>(
            get: {
                if memory.scope == "~saved" { return "~saved" }
                if memory.profileOffOnly { return "~off" }
                return memory.needsProfileOnly ? "~notsaved" : ""
            },
            set: { value in
                memory.sourceFilter = .all
                memory.stateFilter = .all
                memory.updatesOnly = false
                memory.adoptableOnly = false
                store.updatedTo = [:]; store.updateFailures = [:]
                memory.needsProfileOnly = value == "~notsaved"
                memory.profileOffOnly = value == "~off"
                memory.scope = value == "~saved" ? "~saved" : nil
            })) {
            Text("This Mac").tag("")
            Text(state.simpleMode ? "Saved" : "In a profile").tag("~saved")
            Text(state.simpleMode ? "Not saved" : "No profile").tag("~notsaved")
            if offersProfileOff || memory.profileOffOnly { Text("Off profile").tag("~off") }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("This Mac: everything installed here. In a profile: what the profiles save. No profile: installed here, saved nowhere. Off profile: installed here, saved only in profiles this Mac doesn't use.")
    }

    /// Quiet extras under the toolbar, only while there is something to do: updates, and apps Homebrew can take over.
    private var extrasBar: some View {
        HStack(spacing: 6) {
            extra("All", count: 0, symbol: "list.bullet", color: .secondary, on: !memory.updatesOnly && !memory.adoptableOnly,
                  help: "Show every app again") {
                memory.updatesOnly = false
                memory.adoptableOnly = false
                store.updatedTo = [:]; store.updateFailures = [:]
            }
            if !store.updates.isEmpty || memory.updatesOnly {
                extra("Updates", count: store.updates.count, symbol: "arrow.down.circle", color: .orange, on: memory.updatesOnly,
                      help: "Show only the apps with a newer version") {
                    memory.updatesOnly.toggle()
                    memory.adoptableOnly = false
                    if !memory.updatesOnly { store.updatedTo = [:]; store.updateFailures = [:] }
                }
            }
            if adoptableCount > 0 || memory.adoptableOnly {
                extra("Use Homebrew", count: adoptableCount, symbol: "shippingbox", color: .green, on: memory.adoptableOnly,
                      help: "Show apps installed from the web that Homebrew can manage") {
                    memory.adoptableOnly.toggle()
                    memory.updatesOnly = false
                }
            }
        }
    }

    private func extra(_ title: String, count: Int, symbol: String, color: Color, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(title)
                if count > 0 { Text("\(count)").font(.caption.weight(.semibold)).opacity(0.7) }
            }
            .font(.callout.weight(on ? .semibold : .medium))
            .padding(.horizontal, 14).frame(height: 28)
            .background(color.opacity(on ? 0.26 : 0.09), in: .capsule)
            .foregroundStyle(color)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help(help)
        .padding(3)
        .glassEffect(.regular, in: .capsule)
    }

    /// The listed apps that are not saved yet: what Save All saves (on "This Mac" too).
    private var unsavedShown: [SoftwareItem] { memory.profileOffOnly ? filtered : filtered.filter { needsProfile($0) } }

    /// After looking the list over: save everything it shows, in one go.
    @ViewBuilder
    private var saveAllButton: some View {
        let refs = unsavedShown.map(\.ref)
        if state.simpleMode {
            Button { Task { await store.saveAll(refs, to: state.mainProfile, state: state) } } label: {
                Label("Save All (\(refs.count))", systemImage: "tray.and.arrow.down")
            }
            .labelStyle(.titleAndIcon)
            .help("Save the apps in the list. Apps from the web that Homebrew has are saved as Homebrew apps, so they install by themselves.")
        } else {
            Menu {
                ForEach(state.profileNames, id: \.self) { name in
                    Button(state.label(of: name)) { Task { await store.saveAll(refs, to: name, state: state) } }
                }
            } label: {
                Label("Add All (\(refs.count))", systemImage: "tray.and.arrow.down")
            }
            .labelStyle(.titleAndIcon)
            .help("Add the apps in the list to a profile")
        }
    }

    private func choice(_ title: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if checked { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    /// A small app manager: what can be updated, and one button for all of it.
    /// The listed items that have an update: what the bar counts when a filter is on.
    private var visibleUpdates: [SoftwareItem] { filtered.filter { store.updates[$0.ref.key] != nil } }
    private var isFiltered: Bool { visibleUpdates.count != store.updates.count }

    @ViewBuilder
    private var updateAllButton: some View {
        if store.working.contains("all") {
            ProgressView().controlSize(.small)
        } else {
            let items = visibleUpdates.map { (ref: $0.ref, brew: $0.package) }
            Button {
                if memory.updatesOnly { Task { await store.upgrade(items: items) } }
                else { Task { await store.upgrade(nil, brew: nil) } }
            } label: {
                Label("Update All (\(memory.updatesOnly ? items.count : store.updates.count))", systemImage: "arrow.down.circle")
            }
            .labelStyle(.titleAndIcon)
            .help("Update every app that has a newer version")
        }
    }

    private var updatesBar: some View {
        HStack(spacing: 12) {
            if store.checkingUpdates {
                ProgressView().controlSize(.small)
                Text("Checking for updates…")
            } else if store.updates.isEmpty {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Everything is up to date")
                if let last = store.lastUpdateCheck { Text("checked \(ago(last))").font(.caption).foregroundStyle(.secondary) }
            } else {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.orange)
                Text("\(visibleUpdates.count) update\(visibleUpdates.count == 1 ? "" : "s") available").fontWeight(.semibold)
                if isFiltered {
                    Text("of \(store.updates.count) in total").font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Only these", isOn: $memory.updatesOnly).toggleStyle(.button).buttonStyle(.glass).controlSize(.small)
            }
            Spacer()
            Button { store.updatedTo = [:]; Task { await store.checkUpdates(refresh: true) } } label: {
                Label("Check", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.glass).controlSize(.small)
            .disabled(store.checkingUpdates || store.working.contains("all"))
            if !store.updates.isEmpty {
                if store.working.contains("all") {
                    ProgressView().controlSize(.small)
                } else if isFiltered {
                    // A filter is on (profile, source, search): update exactly what the list shows.
                    Button("Update \(visibleUpdates.count)") {
                        let items = visibleUpdates.map { (ref: $0.ref, brew: $0.package) }
                        Task { await store.upgrade(items: items) }
                    }
                    .buttonStyle(.glassProminent).controlSize(.small)
                    .disabled(visibleUpdates.isEmpty)
                } else {
                    Button("Update All") { Task { await store.upgrade(nil, brew: nil) } }
                        .buttonStyle(.glassProminent).controlSize(.small)
                }
            }
        }
    }

    /// One short line: the first sentence, cut at about 90 characters. The details page has the rest.
    static func shortDescription(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        var line = flat
        if let end = flat.firstIndex(where: { ".!?".contains($0) }), flat.distance(from: flat.startIndex, to: end) > 12 {
            line = String(flat[...end])
        }
        return line.count > 90 ? String(line.prefix(88)).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    // MARK: Rows

    /// What every row needs to know about the app (see `RowContext`).
    private var rowContext: RowContext {
        RowContext(simple: state.simpleMode, mainProfile: state.mainProfile, profileNames: state.profileNames,
                   looks: state.looks, iconRevision: state.iconRevision, updatesOnly: memory.updatesOnly,
                   updatingAll: store.working.contains("all"), masAvailable: Mas.isInstalled)
    }

    /// One row as values: worked out here, so the row itself watches nothing.
    private func rowModel(_ item: SoftwareItem, leaving: Bool, context: RowContext) -> SoftwareRowModel {
        let key = item.ref.key
        let working = store.working.contains(key) || store.working.contains(item.package?.id ?? "")
        var m = SoftwareRowModel(item: item)
        m.leaving = leaving
        if SoftwareIcon.hasAppIcon(item.source) { m.iconPath = AppIconIndex.path(for: [item.package?.token, item.name]) }
        let updating = store.updatingNow.contains(key) || store.working.contains(key)
        if !item.installed && !item.ignored {
            m.status = working ? .installing : .notInstalled
            m.installing = working
        } else if updating {
            m.status = .updating
        } else if let info = store.updates[key] {
            m.status = .update(from: shortVersion(info.from), to: shortVersion(info.to), waiting: context.updatingAll)
        } else if context.updatesOnly, let log = store.updateFailures[key] {
            m.status = .failed(log: log)
        } else if context.updatesOnly, let to = store.updatedTo[key] {
            m.status = .updated(to: shortVersion(to))
        }
        if item.installed {
            m.busy = updating
            m.canUpdate = !updating && store.updates[key] != nil && !context.updatingAll
        }
        if !item.ref.isIgnitionTool {
            let have = store.profiles(containing: item.ref, state: state)
            let ignoring = store.ignoringProfiles(item.ref, state: state)
            m.have = have
            m.ignoring = ignoring
            m.addTargets = context.profileNames.filter { !have.contains($0) }
            m.ignoreTargets = context.profileNames.filter { !have.contains($0) && !ignoring.contains($0) }
            // Icon and name while they fit in about 300 points (caption2 semibold: ~6.5 points a letter, plus the
            // icon, eye and padding), else the icon: decided from the names, not by laying the pills out.
            let width = (have + ignoring).reduce(0.0) { sum, name in
                sum + 35 + min(120, Double(context.looks[name]?.title.count ?? 4) * 6.5)
            }
            m.showNames = width <= 300
        }
        if item.installed, case .manual(let name) = item.ref, let cask = store.otherMatches[name] {
            m.adoptable = cask
            m.adoptBusy = store.working.contains(cask.id)
        }
        m.canOpen = item.package != nil || item.ref.isAppStore || (item.source == .other && store.otherMatches[item.name] != nil)
        return m
    }

    /// What the rows' buttons do.
    private var rowActions: SoftwareRowActions {
        let store = self.store, state = self.state
        return SoftwareRowActions(
            open: { item in
                if let package = item.package { state.path.append(.brew(package)) }
                else if case .mas(let id, let name) = item.ref { state.path.append(.appStore(MasEntry(id: id, name: name))) }
                else if case .manual(let name) = item.ref, let cask = store.otherMatches[name] { state.path.append(.brew(cask)) }
            },
            add: { ref, comment, name in store.add(ref, comment: comment, to: name, state: state) },
            ignore: { ref, name in store.setIgnored(ref, true, in: name, state: state) },
            update: { item in Task { await store.upgrade(item.ref, brew: item.package) } },
            install: { item in
                switch item.ref {
                case .cask, .formula:
                    if let package = item.package { Task { await store.install(package, addTo: nil, state: state) } }
                case .mas(let id, let name):
                    Task {
                        let result = await store.installFromAppStore(MasEntry(id: id, name: name))
                        if !result.ok, !Privileged.cancelledByUser {
                            if result.combined.lowercased().contains("sudo") || result.combined.lowercased().contains("password"),
                               let url = AppStoreCatalog.storeURL(id: id) {
                                // mas cannot ask for the password here: continue in the App Store itself.
                                NSWorkspace.shared.open(url)
                                state.errorMessage = "Ignition could not install “\(name)” itself. Its App Store page is open: click Get there."
                            } else {
                                state.errorMessage = result.combined.isEmpty ? "Could not install \(name)." : result.combined
                            }
                        }
                    }
                default: break
                }
            },
            adopt: { package in Task { await store.adopt(package, state: state) } },
            uninstall: { ref, from in Task { await store.uninstall(ref, removeFrom: from, state: state) } },
            loadDescription: { id in await store.loadMasDescription(id) })
    }
}

/// The rows of Apps & Tools as a value: SwiftUI compares it with the last one and touches the list only when
/// something in it changed (see `InstalledView.list`).
private struct SoftwareListContent: View, Equatable {
    enum Empty { case noneSaved, noneInstalled, allUpdated, allAdopted, nothing }

    let rows: [SoftwareItem]
    /// Keys of the rows that belong in the list (the others are on their way out).
    let staying: Set<String>
    let ignored: [SoftwareItem]
    let includedCount: Int
    let profileOffInfo: Bool
    let empty: Empty?
    let context: RowContext
    /// Changes when something rows show besides the items changed (profiles, installs, updates).
    let rowVersion: String
    let model: (SoftwareItem, Bool) -> SoftwareRowModel
    let actions: SoftwareRowActions

    private func header(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.bottom, 6)
    }

    /// A row, and the thin line under it (from where the text starts, as lists draw it).
    private func rowWithDivider(_ row: SoftwareRow) -> some View {
        VStack(spacing: 0) {
            row.equatable()
                .padding(.horizontal, 12).padding(.vertical, 9)
            Divider().padding(.leading, 62)
        }
    }

    static func == (a: Self, b: Self) -> Bool {
        if Bench.isOn {
            for (name, same) in [("rowVersion", a.rowVersion == b.rowVersion), ("context", a.context == b.context),
                                 ("staying", a.staying == b.staying), ("rows", a.rows == b.rows), ("ignored", a.ignored == b.ignored),
                                 ("empty", a.empty == b.empty)] where !same { Bench.count("diff." + name) }
        }
        return a.rowVersion == b.rowVersion && a.includedCount == b.includedCount && a.profileOffInfo == b.profileOffInfo
            && a.empty == b.empty && a.context == b.context && a.staying == b.staying && a.rows == b.rows && a.ignored == b.ignored
    }

    var body: some View {
        let _ = Bench.count("SoftwareList")
        // A lazy stack in a scroll view, not a List: only the rows on screen exist, and they live in the page's own
        // view graph (a List gives each row its own AppKit view and has AppKit measure every one of them).
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if profileOffInfo {
                    InfoBox("Installed here, but saved only in profiles this Mac doesn't use, so setting this Mac up again wouldn't bring them back.")
                        .padding(.bottom, 14)
                }
                // With an Ignored part below, this part gets its own header so the two read as a pair.
                if !ignored.isEmpty, includedCount > 0 {
                    header("Included (\(includedCount))", symbol: "eye")
                }
                ForEach(rows) { item in
                    rowWithDivider(SoftwareRow(model: model(item, !staying.contains(item.ref.key)), context: context, actions: actions))
                }
                if !ignored.isEmpty {
                    header("Ignored (\(ignored.count))", symbol: "eye.slash").padding(.top, 22)
                    ForEach(ignored) { item in
                        rowWithDivider(SoftwareRow(model: model(item, false), context: context, actions: actions))
                    }
                    Text("Known to the profile but not wanted: Apply never installs them, and they are not reported as missing from a profile.")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 12).padding(.top, 8)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
        .overlay {
            switch empty {
            case .noneSaved:
                ContentUnavailableView("No apps saved yet", systemImage: "shippingbox",
                                       description: Text("Save apps from This Mac, or install new ones."))
            case .noneInstalled:
                ContentUnavailableView("Nothing installed yet", systemImage: "mug")
            case .allUpdated:
                ContentUnavailableView("All done", systemImage: "checkmark.circle", description: Text("Everything is up to date."))
            case .allAdopted:
                ContentUnavailableView("All done", systemImage: "checkmark.circle", description: Text("Homebrew manages everything it can."))
            case .nothing:
                ContentUnavailableView("Nothing to show", systemImage: "checkmark.circle")
            case nil:
                EmptyView()
            }
        }
    }
}

/// A red pill for a failed update; clicking it shows the log, which can be copied.
struct UpdateFailurePill: View {
    let title: String
    let log: String
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text("Update failed")
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Color.red.opacity(0.16), in: .capsule)
            .foregroundStyle(Color.red)
        }
        .buttonStyle(.plain)
        .help("Show what went wrong")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(title) could not be updated").font(.headline)
                ScrollView {
                    Text(log.isEmpty ? "No output." : String(log.suffix(4000)))
                        .font(.caption.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 180)
                HStack {
                    Spacer()
                    Button("Copy Log") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("\(title): update failed\n\n\(log)", forType: .string)
                    }
                    Button("Done") { open = false }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(16).frame(width: 420)
        }
    }
}

// MARK: - Detail

struct PackageDetailView: View {
    @EnvironmentObject var store: BrewStore
    @EnvironmentObject var state: AppState
    let package: BrewPackage
    @State private var confirmDelete = false
    @State private var confirmGet = false
    @State private var appURL: URL?

    private var isInstalled: Bool { store.installedIDs.contains(package.id) }
    /// Installed here from the web rather than with Homebrew: that app's name.
    private var webApp: String? { package.kind == .cask ? store.webInstall(ofCask: package.token) : nil }
    private var isWorking: Bool { store.working.contains(package.id) }
    private var inProfiles: [String] { store.profiles(containing: package.ref, state: state) }
    private var activeHave: [String] { inProfiles.filter { state.layers.contains($0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if !package.desc.isEmpty {
                    Text(package.desc).font(.title3).foregroundStyle(.primary)
                }

                DetailCard("Details") {
                    DetailRow("On this Mac") {
                        if !isInstalled, webApp != nil {
                            Label("Installed from other sources", systemImage: "globe").foregroundStyle(.orange)
                        } else {
                            Label(isInstalled ? "Installed" : "Not installed",
                                  systemImage: isInstalled ? "checkmark.circle.fill" : "circle.dashed")
                                .foregroundStyle(isInstalled ? Color.green : Color.secondary)
                        }
                    }
                    DetailRow("Source") { Text("Homebrew") }
                    DetailRow("Kind") { Text(package.kind == .cask ? "App (cask)" : "Command line tool (formula)") }
                    DetailRow("Token") { Text(package.token).textSelection(.enabled).font(.body.monospaced()) }
                    if !package.version.isEmpty { DetailRow("Version") { Text(package.version) } }
                    if let url = URL(string: package.homepage), !package.homepage.isEmpty {
                        DetailRow("Website") {
                            Link(destination: url) { Label(url.host() ?? package.homepage, systemImage: "arrow.up.forward.square") }
                        }
                    }
                }

                ProfilesCard(ref: package.ref, comment: package.desc)

                if let lines = store.logs[package.id], !lines.isEmpty {
                    DetailCard("Output") {
                        ScrollView {
                            Text(lines.suffix(200).joined(separator: "\n"))
                                .font(.callout.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(height: 200)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .navigationTitle(package.name)
        .task(id: isInstalled) {
            await store.refreshInstalled()
            if package.kind == .cask, isInstalled {
                let token = package.token
                appURL = await Task.detached { Brew.appURL(forCask: token) }.value
            } else { appURL = nil }
        }
        .confirmationDialog("Get \(package.name)", isPresented: $confirmGet) {
            ForEach(state.layers, id: \.self) { name in
                Button("Install and add to \(state.title(of: name))") {
                    Task { await store.install(package, addTo: name, state: state) }
                }
            }
            Button("Install on this Mac only") {
                Task { await store.install(package, addTo: nil, state: state) }
            }
        } message: {
            Text(state.simpleMode ? "Save it to have it installed again when you restore your setup."
                 : "Put it in a profile so every Mac that uses it gets it. You can also add it to other profiles with the + pill without installing.")
        }
        .confirmationDialog("Uninstall \(package.name) from this Mac?", isPresented: $confirmDelete) {
            if activeHave.isEmpty {
                Button("Uninstall", role: .destructive) {
                    Task { await store.uninstall(package, removeFrom: [], state: state) }
                }
            } else {
                Button("Uninstall and remove from \(activeHave.map(state.title(of:)).joined(separator: ", "))", role: .destructive) {
                    Task { await store.uninstall(package, removeFrom: activeHave, state: state) }
                }
                Button(state.simpleMode ? "Uninstall, keep it saved" : "Uninstall, keep in profiles", role: .destructive) {
                    Task { await store.uninstall(package, removeFrom: [], state: state) }
                }
            }
        } message: {
            Text(activeHave.isEmpty ? (state.simpleMode ? "It is not saved in your setup." : "It is not in any profile on this Mac.")
                 : (state.simpleMode ? "If it stays saved, the next Apply installs it again." : "If it stays in a profile, the next Apply installs it again."))
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 20) {
            Group {
                if let appURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                        .resizable().interpolation(.high)
                        .frame(width: 88, height: 88)
                } else {
                    Image(systemName: package.kind == .cask ? "app.fill" : "terminal.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 88, height: 88)
                        .glassEffect(.regular, in: .rect(cornerRadius: 22))
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(package.name).font(.system(size: 32, weight: .bold))
                HStack(spacing: 6) {
                    HomebrewMark(size: 18)
                    Text(["Homebrew", package.kind == .cask ? "App" : "Command line tool", package.version.isEmpty ? nil : package.version]
                        .compactMap { $0 }.joined(separator: " · "))
                }
                .font(.title3).foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)
            actions
        }
    }


    @ViewBuilder
    private var actions: some View {
        if isWorking {
            ProgressView().controlSize(.large)
        } else if isInstalled {
            HStack(spacing: 10) {
                if let info = store.update(for: package.ref) {
                    Button { Task { await store.upgrade(package.ref, brew: package) } } label: {
                        Label("Update to \(info.to)", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.glassProminent).controlSize(.large)
                }
                AddToProfileButton(ref: package.ref, comment: package.desc)
                if !package.ref.isIgnitionTool {
                    Button("Uninstall", role: .destructive) { confirmDelete = true }.buttonStyle(.glass).controlSize(.large)
                }
                if let appURL {
                    MoreMenu {
                        Button { NSWorkspace.shared.open(appURL) } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                        Button { NSWorkspace.shared.activateFileViewerSelecting([appURL]) } label: { Label("Show in Finder", systemImage: "folder") }
                    }
                }
            }
        } else if webApp != nil {
            // Here from the web: Homebrew can take it over, there is nothing to get.
            HStack(spacing: 10) {
                Button("Use Homebrew") { Task { await store.adopt(package, state: state) } }
                    .buttonStyle(.glassProminent).controlSize(.large)
                    .help("Let Homebrew manage this app, so it can be updated here and reinstalled on restore")
                AddToProfileButton(ref: package.ref, comment: package.desc)
            }
        } else {
            HStack(spacing: 10) {
                Button("Get") {
                    if activeHave.isEmpty { confirmGet = true }
                    else { Task { await store.install(package, addTo: nil, state: state) } }
                }
                .buttonStyle(.glassProminent).controlSize(.large)
                AddToProfileButton(ref: package.ref, comment: package.desc)
            }
        }
    }
}


/// The "…" button at the end of a detail header: everything that is not the main action.
struct MoreMenu<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Menu { content } label: { Image(systemName: "ellipsis") }
            .menuStyle(.button).buttonStyle(.glass).controlSize(.large)
            .menuIndicator(.hidden).fixedSize()
            .help("More")
    }
}

/// Label with its text, or only the icon when the bar has to be compact.
struct CompactLabelStyle: LabelStyle {
    var compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        if compact { configuration.icon } else { Label(configuration) }
    }
}
