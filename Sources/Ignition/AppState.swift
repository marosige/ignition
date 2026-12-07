import SwiftUI
import AppKit
import IgnitionCore

/// Native-looking password dialog; works from any thread.
func promptForPassword(retry: Bool) -> String? {
    let ask: () -> String? = {
        // Bring the app forward first: the dialog used to appear small or behind other windows.
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = retry ? "Incorrect password" : "Enter your Mac password"
        alert.informativeText = retry
            ? "Try again with the password you use to log in to this Mac."
            : "Some changes need administrator rights. Ignition keeps the password in memory until you quit."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Password"
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.window.level = .floating
        alert.layout()
        // The field takes the keyboard as soon as the dialog is up, so the password can be typed right away.
        DispatchQueue.main.async { alert.window.makeFirstResponder(field) }
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
    return Thread.isMainThread ? ask() : DispatchQueue.main.sync(execute: ask)
}

/// First time administrator rights are needed: how should Ignition get the password?
func chooseAdminMode() -> PrivilegedMode? {
    let ask: () -> PrivilegedMode? = {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Administrator password"
        alert.informativeText = "This change needs it. Type it into Ignition once (kept in memory), or enter it on the macOS password screen each time (Ignition never sees it). You can change this in Settings."
        alert.addButton(withTitle: "Enter on macOS Screen")
        alert.addButton(withTitle: "Enter It in Ignition")
        alert.addButton(withTitle: "Cancel")
        alert.window.level = .floating
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .system
        case .alertSecondButtonReturn: return .remember
        default: return nil
        }
    }
    return Thread.isMainThread ? ask() : DispatchQueue.main.sync(execute: ask)
}

/// One profile that sets a preference.
struct PrefOrigin: Identifiable {
    let profile: String
    let value: PrefValue
    /// Differs from what is committed in the repo.
    let unsaved: Bool
    /// The profile is switched on for this Mac.
    let active: Bool
    var id: String { profile }
}

/// One file that both sides changed, with what each side did in plain terms.
struct ConflictInfo: Identifiable {
    let file: String
    let profile: String?
    let mine: [PlanChange]
    let theirs: [PlanChange]
    let mineText: String
    let theirsText: String
    var id: String { file }
}

@MainActor
final class AppState: ObservableObject {
    /// One instance for the whole app: SwiftUI may rebuild the App value several times,
    /// and every extra AppState would read the keychain again.
    static let shared = AppState()

    @Published var destination: Destination? = .overview
    /// Detail pages pushed inside a section (e.g. a Homebrew package).
    @Published var path: [PackagePage] = []
    @Published var showConnection = false
    /// Where to go once GitHub is connected (the welcome screen's "back up" or "set up" choice).
    @Published var afterConnect: Destination?
    /// Just connected from the sign-in screen: ask for this Mac's name once.
    @Published var justConnected = false
    /// The sheet that asks which profiles this Mac follows (after loading a backup file).
    @Published var askProfiles = false
    /// A setting to scroll to and flash after navigating from Apply or a diff.
    @Published var focusPref: String?
    @Published var checking = false
    private var history: [Destination] = [.overview]
    private var historyIndex = 0
    @Published var device: DeviceConfig { didSet { planVersion &+= 1 } }
    @Published var profiles: [String: Profile] = [:] { didSet { planVersion &+= 1 } }
    /// Bumped on every change of the profiles or the device: the derived values below are cached per version,
    /// because views ask for them many times per redraw (merging and hashing every time made typing sluggish).
    private(set) var planVersion = 0
    private var cache: [String: (version: Int, value: Any)] = [:]
    private func cached<T>(_ key: String, _ make: () -> T) -> T {
        if let hit = cache[key], hit.version == planVersion, let value = hit.value as? T { return value }
        let value = make()
        cache[key] = (planVersion, value)
        return value
    }
    @Published var committed: [String: Profile] = [:]
    @Published var profileNames: [String] = [] { didSet { planVersion &+= 1 } }
    @Published var live: [String: PrefValue] = [:]
    @Published var token: String
    @Published var changedFiles: [String] = []
    /// How many changes this Mac has that GitHub does not (what the change list shows, not files).
    @Published var changeCount = 0
    private var changeCountTask: Task<Void, Never>?
    private var changesTask: Task<Void, Never>?
    private var iconsTask: Task<Void, Never>?
    /// Bumped when saved app icons changed, so lists redraw them.
    @Published var iconRevision = 0
    /// Dock, Finder and login pages: This Mac (true) or a profile (false); nil until it was chosen.
    @Published var workspaceThisMac: Bool?
    /// "Allow in the Menu Bar" on this Mac, as far as Ignition may read it (nil: not looked yet).
    @Published var menuBar: MenuBarAccess?
    private var menuBarTask: Task<Void, Never>?
    private var pendingMenuBar: [String: Bool] = [:]
    private(set) var someUnreadable = false
    /// What the Apply page found for the plan with this fingerprint (how many things it would do).
    /// Settings an organization profile sets on this Mac: Apply cannot change them.
    @Published var managedPrefs: Set<String> = []
    @Published var planCheck: (fingerprint: String, count: Int)?
    @Published var commits: [String] = []
    @Published var syncInfo: SyncInfo?
    @Published var conflicts: [ConflictInfo] = []
    /// true = keep this Mac's version, false = take GitHub's.
    @Published var conflictChoices: [String: Bool] = [:]
    @Published var showDiff = false
    @Published var busy = false
    @Published var status: String?
    /// Errors caused by a missing dependency (git, Homebrew) are replaced by one that says so in plain words.
    @Published var errorMessage: String? {
        didSet {
            // The replacement never matches again, so this settles after one round.
            guard let message = errorMessage, let missing = Dependency.missing(in: message) else { return }
            errorMessage = dependencyExplanation(missing)
        }
    }

    /// What to tell the user when something failed because a dependency is not installed yet.
    private func dependencyExplanation(_ missing: Dependency) -> String {
        if case .installing = dependencies {
            return "\(missing.title) must be installed first, and Ignition is installing it now. Wait a moment (the Overview shows how far it is), then try again."
        }
        return "\(missing.title) must be installed first. Open the Overview and click Install, wait until it finishes, then try again."
    }
    @Published var connected = false
    /// When the profiles were last saved to a ZIP file, and what that or the last load said.
    @Published var lastBackup: Date? = AppPaths.defaults.object(forKey: "lastBackupDate") as? Date
    @Published var backupMessage: String?

    private var lastWritten: [String: (PrefValue, Date)] = [:]
    private var liveTask: Task<Void, Never>?
    private var pendingRestart = Set<ProcessToRestart>()
    private var restartTask: Task<Void, Never>?

    init() {
        Privileged.passwordProvider = promptForPassword
        Privileged.modeProvider = chooseAdminMode
        // A task that was interrupted may have left the temporary sudo rule behind: take it back.
        Privileged.revokeMacOSElevation()
        let device = ConfigStore.loadDevice()
        self.device = device
        self.token = AppPaths.isTestRun ? (Demo.isOn ? "demo-token" : "") : (Keychain.load(account: "github-token") ?? "")
        self.connected = FileManager.default.fileExists(atPath: AppPaths.repo.appendingPathComponent(".git").path)
        reloadProfiles()
        // First launch: an empty setup to start from. The Overview lists what to do; restoring is one click away.
        if profileNames.isEmpty { createProfile("default"); reloadProfiles() }
        // Test runs only: IGNITION_OPEN=settings|sync|apply|software|dock opens that page first.
        if AppPaths.isTestRun, let page = ProcessInfo.processInfo.environment["IGNITION_OPEN"] {
            let pages: [String: Destination] = [
                "overview": .overview, "settings": .settings, "sync": .sync, "apply": .apply, "software": .brewInstalled,
                "dock": .dock, "finder": .finderSidebar, "login": .loginApps, "wallpaper": .wallpaper, "folders": .directories, "dotfiles": .dotfiles,
                "extensions": .extensions, "github": .github, "discover": .brewDiscover, "profiles": .profiles, "allsettings": .allSettings,
                "menubar": .pref(MenuBarSettings.category),
                "prefs": .pref(.desktopDock), "general": .pref(.general)]
            if let d = pages[page] { destination = d; history = [d] }
        }
        applyRun.changed = { [weak self] in self?.objectWillChange.send() }
        // A fresh Mac has neither developer tools (no git) nor Homebrew: install them right away, so they are
        // ready by the time anything needs them. The Overview shows how far it is.
        if !AppPaths.isTestRun { Task { await installDependencies() } }
    }

    /// Apple's developer tools (git) and Homebrew, which Ignition itself needs.
    enum DependencyState: Equatable {
        case checking
        case ready
        /// What is being installed, and what the user may have to do.
        case installing(String)
        /// What is missing, and why it did not install.
        case missing(String)
    }
    /// The Apply that is running now, if any (see ApplyRun).
    let applyRun = ApplyRun()
    @Published var dependencies: DependencyState = AppPaths.isTestRun ? .ready : .checking
    private var dependenciesTask: Task<Void, Never>?

    /// Installs what is missing, one after the other: started at launch, and by the Install button on the Overview.
    func installDependencies() async {
        if let running = dependenciesTask { await running.value; return }
        let task = Task { await self.runDependencyInstall() }
        dependenciesTask = task
        await task.value
        dependenciesTask = nil
    }

    /// Looks again without installing anything (the Overview, when it appears): a dependency that was reported
    /// missing may have been installed since, by Apply or by hand.
    func recheckDependencies() async {
        guard dependenciesTask == nil, case .missing = dependencies else { return }
        let ready = await Task.detached { DeveloperTools.isInstalled && Brew.isInstalled }.value
        if ready, dependenciesTask == nil { dependencies = .ready }
    }

    private func runDependencyInstall() async {
        let tools = await Task.detached { DeveloperTools.isInstalled }.value
        let brew = await Task.detached { Brew.isInstalled }.value
        if tools && brew { dependencies = .ready; return }
        if !tools {
            dependencies = .installing("Apple's developer tools: click Install when macOS asks, then wait a few minutes.")
            guard await ensureDeveloperTools() else {
                dependencies = .missing("Apple's developer tools are not installed (the macOS window was closed). GitHub sync and Homebrew need them.")
                return
            }
        }
        if !brew {
            dependencies = .installing("Homebrew: enter your Mac password when Ignition asks, then wait a few minutes.")
            let message = "Installing Homebrew, one moment…"
            if status == nil { status = message }
            let ok = await Task.detached(priority: .userInitiated) { Brew.installHomebrew(log: { _ in }) }.value
            if status == message { status = nil }
            guard ok else {
                dependencies = .missing(Privileged.cancelledByUser
                    ? "Homebrew is not installed: it needs your Mac password. Apps & Tools and Apply need Homebrew."
                    : "Homebrew could not be installed. Try again, or install it from brew.sh.")
                return
            }
        }
        dependencies = .ready
    }

    private var developerToolsTask: Task<Bool, Never>?

    /// Makes sure Apple's Command Line Tools are installed, with a readable note while it runs. Callers that arrive
    /// while the install is already running wait for the same one.
    func ensureDeveloperTools() async -> Bool {
        if AppPaths.isTestRun { return true }
        if await Task.detached(operation: { DeveloperTools.isInstalled }).value { return true }
        let task: Task<Bool, Never>
        var owner = false
        if let running = developerToolsTask {
            task = running
        } else {
            task = Task.detached(priority: .userInitiated) { DeveloperTools.install() }
            developerToolsTask = task
            owner = true
            if status == nil { status = DeveloperTools.waitMessage }
        }
        let ok = await task.value
        if owner {
            developerToolsTask = nil
            if status == DeveloperTools.waitMessage { status = nil }
        }
        return ok
    }

    // MARK: Navigation

    var canGoBack: Bool { !path.isEmpty || historyIndex > 0 }
    var canGoForward: Bool { historyIndex < history.count - 1 }

    func navigate(to new: Destination?) {
        guard let new, new != destination else { return }
        history = Array(history.prefix(historyIndex + 1)) + [new]
        historyIndex = history.count - 1
        path = []
        destination = new
    }

    func goBack() {
        if !path.isEmpty { path.removeLast(); return }
        guard historyIndex > 0 else { return }
        historyIndex -= 1
        destination = history[historyIndex]
    }

    func goForward() {
        guard canGoForward else { return }
        historyIndex += 1
        path = []
        destination = history[historyIndex]
    }

    // MARK: Profiles

    /// With a single profile that was never named, items are simply "saved"; profile names and pickers appear once it was
    /// converted to a profile, or there is a second one.
    var simpleMode: Bool { profileNames.count <= 1 && profiles[mainProfile]?.main != true }
    /// The profile everything started with. Until it gets a name of its own it is stored as "default" and shown as "Saved".
    var mainProfile: String { profileNames.first ?? "default" }
    /// How a profile is named in a sentence ("Remove from Work", or "Remove from your setup" in simple mode).
    func title(of name: String) -> String { simpleMode ? "your setup" : name.capitalized }
    /// A profile's name on a chip or button ("Work", or "Saved" in simple mode).
    func label(of name: String) -> String { simpleMode ? "Saved" : name.capitalized }

    /// Profiles from the bottom layer to the top: the main one first, then the others in the order set on the Profiles page
    /// (alphabetical until it was set). The top one wins.
    var orderedProfiles: [String] {
        cached("ordered-profiles") {
            var order = device.profileOrder.filter { profiles[$0] != nil && $0 != mainProfile }
            let rest = profileNames.filter { $0 != mainProfile && !order.contains($0) }
            order += rest.sorted()
            // Once the order was set by hand it holds every profile, the main one too.
            if device.profileOrder.contains(mainProfile) {
                var full: [String] = []
                for name in device.profileOrder where profiles[name] != nil && !full.contains(name) { full.append(name) }
                return full + ([mainProfile] + order).filter { !full.contains($0) }
            }
            return [mainProfile] + order
        }
    }

    /// The picked profiles in layering order.
    func resolve(_ names: [String]) -> [String] {
        let wanted = Set(names)
        return orderedProfiles.filter { wanted.contains($0) && profiles[$0] != nil }
    }

    /// Puts a profile where another one stands (dragged there on the Profiles page).
    func moveProfile(_ name: String, to index: Int) {
        var order = orderedProfiles
        guard let from = order.firstIndex(of: name), from != index else { return }
        order.remove(at: from)
        order.insert(name, at: min(index, order.count))
        device.profileOrder = order
        saveDevice()
    }

    /// Which profiles list each software item and which ignore it, by item key (`cask:slack`, `mas:497799835`…),
    /// the profiles on this Mac first. Rows ask this for their pills on every redraw, so it is built once per change.
    var membership: (listing: [String: [String]], ignoring: [String: [String]]) {
        cached("membership") {
            let order = viewLayers + profileNames.filter { !viewLayers.contains($0) }
            var listing: [String: [String]] = [:], ignoring: [String: [String]] = [:]
            for name in order {
                guard let pk = profiles[name]?.packages else { continue }
                var keys = pk.casks.map { "cask:\($0.name)" } + pk.brews.map { "formula:\($0.name)" }
                keys += pk.mas.map { "mas:\($0.id)" } + pk.vscode.map { "vscode:\($0.name)" } + pk.manual.map { "manual:\($0.name)" }
                keys += pk.github.map { "github:\($0.name)" }
                for (tool, entries) in pk.extensions { keys += entries.map { "plugin:\(tool):\($0.name)" } }
                for key in Set(keys) { listing[key, default: []].append(name) }
                for key in Set(pk.ignored.map(\.key)) { ignoring[key, default: []].append(name) }
            }
            return (listing, ignoring)
        }
    }
    /// Every profile's look (name, color, icon, on this Mac or not), for views that draw chips from plain values.
    var looks: [String: ProfileLook] {
        cached("looks") { Dictionary(profileNames.map { ($0, look(of: $0)) }, uniquingKeysWith: { a, _ in a }) }
    }
    func look(of name: String) -> ProfileLook {
        ProfileLook(name: name, title: title(of: name), label: label(of: name), symbol: symbol(of: name),
                    icon: icon(of: name), palette: profileColor(of: name), onMac: layers.contains(name))
    }
    /// The order `membership` lists profiles in.
    var membershipOrder: [String] { cached("membershipOrder") { viewLayers + profileNames.filter { !viewLayers.contains($0) } } }

    /// What is switched on for this Mac, in layering order.
    var layers: [String] { cached("layers") { resolve(device.activeProfiles) } }
    /// Same, plus the profile being edited (which may not be on this Mac).
    var viewLayers: [String] { cached("viewLayers") { resolve(device.activeProfiles + [device.editingProfile]) } }
    var editingIsActive: Bool { layers.contains(device.editingProfile) }
    var activeProfiles: [Profile] { layers.compactMap { profiles[$0] } }
    /// The color of a profile: its own choice, else one picked by position.
    func profileColor(of name: String) -> ProfileColor {
        if let raw = profiles[name]?.color, let chosen = ProfileColor(rawValue: raw) { return chosen }
        let index = profileNames.firstIndex(of: name) ?? 0
        return ProfileColor.allCases[index % ProfileColor.allCases.count]
    }

    func color(of name: String) -> Color { profileColor(of: name).color }

    /// SF Symbol of a profile, or nil when its name should be shown.
    func icon(of name: String) -> String? {
        guard let icon = profiles[name]?.icon, !icon.isEmpty else { return nil }
        return icon
    }

    /// The symbol that stands for a profile in menus: its icon, else its first letter.
    func symbol(of name: String) -> String {
        if let icon = icon(of: name) { return icon }
        let letter = name.lowercased().folding(options: .diacriticInsensitive, locale: nil).prefix(1)
        return letter.first.map { $0.isASCII && ($0.isLetter || $0.isNumber) } == true ? "\(letter).circle" : "circle"
    }

    func setIcon(_ symbol: String?, of name: String) {
        guard var p = profiles[name] else { return }
        p.icon = symbol
        profiles[name] = p
        persist(name)
    }

    /// Chooses whether a tracked dotfile is copied into the home folder instead of linked
    /// (some apps ignore symlinks, e.g. keyboard layouts). Turning it off clears every profile.
    /// Linked or copied, for every profile that has the file (they share the choice).
    func setCopy(_ relativePath: String, copy: Bool, inEach owners: [String]) {
        for name in profileNames {
            guard var p = profiles[name] else { continue }
            let had = p.copyFiles.contains(relativePath)
            let wants = copy && owners.contains(name)
            guard had != wants else { continue }
            p.copyFiles.removeAll { $0 == relativePath }
            if wants { p.copyFiles.append(relativePath) }
            profiles[name] = p
            persist(name)
        }
    }

    func setCopy(_ relativePath: String, copy: Bool, in owner: String) {
        for name in profileNames {
            guard var p = profiles[name] else { continue }
            let had = p.copyFiles.contains(relativePath)
            let wants = copy && name == owner
            guard had != wants else { continue }
            p.copyFiles.removeAll { $0 == relativePath }
            if wants { p.copyFiles.append(relativePath) }
            profiles[name] = p
            persist(name)
        }
    }

    func setColor(_ color: ProfileColor, of name: String) {
        guard var p = profiles[name] else { return }
        p.color = color.rawValue
        profiles[name] = p
        persist(name)
    }

    /// What gets applied to this Mac.
    var effective: Profile { cached("effective") { Profile.merged(activeProfiles) } }
    /// What the settings pages show (includes a profile that is only being edited).
    var viewEffective: Profile { cached("viewEffective") { Profile.merged(viewLayers.compactMap { profiles[$0] }) } }

    /// Nothing depends on another profile now, but the last one that is on cannot be switched off.
    func requiredBy(_ name: String) -> [String] {
        layers == [name] ? [name] : []
    }
    var editing: Profile {
        get { profiles[device.editingProfile] ?? Profile() }
        set { profiles[device.editingProfile] = newValue; persist(device.editingProfile) }
    }

    func reloadProfiles() {
        var loaded: [String: Profile] = [:]
        var unreadable: [String] = []
        for name in ConfigStore.profileNames() {
            do { loaded[name] = try ConfigStore.loadProfile(name) }
            catch { unreadable.append("• \(name): \(Self.readableReason(error))") }
        }
        // A profile that cannot be read stays out of the app, so it can never be overwritten by an empty one.
        profiles = loaded
        someUnreadable = !unreadable.isEmpty
        profileNames = sortedProfileNames()
        // One that was renamed on another Mac: this Mac goes on with it under its new name.
        func today(_ name: String) -> String {
            loaded[name] != nil ? name : loaded.first { $0.value.formerNames.contains(name) }?.key ?? name
        }
        device.activeProfiles = device.activeProfiles.map(today)
        device.profileOrder = device.profileOrder.map(today)
        device.editingProfile = today(device.editingProfile)
        for (name, profile) in loaded where !profile.formerNames.isEmpty {
            Dotfiles.followRename(of: name, from: profile.formerNames)
        }
        if !unreadable.isEmpty {
            errorMessage = "Some profiles could not be read and are left untouched:\n" + unreadable.joined(separator: "\n")
        }
        device.activeProfiles = device.activeProfiles.filter { profileNames.contains($0) }
        if device.activeProfiles.isEmpty {
            device.activeProfiles = [mainProfile]
        }
        if !profileNames.contains(device.editingProfile) {
            device.editingProfile = layers.last ?? mainProfile
        }
        saveDevice()
        syncIcons()
        refreshChanges()
    }

    /// The bottom layer first, then alphabetical.
    private func sortedProfileNames() -> [String] {
        let names = ConfigStore.profileNames().filter { profiles[$0] != nil }
        guard let main = names.first(where: { profiles[$0]?.main == true }) else { return names }
        return [main] + names.filter { $0 != main }
    }

    private static func readableReason(_ error: Error) -> String {
        if let decoding = error as? DecodingError {
            switch decoding {
            case .dataCorrupted(let c), .typeMismatch(_, let c), .valueNotFound(_, let c), .keyNotFound(_, let c):
                return c.debugDescription
            @unknown default: break
            }
        }
        return error.localizedDescription
    }

    func persist(_ name: String) {
        guard let profile = profiles[name] else { return }
        do { try ConfigStore.saveProfile(profile, name: name) }
        catch { errorMessage = error.localizedDescription }
        syncIcons()
        refreshChanges()
    }

    /// Keeps the saved app icons (Dock and login apps of every profile) up to date, and deletes the ones nothing uses.
    func syncIcons() {
        iconsTask?.cancel()
        iconsTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, !profiles.isEmpty, !someUnreadable else { return }
            var names: [String] = []
            // Where the app is, by exactly its name: a guess could save another app's icon under this one's name.
            var known: [String: String] = [:]
            for item in menuBar?.items ?? [] { if let path = item.path { known[AppIconStore.key(item.name)] = path } }
            for profile in profiles.values {
                for item in profile.dock ?? [] where item.kind == .app {
                    names.append(item.title)
                    let path = expandTilde(item.path ?? "")
                    if FileManager.default.fileExists(atPath: path) { known[AppIconStore.key(item.title)] = path }
                }
                names += profile.startup.apps
                names += profile.menuBarApps.keys
                // The software lists: Homebrew apps by token, App Store and other apps by name.
                let listed = profile.packages.casks.map(\.name) + profile.packages.mas.map(\.name) + profile.packages.manual.map(\.name)
                for name in listed where known[AppIconStore.key(name)] == nil {
                    if let path = AppIconIndex.exactPath(for: name) { known[AppIconStore.key(name)] = path }
                }
                names += listed
            }
            let wanted = names, paths = known
            let changed = await Task.detached(priority: .utility) {
                AppIconStore.sync(apps: wanted.map { (name: $0, path: paths[AppIconStore.key($0)] ?? Setup.appPath(named: $0)) })
            }.value
            if changed { iconRevision += 1 }
        }
    }

    /// How a typed profile name is stored.
    nonisolated static func profileSlug(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    /// `active`: this Mac uses it from now on.
    @discardableResult
    func createProfile(_ name: String, color: ProfileColor? = nil, icon: String? = nil, active: Bool = false) -> Bool {
        let slug = Self.profileSlug(name)
        guard !slug.isEmpty, profiles[slug] == nil else { return false }
        var profile = Profile()
        profile.color = color?.rawValue
        profile.icon = icon
        profiles[slug] = profile
        persist(slug)
        profileNames = sortedProfileNames()
        if active, !device.activeProfiles.contains(slug) {
            device.activeProfiles.append(slug)
            saveDevice()
            refreshLive()
        }
        return true
    }

    /// Gives a profile another name. Macs that follow the old name follow the new one once they have the change.
    @discardableResult
    func renameProfile(_ old: String, to newName: String) -> Bool {
        let slug = Self.profileSlug(newName)
        guard var profile = profiles[old], !slug.isEmpty else { return false }
        guard slug != old else { return true }
        guard profiles[slug] == nil else { return false }
        do {
            try ConfigStore.renameProfile(old, to: slug)
            profile.formerNames = (profile.formerNames + [old]).filter { $0 != slug }
            if old == mainProfile { profile.main = true }
            try ConfigStore.saveProfile(profile, name: slug)
        } catch {
            errorMessage = error.localizedDescription
        }
        reloadProfiles()
        return profiles[slug] != nil
    }

    /// From one setup that is just "saved" to profiles: what is saved becomes a profile with a name. More come later.
    func startProfiles(main: ProfileDraft) -> Bool {
        guard renameProfile(mainProfile, to: main.name) else { return false }
        // Named on purpose, even when the name is the one it already had ("Default").
        updateProfile(mainProfile) { $0.main = true }
        setColor(main.color, of: mainProfile)
        setIcon(main.icon, of: mainProfile)
        return true
    }

    /// Puts one profile into another: everything it has is added to `target` (where both set the same thing, the one
    /// lower in the list wins, as always), its files move along, and it is removed. Macs that followed it follow `target`.
    func mergeProfile(_ source: String, into target: String) -> Bool {
        guard source != target, source != mainProfile, let s = profiles[source], let t = profiles[target] else { return false }
        let order = orderedProfiles
        let sourceIsHigher = (order.firstIndex(of: source) ?? 0) > (order.firstIndex(of: target) ?? 0)
        var merged = Profile.merged(sourceIsHigher ? [t, s] : [s, t])
        merged.color = t.color; merged.icon = t.icon; merged.main = t.main
        // What either one ignored stays ignored (Profile.merged is about what to install, so it leaves these out).
        for item in t.packages.ignored + s.packages.ignored where !merged.packages.ignored.contains(where: { $0.key == item.key }) {
            merged.packages.ignored.append(item)
        }
        merged.formerNames = t.formerNames + [source] + s.formerNames
        do {
            // The source goes last, once everything it had is safely in the target.
            try Dotfiles.copyFiles(of: source, into: target, overwrite: sourceIsHigher)
            try ConfigStore.saveProfile(merged, name: target)
            try ConfigStore.deleteProfile(source)
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        device.profileOrder.removeAll { $0 == source }
        device.activeProfiles = device.activeProfiles.map { $0 == source ? target : $0 }
        var seen = Set<String>()
        device.activeProfiles = device.activeProfiles.filter { seen.insert($0).inserted }
        if device.editingProfile == source { device.editingProfile = target }
        reloadProfiles()
        refreshLive()
        return true
    }

    /// Back to one plain "Saved" setup: the only profile is stored under its first name again, without profile names.
    func backToSaved() {
        guard profileNames.count == 1, renameProfile(mainProfile, to: "default") else { return }
        updateProfile(mainProfile) { $0.main = false }
    }

    func deleteProfile(_ name: String) {
        guard name != mainProfile else { return }
        device.profileOrder.removeAll { $0 == name }
        do { try ConfigStore.deleteProfile(name) } catch { errorMessage = error.localizedDescription }
        device.activeProfiles.removeAll { $0 == name }
        reloadProfiles()
    }

    /// More than one profile and none was ever switched on or off here: worth asking which ones this Mac follows.
    var needsProfileChoice: Bool { !simpleMode && profileNames.count > 1 && !device.profilesChosen }

    func toggleActive(_ name: String) {
        device.profilesChosen = true
        if let idx = device.activeProfiles.firstIndex(of: name) {
            guard device.activeProfiles.count > 1 else { return }
            device.activeProfiles.remove(at: idx)
        } else {
            device.activeProfiles.append(name)
        }
        saveDevice()
        refreshLive()
    }

    func saveDevice() {
        device.configFolder = AppPaths.normalizeFolder(device.configFolder)
        ConfigStore.saveDevice(device)
    }

    // MARK: Preferences

    /// Re-reads what this Mac has for every setting, in the background (a few of them need commands).
    func refreshLive() {
        liveTask?.cancel()
        liveTask = Task { await reloadLive() }
    }

    /// Same, for callers that need the result before going on (the Apply plan).
    func reloadLive() async {
        let (values, managed) = await Task.detached(priority: .userInitiated) { () -> ([String: PrefValue], Set<String>) in
            var out: [String: PrefValue] = [:]
            var forced = Set<String>()
            for def in PreferenceCatalog.all {
                if let v = DefaultsService.read(def) { out[def.id] = v }
                if DefaultsService.isManaged(def) { forced.insert(def.id) }
            }
            return (out, forced)
        }.value
        guard !Task.isCancelled else { return }
        if managed != managedPrefs { managedPrefs = managed }
        var merged = values
        // The preference cache can lag behind a write we just made; trust our own write briefly.
        for (id, entry) in lastWritten where Date().timeIntervalSince(entry.1) < 5 { merged[id] = entry.0 }
        live = merged
        await refreshMenuBar()
    }

    /// The value a setting starts with when you add it to a profile: what this Mac has now,
    /// else the macOS default.
    func initialValue(_ def: PreferenceDef) -> PrefValue {
        if let v = live[def.id] { return v }
        if let v = def.osDefault { return v }
        switch def.control {
        case .toggle: return .bool(false)
        case .picker(let options): return options.first?.value ?? .int(0)
        case .slider(let range, _, _): return .int(Int(range.lowerBound))
        case .text: return .string("")
        }
    }

    /// What this Mac has right now.
    func liveValue(_ def: PreferenceDef) -> PrefValue? { live[def.id] ?? def.osDefault }

    struct PendingChange: Identifiable {
        let def: PreferenceDef
        let from: PrefValue?
        let to: PrefValue
        var id: String { def.id }
    }

    /// Settings where this Mac differs from what the switched-on profiles plan.
    var pending: [PendingChange] {
        effective.preferences.compactMap { id, value in
            if managedPrefs.contains(id) { return nil }
            guard let def = PreferenceCatalog.byID[id], liveValue(def) != value else { return nil }
            return PendingChange(def: def, from: liveValue(def), to: value)
        }
        .sorted { ($0.def.category.title, $0.def.title) < ($1.def.category.title, $1.def.title) }
    }

    /// Stable fingerprint of everything the switched-on profiles plan for this Mac.
    var planFingerprint: String { cached("fingerprint") { makeFingerprint() } }

    /// Fingerprint of every profile (not only the ones on this Mac): what a backup file holds.
    var profilesFingerprint: String {
        cached("profilesFingerprint") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var hash: UInt64 = 14_695_981_039_346_656_037
            for name in profileNames {
                for byte in Data(name.utf8) + ((try? encoder.encode(profiles[name])) ?? Data()) {
                    hash ^= UInt64(byte); hash = hash &* 1_099_511_628_211
                }
            }
            return String(hash, radix: 16)
        }
    }

    /// The setup was edited after the last backup (or restore).
    var changedSinceBackup: Bool { AppPaths.defaults.string(forKey: "lastBackupFingerprint") != profilesFingerprint }

    private func makeFingerprint() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(effective)) ?? Data()
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in data { hash ^= UInt64(byte); hash = hash &* 1_099_511_628_211 }
        return String(hash, radix: 16)
    }

    /// The plan was edited (or never applied) since the last Apply.
    var needsApply: Bool {
        // The Apply page works out exactly what it would do; when it has looked at the
        // current plan, trust it so the toolbar and the page never disagree.
        if let check = planCheck, check.fingerprint == planFingerprint { return check.count > 0 }
        return device.lastApplied == nil || device.lastAppliedPlan != planFingerprint || !pending.isEmpty
    }

    /// Installed things that no profile lists (shown as the badge on Installed).
    func unplannedCount(store: BrewStore) -> Int {
        let brew = store.installed.filter { store.isUnassigned($0.ref, state: self) }.count
        let mas = store.masEntries.filter { store.isUnassigned(.mas($0.id, $0.name), state: self) }.count
        let other = store.otherApps.filter { store.isUnassigned(.manual($0.name), state: self) }.count
        return brew + mas + other
    }

    func markApplied() {
        device.lastApplied = Date()
        device.lastAppliedPlan = planFingerprint
        saveDevice()
    }

    /// Profiles in layering order, then the ones that are not on this Mac.
    var allProfilesOrdered: [String] {
        cached("ordered") { layers + profileNames.filter { !layers.contains($0) } }
    }

    /// Every profile that sets this preference: the ones on this Mac first (last one wins here).
    func origins(for def: PreferenceDef) -> [PrefOrigin] {
        allProfilesOrdered.compactMap { name in
            guard let value = profiles[name]?.preferences[def.id] else { return nil }
            let unsaved = connected && committed[name]?.preferences[def.id] != value
            return PrefOrigin(profile: name, value: value, unsaved: unsaved, active: layers.contains(name))
        }
    }

    func isPlanned(_ def: PreferenceDef) -> Bool { !origins(for: def).isEmpty }

    /// The entry a row's main control edits: the winner on this Mac, else the last profile that has it.
    func controlOrigin(for def: PreferenceDef) -> PrefOrigin? {
        let all = origins(for: def)
        return all.last(where: \.active) ?? all.last
    }

    /// Settings in a category that this Mac changed and the setup does not have yet (the sidebar badge).
    func unsavedCount(in category: PrefCategory) -> Int {
        PreferenceCatalog.defs(in: category).filter { isChangedHere($0) && !isPlanned($0) }.count
            + (category == MenuBarSettings.category ? unsavedHiddenMenuBarApps.count : 0)
    }

    func savedCount(in category: PrefCategory) -> Int {
        PreferenceCatalog.defs(in: category).filter { isPlanned($0) }.count
    }

    /// Human readable value ("Genie effect", "32 px", "On").
    func formatted(_ def: PreferenceDef, _ value: PrefValue?) -> String {
        guard let value else { return "not set" }
        switch def.control {
        case .toggle: return value.boolValue == true ? "On" : "Off"
        case .picker(let options): return options.first { $0.value == value }?.label ?? value.description
        case .slider(_, _, let unit):
            if let d = value.doubleValue, case .double? = def.osDefault { return String(format: "%.1f", d) + unit }
            return "\(value.intValue ?? 0)" + (unit.isEmpty ? "" : " " + unit)
        case .text: return value.stringValue?.isEmpty == false ? value.stringValue! : "–"
        }
    }

    func defaultText(_ def: PreferenceDef) -> String {
        def.osDefault == nil ? "decided by macOS" : formatted(def, def.osDefault)
    }

    /// Plans a value in a profile. The Mac only changes when you Apply.
    func set(_ def: PreferenceDef, to value: PrefValue, in profileName: String) {
        guard var profile = profiles[profileName] else { return }
        profile.preferences[def.id] = value
        profiles[profileName] = profile
        persist(profileName)
    }

    /// Changes a profile and saves it (creating the profile first when there is none yet).
    func updateProfile(_ name: String, _ change: (inout Profile) -> Void) {
        guard var p = profiles[name] else { return }
        change(&p)
        profiles[name] = p
        persist(name)
    }

    /// Plans several values in one profile with a single write ("Save All").
    func set(_ values: [(PreferenceDef, PrefValue)], in profileName: String) {
        guard var profile = profiles[profileName], !values.isEmpty else { return }
        for (def, value) in values { profile.preferences[def.id] = value }
        profiles[profileName] = profile
        persist(profileName)
    }

    /// Removes this profile's value for a setting (the one a pill stands for).
    func remove(_ def: PreferenceDef, from name: String) {
        guard var profile = profiles[name] else { return }
        profile.preferences[def.id] = nil
        profiles[name] = profile
        persist(name)
    }

    /// Changes the Mac itself, right now (like System Settings). Profiles are not touched.
    func applyLive(_ def: PreferenceDef, _ value: PrefValue) {
        let r = DefaultsService.write(def, value)
        if !r.ok { errorMessage = DefaultsService.failureMessage(def, r); return }
        live[def.id] = value
        lastWritten[def.id] = (value, Date())
        scheduleRestart(def.restart)
    }

    // MARK: Menu bar apps

    func refreshMenuBar() async {
        let access = await Task.detached(priority: .utility) { MenuBarStore.access() }.value
        // Switches that are still on their way to macOS keep what was clicked.
        guard pendingMenuBar.isEmpty else { return }
        if menuBar != access { menuBar = access }
    }

    /// Saved menu bar apps Ignition cannot switch itself: all of them without access to the list, else the ones macOS
    /// does not list yet.
    var menuBarByHand: [String: MenuBarVisibility] {
        guard let menuBar else { return [:] }
        guard let items = menuBar.items else { return effective.menuBarApps.filter { MenuBarStore.isInstalled($0.key) } }
        return Dictionary(uniqueKeysWithValues: MenuBarStore.notListedYet(effective.menuBarApps, in: items).map { ($0, .hidden) })
    }

    /// Apps hidden on this Mac that nothing saved says anything about. (Allowed is what macOS starts with.)
    var unsavedHiddenMenuBarApps: [MenuBarItem] {
        (menuBar?.items ?? []).filter { $0.path != nil && $0.visibility == .hidden && menuBarOrigins(of: $0.name).isEmpty }
    }

    /// Every profile that says whether this app shows in the menu bar: the ones on this Mac first (the last one wins).
    func menuBarOrigins(of name: String) -> [(profile: String, key: String, visibility: MenuBarVisibility)] {
        allProfilesOrdered.compactMap { profile in
            (profiles[profile]?.menuBarApps ?? [:])
                .first { $0.key.caseInsensitiveCompare(name) == .orderedSame }
                .map { (profile, $0.key, $0.value) }
        }
    }

    /// Nil takes the app out of the profile.
    func setMenuBar(_ name: String, _ visibility: MenuBarVisibility?, in profile: String) {
        updateProfile(profile) { p in
            let key = p.menuBarApps.keys.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
            p.menuBarApps[key] = visibility
        }
    }

    func saveMenuBar(_ items: [MenuBarItem], in profile: String) {
        updateProfile(profile) { p in for item in items { p.menuBarApps[item.name] = item.visibility } }
    }

    /// Shows or hides an app on this Mac right now (like System Settings). Control Center restarts once for switches
    /// clicked one after the other.
    func applyMenuBarLive(_ item: MenuBarItem, _ visibility: MenuBarVisibility) {
        guard var items = menuBar?.items, let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].visibility = visibility
        menuBar = .items(items)
        pendingMenuBar[item.bundleID] = visibility == .allowed
        menuBarTask?.cancel()
        menuBarTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            let changes = self.pendingMenuBar
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do { try MenuBarStore.set(changes); return nil } catch { return error.localizedDescription }
            }.value
            // What was clicked meanwhile is the next round's.
            self.pendingMenuBar = self.pendingMenuBar.filter { changes[$0.key] != $0.value }
            if let failure { self.errorMessage = failure }
            await self.refreshMenuBar()
        }
    }

    /// Takes the setting out of every profile (the plan goes back to the macOS default).
    func reset(_ def: PreferenceDef) {
        for name in profileNames where profiles[name]?.preferences[def.id] != nil { remove(def, from: name) }
    }

    /// Stepper clicks come in bursts; restart Dock/Finder once things settle.
    private func scheduleRestart(_ processes: [ProcessToRestart]) {
        guard !processes.isEmpty else { return }
        pendingRestart.formUnion(processes)
        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, let self else { return }
            let pending = self.pendingRestart
            self.pendingRestart = []
            DefaultsService.restart(pending)
        }
    }

    // MARK: Sync

    var sync: GitSync? {
        guard !device.repository.isEmpty, !token.isEmpty else { return nil }
        return GitSync(repository: device.repository, token: token, deviceName: device.deviceName,
                       branch: device.branch, configFolder: device.configFolder)
    }

    var syncKind: SyncKind {
        if sync == nil { return .unconfigured }
        if !connected { return .notConnected }
        return syncInfo?.kind ?? .upToDate
    }

    func saveCredentials() {
        Keychain.save(token, account: "github-token")
        saveDevice()
    }

    /// Local only (no network), used after every edit. Runs git in the background and coalesces bursts of edits.
    func refreshChanges() {
        changesTask?.cancel()
        guard connected, let sync else { changedFiles = []; changeCount = 0; return }
        changesTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            // A profile file that only differs in formatting (same content once read) is not a
            // change worth saving, and the change list could not show anything for it anyway.
            let files = await Task.detached(priority: .utility) {
                sync.changedFiles().filter { path in
                    if sync.isIcon(path) { return false }
                    guard path.hasSuffix("/profile.json"), path.contains("/profiles/"),
                          let now = sync.fileData(path, at: .working), let before = sync.fileData(path, at: .head),
                          let a = try? ConfigStore.profile(from: now),
                          let b = try? ConfigStore.profile(from: before) else { return true }
                    return a != b
                }
            }.value
            guard !Task.isCancelled else { return }
            changedFiles = files
            syncInfo?.changedFiles = files
            updateChangeCount()
        }
    }

    /// Counts the changes the way the change list shows them (a setting, an app, a Dock item…).
    func updateChangeCount() {
        changeCountTask?.cancel()
        guard connected, let sync else { changeCount = 0; return }
        let folder = AppPaths.normalizeFolder(device.configFolder)
        changeCountTask = Task {
            let deltas = await Task.detached { AppState.loadDeltas(sync: sync, side: .mine, folder: folder) }.value
            guard !Task.isCancelled else { return }
            changeCount = deltas.flatMap { planChanges($0) }.count
        }
    }

    /// Compares with GitHub (fetches) and refreshes what each setting says about being saved.
    func checkSync(fetch: Bool = true) async {
        guard connected, let sync else { syncInfo = nil; return }
        checking = true
        defer { checking = false }
        let names = profileNames
        let folder = AppPaths.normalizeFolder(device.configFolder)
        let result = await Task.detached(priority: .utility) { () -> (SyncInfo, [String], [String: Profile]) in
            let info = sync.check(fetch: fetch)
            var saved: [String: Profile] = [:]
            for name in names {
                if let data = sync.committedFile("\(folder)/profiles/\(name)/profile.json"),
                   let profile = try? ConfigStore.profile(from: data) {
                    saved[name] = profile
                }
            }
            return (info, sync.log(), saved)
        }.value
        syncInfo = result.0
        refreshChanges()   // takes the changed files from git, minus formatting-only rewrites, and counts the changes
        commits = result.1
        committed = result.2
    }

    func connect() async {
        saveCredentials()
        guard let sync else { errorMessage = "Enter the repository and the access token first."; return }
        // git comes with Apple's developer tools: wait for them (already installing since launch) instead of failing.
        busy = true
        let haveTools = await ensureDeveloperTools()
        busy = false
        guard haveTools else {
            errorMessage = "Apple's developer tools must be installed first: GitHub sync uses them. Open the Overview and click Install, wait until it finishes, then connect again."
            return
        }
        await work("Connecting…") {
            let r = sync.connect()
            return r.ok ? nil : r.combined
        }
        connected = FileManager.default.fileExists(atPath: AppPaths.repo.appendingPathComponent(".git").path)
        // Just signed in: the Save & Sync page opens on GitHub (the backup file stays one click away).
        if connected, device.syncMode != "github" { device.syncMode = "github"; saveDevice() }
        let out = await Task.detached { sync.sync(push: false) }.value
        if case .failed(let m) = out, !m.isEmpty { errorMessage = m }
        if case .conflicts = out { navigate(to: .sync) }
        reloadProfiles()
        await checkSync()
        if connected, let next = afterConnect {
            afterConnect = nil
            showConnection = false
            navigate(to: next)
        }
    }

    /// The one button: does whatever the current state needs.
    func syncPrimary() async {
        guard sync != nil, connected else { navigate(to: .sync); showConnection = true; return }
        guard let info = syncInfo else { await checkSync(); return }
        switch info.kind {
        case .conflict:
            navigate(to: .sync)
            if !conflicts.isEmpty, conflicts.allSatisfy({ conflictChoices[$0.file] != nil }) {
                await finishConflicts(choices: conflictChoices)
            }
        case .upToDate, .error, .unconfigured, .notConnected: await checkSync()
        case .needsPull: await runSync(push: false)
        case .needsPush, .diverged: await runSync(push: true)
        }
    }

    func runSync(push: Bool) async {
        guard let sync else { return }
        busy = true
        status = push ? "Syncing with GitHub…" : "Pulling updates…"
        let outcome = await Task.detached(priority: .userInitiated) { sync.sync(push: push) }.value
        busy = false
        status = nil
        switch outcome {
        case .done: break
        case .conflicts: navigate(to: .sync)
        case .failed(let m): errorMessage = m
        }
        reloadProfiles()
        refreshLive()
        await checkSync(fetch: false)
    }

    func finishConflicts(choices: [String: Bool]) async {
        guard let sync else { return }
        busy = true
        status = "Finishing the merge…"
        let outcome = await Task.detached { () -> SyncOutcome in
            for (file, mine) in choices { sync.resolve(file, useMine: mine) }
            return sync.finishMerge()
        }.value
        busy = false
        status = nil
        if case .failed(let m) = outcome { errorMessage = m }
        conflictChoices = [:]
        conflicts = []
        reloadProfiles()
        refreshLive()
        await checkSync()
    }

    /// Reads the conflicted files and works out what each side changed since they diverged.
    func loadConflicts() async {
        guard let sync else { return }
        let folder = AppPaths.normalizeFolder(device.configFolder)
        let raw = await Task.detached { () -> [(file: String, base: String, mine: String, theirs: String)] in
            sync.conflicts().map { f in
                let v = sync.conflictVersions(f)
                return (f, sync.conflictBase(f), v.mine, v.theirs)
            }
        }.value
        conflicts = raw.map { item in
            var profile: String?
            var mine: [PlanChange] = [], theirs: [PlanChange] = []
            let marker = folder + "/profiles/"
            if item.file.hasPrefix(marker), item.file.hasSuffix("/profile.json"),
               let name = item.file.dropFirst(marker.count).split(separator: "/").first.map(String.init) {
                profile = name
                func decode(_ text: String) -> Profile? { text.data(using: .utf8).flatMap { try? ConfigStore.profile(from: $0) } }
                let base = decode(item.base)
                if let m = decode(item.mine) { mine = planChanges(ProfileDelta(name: name, old: base, new: m, dotfiles: [])) }
                if let t = decode(item.theirs) { theirs = planChanges(ProfileDelta(name: name, old: base, new: t, dotfiles: [])) }
            }
            return ConflictInfo(file: item.file, profile: profile, mine: mine, theirs: theirs,
                                mineText: item.mine, theirsText: item.theirs)
        }
        conflictChoices = conflictChoices.filter { key, _ in conflicts.contains { $0.file == key } }
    }

    func abortMerge() async {
        guard let sync else { return }
        await Task.detached { sync.abortMerge() }.value
        conflictChoices = [:]
        conflicts = []
        reloadProfiles()
        await checkSync(fetch: false)
    }

    var hasConfig: Bool { !profileNames.isEmpty }

    /// Runs blocking work off the main actor and reports errors.
    func work(_ message: String, _ body: @escaping @Sendable () -> String?) async {
        busy = true
        status = message
        let error = await Task.detached(priority: .userInitiated) { body() }.value
        busy = false
        status = nil
        if let error, !error.isEmpty { errorMessage = error }
    }
}
