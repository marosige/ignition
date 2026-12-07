import SwiftUI
import IgnitionCore

/// The parts of a Mac that Apply can take care of.
enum ApplyStep: String, CaseIterable, Identifiable {
    case folders, packages, dotfiles, preferences, dock, sidebar, startup
    var id: String { rawValue }

    var title: String {
        switch self {
        case .folders: return "Folder structure"
        case .packages: return "Software"
        case .dotfiles: return "Dotfiles"
        case .preferences: return "Settings"
        case .dock: return "Dock"
        case .sidebar: return "Finder favorites"
        case .startup: return "Login apps"
        }
    }
    var symbol: String {
        switch self {
        case .folders: return "folder.badge.plus"
        case .packages: return "shippingbox"
        case .dotfiles: return "doc.text"
        case .preferences: return "slider.horizontal.3"
        case .dock: return "dock.rectangle"
        case .sidebar: return "sidebar.left"
        case .startup: return "power"
        }
    }
    var summary: String {
        switch self {
        case .folders: return "Create the folder structure from your profiles"
        case .packages: return "Install the Homebrew, App Store, VS Code and GitHub software in your profiles"
        case .dotfiles: return "Link or copy your dotfiles into your home folder"
        case .preferences: return "Set the settings saved in your profiles"
        case .dock: return "Arrange the Dock"
        case .sidebar: return "Set the Finder favorites"
        case .startup: return "Open your login apps at startup"
        }
    }
}

/// One thing Apply would do, and that is not already the case.
struct ApplyAction: Identifiable {
    let id = UUID()
    let step: ApplyStep
    let title: String
    var detail: String?
    var symbol: String? = nil
    var prefID: String? = nil
    var directory: DirectorySpec? = nil
    /// An App Store app: its id, to open its store page when Ignition cannot install it itself.
    var storeID: Int? = nil
    /// An app to show or hide in the menu bar (part of the Settings step).
    var menuBar: MenuBarChange? = nil
    /// The wallpaper to put on every display (part of the Settings step).
    var wallpaper: URL? = nil
    /// No profile has a wallpaper any more: stop keeping the old one on new displays.
    var wallpaperStop = false
}

extension AppState {
    var enabledSteps: Set<ApplyStep> {
        Set((device.applySteps ?? ApplyStep.allCases.map(\.rawValue)).compactMap(ApplyStep.init(rawValue:)))
    }
    var applyConfigured: Bool { device.applySteps != nil }

    func setApplySteps(_ steps: Set<ApplyStep>) {
        device.applySteps = ApplyStep.allCases.filter(steps.contains).map(\.rawValue)
        saveDevice()
    }

    /// Everything Apply would change right now, compared with the real state of this Mac.
    func computeApplyPlan() async -> [ApplyAction] {
        let steps = enabledSteps
        let profile = effective
        let layerNames = layers
        let prefActions: [ApplyAction] = steps.contains(.preferences)
            ? pending.map { ApplyAction(step: .preferences, title: $0.def.title,
                                        detail: "\(formatted($0.def, $0.from)) → \(formatted($0.def, $0.to))",
                                        symbol: $0.def.category.symbol, prefID: $0.def.id) }
            : []
        let (rest, access) = await Task.detached(priority: .userInitiated) {
            (AppState.inspect(profile: profile, layers: layerNames, steps: steps), MenuBarStore.access())
        }.value
        menuBar = access
        let barActions: [ApplyAction] = steps.contains(.preferences)
            ? MenuBarStore.changes(profile.menuBarApps, in: access.items ?? []).map {
                ApplyAction(step: .preferences, title: "\($0.item.name) in the menu bar",
                            detail: "\($0.item.visibility.label) → \($0.wanted.label)", symbol: "menubar.rectangle", menuBar: $0) }
            : []
        let plan = (prefActions + barActions + rest).sorted {
            (ApplyStep.allCases.firstIndex(of: $0.step) ?? 0) < (ApplyStep.allCases.firstIndex(of: $1.step) ?? 0)
        }
        // The toolbar's Apply button follows this result, so it agrees with the Apply page.
        planCheck = (fingerprint: planFingerprint, count: plan.count)
        return plan
    }

    nonisolated static func inspect(profile: Profile, layers: [String], steps: Set<ApplyStep>) -> [ApplyAction] {
        var out: [ApplyAction] = []
        let fm = FileManager.default

        if steps.contains(.folders) {
            for d in profile.directories where !fm.fileExists(atPath: expandTilde(d.path)) {
                out.append(ApplyAction(step: .folders, title: "Create \(d.path)", detail: d.comment, directory: d))
            }
        }

        if steps.contains(.packages) {
            let own = Packages.ignitionTools(for: profile)
            var wantedCasks = profile.packages.casks.map(\.name)
            var wantedBrews = profile.packages.brews.map(\.name)
            for e in own.casks where !wantedCasks.contains(e.name) { wantedCasks.append(e.name) }
            for e in own.brews where !wantedBrews.contains(e.name) { wantedBrews.append(e.name) }
            if !Brew.isInstalled {
                out.append(ApplyAction(step: .packages, title: "Install Homebrew",
                                       detail: "needed for everything below (Ignition installs it for you)"))
                for n in wantedCasks { out.append(ApplyAction(step: .packages, title: n, detail: "app (Homebrew cask)", symbol: "app.fill")) }
                for n in wantedBrews { out.append(ApplyAction(step: .packages, title: n, detail: "command line tool", symbol: "terminal.fill")) }
            } else {
                let formulae = Set(Shell.run("brew", ["list", "--formula", "-1"]).out.components(separatedBy: "\n"))
                let casks = Set(Shell.run("brew", ["list", "--cask", "-1"]).out.components(separatedBy: "\n"))
                let taps = Set(Shell.run("brew", ["tap"]).out.components(separatedBy: "\n"))
                for t in profile.packages.taps where !taps.contains(t) {
                    out.append(ApplyAction(step: .packages, title: t, detail: "Homebrew tap", symbol: "shippingbox"))
                }
                for n in wantedCasks where !casks.contains(n) {
                    out.append(ApplyAction(step: .packages, title: n, detail: "app (Homebrew cask)", symbol: "app.fill"))
                }
                for n in wantedBrews where !formulae.contains(n) {
                    out.append(ApplyAction(step: .packages, title: n, detail: "command line tool", symbol: "terminal.fill"))
                }
            }
            if !profile.packages.mas.isEmpty {
                let have = Set(Mas.isInstalled ? Mas.installed().map(\.id) : [])
                for m in profile.packages.mas where !have.contains(m.id) {
                    out.append(ApplyAction(step: .packages, title: m.name, detail: "Mac App Store", symbol: "bag.fill", storeID: m.id))
                }
            }
            if !profile.packages.vscode.isEmpty {
                let have = Shell.which("code")
                    ? Set(Shell.run("code", ["--list-extensions"]).out.lowercased().components(separatedBy: "\n")) : []
                for e in profile.packages.vscode where !have.contains(e.name.lowercased()) {
                    out.append(ApplyAction(step: .packages, title: e.name, detail: "VS Code extension",
                                           symbol: "chevron.left.forwardslash.chevron.right"))
                }
            }
        }

        if steps.contains(.packages) {
            // Cursor, VSCodium (from their command line) and JetBrains IDEs (from their plugins folder): what is missing.
            for tool in ExtensionTool.all where tool.id != "vscode" && tool.canListInstalled {
                let wanted = profile.packages.extensions[tool.id] ?? []
                guard !wanted.isEmpty, let have = tool.listInstalled() else { continue }
                for e in wanted where !have.contains(e.name.lowercased()) {
                    out.append(ApplyAction(step: .packages, title: e.name, detail: "\(tool.title) extension", symbol: tool.symbol))
                }
            }
        }

        if steps.contains(.packages) {
            let github = GitHubInstaller.standard
            for tool in profile.packages.github where github.installedPath(tool) == nil {
                out.append(ApplyAction(step: .packages, title: tool.name, detail: "from GitHub (\(tool.repo))", symbol: "arrow.down.circle.fill"))
            }
        }

        if steps.contains(.dotfiles) {
            for entry in Dotfiles.scan(profiles: layers, copyFiles: profile.copyFiles) {
                switch entry.state {
                case .linked, .copied: break
                case .missing:
                    out.append(ApplyAction(step: .dotfiles, title: "~/\(entry.relativePath)",
                                           detail: entry.copy ? "copy" : "link", symbol: "doc.text"))
                case .conflict, .outdatedCopy:
                    out.append(ApplyAction(step: .dotfiles, title: "~/\(entry.relativePath)",
                                           detail: "replaces the file on this Mac (backed up first)", symbol: "doc.text"))
                }
            }
        }

        // Apps about to be installed join the Dock and the login items once they are there, so those steps have to
        // run too even when nothing differs yet.
        let installsPending = out.contains { $0.step == .packages }

        if steps.contains(.dock), let plan = profile.dock {
            func key(_ items: [DockItem]) -> [String] { items.map { "\($0.kind.rawValue):\($0.path ?? "")" } }
            let current = Setup.currentDock()
            // Apps that are not installed are skipped when the Dock is set, so they cannot count as a difference.
            if key(Setup.reachableDock(plan)) != key(current) || (installsPending && Setup.reachableDock(plan).count < plan.count) {
                let reachable = Setup.reachableDock(plan)
                let now = Set(current.compactMap(\.path)), wanted = Set(reachable.compactMap(\.path))
                let added = reachable.filter { $0.path != nil && !now.contains($0.path!) }.map(\.title)
                let removed = current.filter { $0.path != nil && !wanted.contains($0.path!) }.map(\.title)
                var parts: [String] = []
                if !added.isEmpty { parts.append("adds \(added.joined(separator: ", "))") }
                if !removed.isEmpty { parts.append("removes \(removed.joined(separator: ", "))") }
                if parts.isEmpty { parts.append("reorders items and spacers") }
                out.append(ApplyAction(step: .dock, title: "Rearrange the Dock", detail: parts.joined(separator: "; ")))
            }
        }

        // Without mysides (Homebrew does not have it any more) Apply cannot set them, so it does not keep offering to.
        if steps.contains(.sidebar), Shell.which("mysides"), let plan = profile.finderSidebar {
            let wanted = plan.map(\.name)
            if Setup.sidebarNames() != wanted {
                out.append(ApplyAction(step: .sidebar, title: "Set the Finder favorites", detail: wanted.joined(separator: ", ")))
            }
        }

        // The wallpaper of the topmost profile that has one, on every display.
        if steps.contains(.preferences) {
            if let wall = Wallpaper.effective(layers: layers) {
                if !Wallpaper.isCurrent(wall) {
                    out.append(ApplyAction(step: .preferences, title: "Wallpaper", detail: "\(wall.lastPathComponent) on every display",
                                           symbol: "photo", wallpaper: wall))
                }
            } else if Wallpaper.isKept {
                out.append(ApplyAction(step: .preferences, title: "Wallpaper", detail: "no longer kept on new displays",
                                       symbol: "photo", wallpaperStop: true))
            }
        }

        // No login apps saved means Ignition does not manage them: an existing login script is left alone.
        let managesStartup = !profile.startup.apps.isEmpty || profile.startup.closeFinderWindows || profile.startup.removeOthers
        if steps.contains(.startup), managesStartup,
           !Setup.startupIsCurrent(profile.startup) || (installsPending && !Setup.missingLoginApps(profile.startup).isEmpty) {
            var detail = profile.startup.apps.isEmpty ? "none" : profile.startup.apps.joined(separator: ", ")
            if profile.startup.removeOthers, let extra = Setup.extraLoginItemNames(profile.startup), !extra.isEmpty {
                detail += "; removes " + extra.joined(separator: ", ")
            }
            out.append(ApplyAction(step: .startup, title: "Set login apps", detail: detail))
        }
        return out
    }
}


/// What an Apply that is running (or just ran) is doing. Kept in the app, so leaving the Apply page and coming back
/// shows the same progress instead of a fresh "Set Up This Mac" button.
@MainActor
final class ApplyRun {
    /// Tells the views to look again (set by AppState).
    var changed: () -> Void = {}

    var running = false { didSet { changed() } }
    var output: [String] = [] { didSet { changed() } }
    var results: [ApplyStep: Bool] = [:] { didSet { changed() } }
    var runningStep: ApplyStep? { didSet { changed() } }
    var stepNumber = 0 { didSet { changed() } }
    var stepTotal = 0 { didSet { changed() } }
    var currentItem: String? { didSet { changed() } }
    var doneItems: Set<String> = [] { didSet { changed() } }
    var itemTotal = 0 { didSet { changed() } }
    /// The software rows of this run (their titles), so other "Installing …" lines are not taken for one of them.
    var itemNames: Set<String> = []
    var failedItems: Set<String> = [] { didSet { changed() } }
    /// Counts finished runs, so an Apply page opened during the run works out the plan again when it ends.
    var generation = 0 { didSet { changed() } }
    var lastLine = Date()
    var runStarted = Date()
}
