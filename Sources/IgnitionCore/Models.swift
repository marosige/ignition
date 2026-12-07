import Foundation

// MARK: - Preference values

public enum PrefValue: Codable, Equatable, Hashable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(Bool.self) { self = .bool(v); return }
        if let v = try? c.decode(Int.self) { self = .int(v); return }
        if let v = try? c.decode(Double.self) { self = .double(v); return }
        if let v = try? c.decode(String.self) { self = .string(v); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported preference value")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        }
    }

    public var boolValue: Bool? {
        switch self {
        case .bool(let v): return v
        case .int(let v): return v != 0
        default: return nil
        }
    }
    public var intValue: Int? {
        switch self {
        case .int(let v): return v
        case .double(let v): return Int(v)
        case .bool(let v): return v ? 1 : 0
        default: return nil
        }
    }
    public var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        default: return nil
        }
    }
    public var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }
    public var description: String {
        switch self {
        case .bool(let v): return v ? "true" : "false"
        case .int(let v): return String(v)
        case .double(let v): return String(v)
        case .string(let v): return v
        }
    }
}

// MARK: - Dock

/// How a Dock folder opens, mirroring the `dockutil --display / --view / --sort` options.
public enum DockFolderDisplay: String, Codable, CaseIterable, Identifiable {
    case stack, folder
    public var id: String { rawValue }
    public var label: String { self == .stack ? "Stack" : "Folder" }
}

public enum DockFolderView: String, Codable, CaseIterable, Identifiable {
    case auto, fan, grid, list
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public enum DockFolderSort: String, Codable, CaseIterable, Identifiable {
    case name, dateadded, datemodified, datecreated, kind
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .name: "Name"
        case .dateadded: "Date Added"
        case .datemodified: "Date Modified"
        case .datecreated: "Date Created"
        case .kind: "Kind"
        }
    }
}

public struct DockItem: Codable, Equatable, Identifiable, Hashable {
    /// `spacer` is the small one (the original); `largeSpacer` is the full-size gap.
    public enum Kind: String, Codable { case app, spacer, largeSpacer, folder }
    public var id = UUID()
    public var kind: Kind
    public var path: String?
    /// Folder options (nil = the default: stack, fan, date added).
    public var display: DockFolderDisplay?
    public var view: DockFolderView?
    public var sort: DockFolderSort?

    enum CodingKeys: String, CodingKey { case kind, path, display, view, sort }

    public init(kind: Kind, path: String? = nil) {
        self.kind = kind
        self.path = path
    }

    /// Two items are equal when they say the same thing; the `id` is made up fresh every time a
    /// profile is read, so it must not count.
    public static func == (a: DockItem, b: DockItem) -> Bool {
        a.kind == b.kind && a.path == b.path && a.display == b.display && a.view == b.view && a.sort == b.sort
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(path)
        hasher.combine(display)
        hasher.combine(view)
        hasher.combine(sort)
    }

    public var folderDisplay: DockFolderDisplay { display ?? .stack }
    public var folderView: DockFolderView { view ?? .fan }
    public var folderSort: DockFolderSort { sort ?? .dateadded }

    public var title: String {
        guard let path else { return kind == .largeSpacer ? "Large spacer" : "Small spacer" }
        return ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}

public struct SidebarItem: Codable, Equatable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public var path: String

    enum CodingKeys: String, CodingKey { case name, path }

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }

    /// Content only: the `id` is made up fresh every time a profile is read.
    public static func == (a: SidebarItem, b: SidebarItem) -> Bool { a.name == b.name && a.path == b.path }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(path)
    }
}

public struct DirectorySpec: Codable, Equatable, Identifiable, Hashable {
    public var id = UUID()
    public var path: String
    public var comment: String?

    enum CodingKeys: String, CodingKey { case path, comment }

    public init(path: String, comment: String? = nil) {
        self.path = path
        self.comment = comment
    }

    /// Content only: the `id` is made up fresh every time a profile is read.
    public static func == (a: DirectorySpec, b: DirectorySpec) -> Bool { a.path == b.path && a.comment == b.comment }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(path)
        hasher.combine(comment)
    }
}

// MARK: - Packages

public struct PackageEntry: Codable, Equatable, Identifiable, Hashable {
    public var name: String
    public var comment: String?
    public var id: String { name }
    public init(name: String, comment: String? = nil) {
        self.name = name
        self.comment = comment
    }
}

public struct MasEntry: Codable, Equatable, Identifiable, Hashable {
    public var id: Int
    public var name: String
    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

/// Software a profile ignores: its key (`cask:slack`, `mas:497799835`, `manual:Zoom`) and its name for the change list.
public struct IgnoredItem: Codable, Equatable, Hashable {
    public var key: String
    public var title: String
    public init(key: String, title: String) { self.key = key; self.title = title }
}

public struct Packages: Codable, Equatable {
    public var taps: [String] = []
    public var brews: [PackageEntry] = []
    public var casks: [PackageEntry] = []
    public var mas: [MasEntry] = []
    public var vscode: [PackageEntry] = []
    /// Extensions and plugins of other tools (Cursor, IntelliJ IDEA, Android Studio…), by tool id.
    public var extensions: [String: [PackageEntry]] = [:]
    /// Apps that are neither in Homebrew nor in the App Store: remembered by name, installed by hand from the web.
    public var manual: [PackageEntry] = []
    /// Tools and apps installed straight from a public GitHub repository.
    public var github: [GitHubTool] = []
    /// Software this profile knows about and does not want: never installed by Apply, and not reported as "not in a
    /// profile" while the profile is on.
    public var ignored: [IgnoredItem] = []

    public init() {}

    enum CodingKeys: String, CodingKey { case taps, brews, casks, mas, vscode, extensions, manual, github, ignored }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        taps = try c.decodeIfPresent([String].self, forKey: .taps) ?? []
        brews = try c.decodeIfPresent([PackageEntry].self, forKey: .brews) ?? []
        casks = try c.decodeIfPresent([PackageEntry].self, forKey: .casks) ?? []
        mas = try c.decodeIfPresent([MasEntry].self, forKey: .mas) ?? []
        vscode = try c.decodeIfPresent([PackageEntry].self, forKey: .vscode) ?? []
        extensions = try c.decodeIfPresent([String: [PackageEntry]].self, forKey: .extensions) ?? [:]
        manual = try c.decodeIfPresent([PackageEntry].self, forKey: .manual) ?? []
        github = try c.decodeIfPresent([GitHubTool].self, forKey: .github) ?? []
        ignored = try c.decodeIfPresent([IgnoredItem].self, forKey: .ignored) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(taps, forKey: .taps)
        try c.encode(brews, forKey: .brews)
        try c.encode(casks, forKey: .casks)
        try c.encode(mas, forKey: .mas)
        try c.encode(vscode, forKey: .vscode)
        let used = extensions.filter { !$0.value.isEmpty }
        if !used.isEmpty { try c.encode(used, forKey: .extensions) }
        if !manual.isEmpty { try c.encode(manual, forKey: .manual) }
        if !github.isEmpty { try c.encode(github, forKey: .github) }
        if !ignored.isEmpty { try c.encode(ignored, forKey: .ignored) }
    }

    public var isEmpty: Bool {
        taps.isEmpty && brews.isEmpty && casks.isEmpty && mas.isEmpty && vscode.isEmpty && manual.isEmpty && github.isEmpty && ignored.isEmpty && extensions.values.allSatisfy(\.isEmpty)
    }
}

public struct Startup: Codable, Equatable {
    public var apps: [String] = []
    public var closeFinderWindows: Bool = false
    /// Apply removes login items of this Mac that are not in the list (default: leaves them alone).
    public var removeOthers: Bool = false
    public init() {}

    enum CodingKeys: String, CodingKey { case apps, closeFinderWindows, removeOthers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apps = try c.decodeIfPresent([String].self, forKey: .apps) ?? []
        closeFinderWindows = try c.decodeIfPresent(Bool.self, forKey: .closeFinderWindows) ?? false
        removeOthers = try c.decodeIfPresent(Bool.self, forKey: .removeOthers) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(apps, forKey: .apps)
        try c.encode(closeFinderWindows, forKey: .closeFinderWindows)
        if removeOthers { try c.encode(removeOthers, forKey: .removeOthers) }
    }
}

// MARK: - Menu bar apps

/// Whether an app may show its icon in the menu bar ("Allow in the Menu Bar" in System Settings).
public enum MenuBarVisibility: String, Codable, CaseIterable, Identifiable, Sendable {
    case allowed, hidden
    public var id: String { rawValue }
    public var label: String { self == .allowed ? "Allowed" : "Hidden" }
}

// MARK: - Profile

/// One layer of configuration (base, personal, work, ...). Lives in
/// `ignition/profiles/<name>/profile.json` in the config repo.
public struct Profile: Codable, Equatable {
    /// Version of the profile.json layout. A file written by a newer Ignition is refused
    /// instead of being half-read and then overwritten.
    public static let schemaVersion = 1

    /// Preference id (see `PreferenceCatalog`) to the value I want.
    public var preferences: [String: PrefValue] = [:]
    /// `nil` means "this profile does not touch the Dock layout".
    public var dock: [DockItem]?
    /// `nil` means "this profile does not touch the Finder sidebar".
    public var finderSidebar: [SidebarItem]?
    public var directories: [DirectorySpec] = []
    public var packages = Packages()
    public var startup = Startup()
    /// Dotfiles (paths relative to $HOME) that are copied instead of symlinked.
    public var copyFiles: [String] = []
    /// App name to whether it should be allowed in the menu bar. macOS does not let scripts
    /// change this, so Apply shows it as a checklist.
    public var menuBarApps: [String: MenuBarVisibility] = [:]
    /// Color name used for this profile's pills and icon (see ProfileColor in the app).
    public var color: String?
    /// SF Symbol shown instead of the profile name. Empty means the name is shown.
    public var icon: String?
    /// The bottom layer, whatever it is called (set once it was given a name of its own).
    public var main = false
    /// What it was called before: another Mac that still follows the old name goes on with this profile.
    public var formerNames: [String] = []

    public init() {}

    enum CodingKeys: String, CodingKey {
        case schema, preferences, dock, finderSidebar, directories, packages, startup, copyFiles, menuBarApps, color, icon, main, formerNames
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? 1
        guard schema <= Profile.schemaVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .schema, in: c,
                debugDescription: "This profile was saved by a newer version of Ignition (format \(schema)). Update Ignition.")
        }
        preferences = try c.decodeIfPresent([String: PrefValue].self, forKey: .preferences) ?? [:]
        dock = try c.decodeIfPresent([DockItem].self, forKey: .dock)
        finderSidebar = try c.decodeIfPresent([SidebarItem].self, forKey: .finderSidebar)
        directories = try c.decodeIfPresent([DirectorySpec].self, forKey: .directories) ?? []
        packages = try c.decodeIfPresent(Packages.self, forKey: .packages) ?? Packages()
        startup = try c.decodeIfPresent(Startup.self, forKey: .startup) ?? Startup()
        copyFiles = try c.decodeIfPresent([String].self, forKey: .copyFiles) ?? []
        menuBarApps = try c.decodeIfPresent([String: MenuBarVisibility].self, forKey: .menuBarApps) ?? [:]
        color = try c.decodeIfPresent(String.self, forKey: .color)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        main = try c.decodeIfPresent(Bool.self, forKey: .main) ?? false
        formerNames = try c.decodeIfPresent([String].self, forKey: .formerNames) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Profile.schemaVersion, forKey: .schema)
        try c.encode(preferences, forKey: .preferences)
        try c.encodeIfPresent(dock, forKey: .dock)
        try c.encodeIfPresent(finderSidebar, forKey: .finderSidebar)
        try c.encode(directories, forKey: .directories)
        try c.encode(packages, forKey: .packages)
        try c.encode(startup, forKey: .startup)
        try c.encode(copyFiles, forKey: .copyFiles)
        try c.encode(menuBarApps, forKey: .menuBarApps)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(icon, forKey: .icon)
        if main { try c.encode(main, forKey: .main) }
        if !formerNames.isEmpty { try c.encode(formerNames, forKey: .formerNames) }
    }

    /// Layers profiles in order; later ones win.
    public static func merged(_ layers: [Profile]) -> Profile {
        var result = Profile()
        for layer in layers {
            result.preferences.merge(layer.preferences) { _, new in new }
            if let dock = layer.dock { result.dock = dock }
            if let sidebar = layer.finderSidebar { result.finderSidebar = sidebar }
            for d in layer.directories where !result.directories.contains(where: { $0.path == d.path }) {
                result.directories.append(d)
            }
            result.packages.taps = unique(result.packages.taps + layer.packages.taps)
            result.packages.brews = uniqueEntries(result.packages.brews + layer.packages.brews)
            result.packages.casks = uniqueEntries(result.packages.casks + layer.packages.casks)
            result.packages.vscode = uniqueEntries(result.packages.vscode + layer.packages.vscode)
            result.packages.manual = uniqueEntries(result.packages.manual + layer.packages.manual)
            for tool in layer.packages.github where !result.packages.github.contains(where: { $0.name == tool.name }) {
                result.packages.github.append(tool)
            }
            for (tool, list) in layer.packages.extensions {
                result.packages.extensions[tool] = uniqueEntries((result.packages.extensions[tool] ?? []) + list)
            }
            for m in layer.packages.mas where !result.packages.mas.contains(where: { $0.id == m.id }) {
                result.packages.mas.append(m)
            }
            result.startup.apps = unique(result.startup.apps + layer.startup.apps)
            result.startup.closeFinderWindows = result.startup.closeFinderWindows || layer.startup.closeFinderWindows
            result.startup.removeOthers = result.startup.removeOthers || layer.startup.removeOthers
            result.copyFiles = unique(result.copyFiles + layer.copyFiles)
            result.menuBarApps.merge(layer.menuBarApps) { _, new in new }
        }
        return result
    }

    private static func unique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }

    private static func uniqueEntries(_ items: [PackageEntry]) -> [PackageEntry] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.name).inserted }
    }
}

// MARK: - Device

/// Machine-local settings. Never committed to the config repo.
public struct DeviceConfig: Codable, Equatable {
    public var deviceName: String
    public var repository: String = ""
    /// Folder inside the repo that holds Ignition's data.
    public var configFolder: String = "ignition"
    /// Branch to sync. Empty means the repository's default branch.
    public var branch: String = ""
    /// Profile names layered in order. `base` should normally come first.
    public var activeProfiles: [String] = ["default"]
    public var editingProfile: String = "default"
    /// When the plan was last applied to this Mac (nil: never).
    public var lastApplied: Date?
    /// Fingerprint of the plan that was applied, to notice later edits.
    public var lastAppliedPlan: String?
    /// Which parts Apply should handle on this Mac (nil: not chosen yet).
    public var applySteps: [String]?
    /// "github" (sync with a GitHub repository, the default) or "local" (no GitHub: ZIP backups only).
    public var syncMode: String?
    /// Profiles from bottom to top: a profile further down is overridden by the ones after it. Empty: alphabetical.
    public var profileOrder: [String] = []
    /// The user decided which profiles this Mac follows. False: Ignition still asks (after signing in or loading a backup).
    public var profilesChosen: Bool = false

    public init(deviceName: String) { self.deviceName = deviceName }

    enum CodingKeys: String, CodingKey {
        case deviceName, repository, configFolder, branch, activeProfiles, editingProfile, lastApplied, lastAppliedPlan, applySteps, syncMode, profileOrder, profilesChosen
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? (Host.current().localizedName ?? "Mac")
        repository = try c.decodeIfPresent(String.self, forKey: .repository) ?? ""
        configFolder = try c.decodeIfPresent(String.self, forKey: .configFolder) ?? "ignition"
        branch = try c.decodeIfPresent(String.self, forKey: .branch) ?? ""
        activeProfiles = try c.decodeIfPresent([String].self, forKey: .activeProfiles) ?? ["default"]
        editingProfile = try c.decodeIfPresent(String.self, forKey: .editingProfile) ?? "default"
        lastApplied = try c.decodeIfPresent(Date.self, forKey: .lastApplied)
        lastAppliedPlan = try c.decodeIfPresent(String.self, forKey: .lastAppliedPlan)
        applySteps = try c.decodeIfPresent([String].self, forKey: .applySteps)
        syncMode = try c.decodeIfPresent(String.self, forKey: .syncMode)
        profileOrder = try c.decodeIfPresent([String].self, forKey: .profileOrder) ?? []
        profilesChosen = try c.decodeIfPresent(Bool.self, forKey: .profilesChosen) ?? false
    }
}
