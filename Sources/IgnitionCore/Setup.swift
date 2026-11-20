import Foundation

/// Everything that turns a merged profile into a configured Mac.
public enum Setup {

    public typealias Log = (String) -> Void

    // MARK: Dock

    /// Reads the current Dock layout from the user's preferences.
    public static func currentDock() -> [DockItem] {
        func items(_ key: String, folders: Bool) -> [DockItem] {
            guard let list = CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString) as? [[String: Any]] else { return [] }
            return list.compactMap { entry in
                let type = entry["tile-type"] as? String ?? ""
                if type.contains("spacer") { return DockItem(kind: type.contains("small") ? .spacer : .largeSpacer) }
                guard let data = entry["tile-data"] as? [String: Any],
                      let file = data["file-data"] as? [String: Any],
                      let urlString = file["_CFURLString"] as? String,
                      let url = URL(string: urlString) else { return nil }
                let raw = url.path.hasSuffix("/") && url.path.count > 1 ? String(url.path.dropLast()) : url.path
                // "~/Downloads", not "/Users/me/Downloads": the profile also works for another user name.
                let path = collapseTilde(raw)
                var item = DockItem(kind: folders ? .folder : .app, path: path)
                if folders {
                    // arrangement: 1 name, 2 date added, 3 modified, 4 created, 5 kind; showas: 0 auto, 1 fan, 2 grid, 3 list
                    item.display = (data["displayas"] as? Int) == 1 ? .folder : .stack
                    item.view = [0: DockFolderView.auto, 1: .fan, 2: .grid, 3: .list][data["showas"] as? Int ?? 0]
                    item.sort = [1: DockFolderSort.name, 2: .dateadded, 3: .datemodified, 4: .datecreated, 5: .kind][data["arrangement"] as? Int ?? 2]
                }
                return item
            }
        }
        return items("persistent-apps", folders: false) + items("persistent-others", folders: true)
    }

    /// The part of a planned Dock that can be shown on this Mac (apps and folders that exist here), with
    /// paths written the same way as `currentDock()` writes them.
    public static func reachableDock(_ items: [DockItem]) -> [DockItem] {
        items.compactMap { item in
            guard let path = item.path else { return item }
            guard FileManager.default.fileExists(atPath: expandTilde(path)) else { return nil }
            var copy = item
            copy.path = collapseTilde(expandTilde(path))
            return copy
        }
    }

    public static func applyDock(_ items: [DockItem], log: Log) -> Bool {
        guard Shell.which("dockutil") else { log("dockutil is missing – install it from Brewfile first"); return false }
        var ok = true
        func dockutil(_ args: [String]) {
            if !Shell.run("dockutil", args + ["--no-restart"]).ok { ok = false }
        }
        dockutil(["--remove", "all"])
        Thread.sleep(forTimeInterval: 1)
        for item in items {
            switch item.kind {
            case .spacer:
                log("adding small spacer")
                dockutil(["--add", "", "--type", "small-spacer", "--section", "apps"])
            case .largeSpacer:
                log("adding large spacer")
                dockutil(["--add", "", "--type", "spacer", "--section", "apps"])
            case .app:
                guard let path = item.path.map(expandTilde) else { continue }
                if !FileManager.default.fileExists(atPath: path) { log("skipping \(item.title) (not installed)"); continue }
                log("adding [\(item.title)]")
                dockutil(["--add", path])
            case .folder:
                guard let path = item.path else { continue }
                if !FileManager.default.fileExists(atPath: expandTilde(path)) { log("skipping folder \(item.title) (not on this Mac)"); continue }
                log("adding folder [\(item.title)]")
                dockutil(["--add", expandTilde(path), "--view", item.folderView.rawValue,
                          "--display", item.folderDisplay.rawValue, "--sort", item.folderSort.rawValue])
            }
        }
        Thread.sleep(forTimeInterval: 1)
        Shell.run("killall", ["Dock"])
        return ok
    }

    // MARK: Finder sidebar

    public static func applySidebar(_ items: [SidebarItem], log: Log) -> Bool {
        guard Shell.which("mysides") else { log("mysides is missing – install it from Brewfile first"); return false }
        var ok = Shell.run("mysides", ["remove", "all"]).ok
        for item in items {
            let url = URL(fileURLWithPath: expandTilde(item.path), isDirectory: true).absoluteString
            log("sidebar: \(item.name)")
            if !Shell.run("mysides", ["add", item.name, url]).ok { ok = false }
        }
        Shell.run("killall", ["Finder"])
        return ok
    }

    // MARK: Login apps

    public static func startupScriptText(_ startup: Startup) -> String {
        var sh = "#!/usr/bin/env bash\n# Generated by Ignition\nsleep 5\n"
        for app in startup.apps { sh += "open -a \(Shell.quote(app))\n" }
        if startup.closeFinderWindows {
            sh += "sleep 10\nosascript -e 'tell application \"Finder\" to close every window'\n"
        }
        return sh
    }

    /// Whether the login-apps script and launch agent on this Mac already match.
    public static func startupIsCurrent(_ startup: Startup) -> Bool {
        let plist = expandTilde("~/Library/LaunchAgents/me.marosi.ignition.startup.plist")
        guard let existing = try? String(contentsOfFile: expandTilde("~/.ignition/startup.sh"), encoding: .utf8) else {
            return startup.apps.isEmpty && !startup.closeFinderWindows
        }
        return existing == startupScriptText(startup) && FileManager.default.fileExists(atPath: plist)
    }

    /// Names in the Finder sidebar (nil when mysides is not installed).
    public static func sidebarNames() -> [String]? {
        guard Shell.which("mysides") else { return nil }
        return Shell.run("mysides", ["list"]).out.components(separatedBy: "\n").compactMap { line in
            line.components(separatedBy: " -> ").first.map { $0.trimmingCharacters(in: .whitespaces) }
        }.filter { !$0.isEmpty }
    }

    /// Finder sidebar favorites with their folders (nil when mysides is not installed).
    public static func currentSidebar() -> [SidebarItem]? {
        guard Shell.which("mysides") else { return nil }
        return Shell.run("mysides", ["list"]).out.components(separatedBy: "\n").compactMap { line in
            let parts = line.components(separatedBy: " -> ")
            guard parts.count == 2, let url = URL(string: parts[1].trimmingCharacters(in: .whitespaces)), url.isFileURL else { return nil }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : SidebarItem(name: name, path: collapseTilde(url.path))
        }
    }

    // MARK: System login items (System Settings > General > Login Items)

    /// Apps macOS opens at login, as set in System Settings (may ask for permission to control System Events).
    public static func systemLoginItems() -> [String] {
        let r = Shell.run("osascript", ["-e", "tell application \"System Events\" to get the name of every login item"])
        guard r.ok else { return [] }
        return r.out.components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Removes a login item through System Events. Returns nil on success, else why it failed.
    public static func removeSystemLoginItem(_ name: String) -> String? {
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let r = Shell.run("osascript", ["-e", "tell application \"System Events\" to delete login item \"\(escaped)\""])
        if r.ok { return nil }
        let reason = r.err.trimmingCharacters(in: .whitespacesAndNewlines)
        return reason.isEmpty ? "macOS did not allow it." : reason
    }

    public static func applyStartup(_ startup: Startup, log: Log) -> Bool {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: expandTilde("~/.ignition"), isDirectory: true)
        let script = dir.appendingPathComponent("startup.sh")
        let plist = URL(fileURLWithPath: expandTilde("~/Library/LaunchAgents/me.marosi.ignition.startup.plist"))
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try fm.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
            let sh = startupScriptText(startup)
            try sh.write(to: script, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Label</key><string>me.marosi.ignition.startup</string>
                <key>ProgramArguments</key><array><string>/bin/bash</string><string>\(script.path)</string></array>
                <key>RunAtLoad</key><true/>
                <key>KeepAlive</key><false/>
            </dict>
            </plist>
            """
            try xml.write(to: plist, atomically: true, encoding: .utf8)
        } catch {
            log("Startup failed: \(error.localizedDescription)")
            return false
        }
        let uid = String(getuid())
        Shell.run("launchctl", ["bootout", "gui/\(uid)", plist.path])
        let r = Shell.run("launchctl", ["bootstrap", "gui/\(uid)", plist.path])
        log("Login apps: \(startup.apps.joined(separator: ", "))")
        return r.ok
    }

    // MARK: Directories

    public static func createDirectories(_ dirs: [DirectorySpec], log: Log) -> Bool {
        var ok = true
        for d in dirs {
            let path = expandTilde(d.path)
            if FileManager.default.fileExists(atPath: path) { continue }
            do {
                try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
                log("created \(d.path)")
            } catch {
                log("failed \(d.path): \(error.localizedDescription)")
                ok = false
            }
        }
        return ok
    }

    // MARK: Packages

    /// `tools`: the helpers the rest of the plan needs (see `Packages.ignitionTools(for:)`).
    public static func installPackages(_ packages: Packages, tools: Packages = Packages.ignitionTools, log: @escaping Log) -> Bool {
        if !Brew.isInstalled {
            log("Homebrew is not installed yet. The official installer opens in Terminal: follow it there (it asks for your Mac password).")
            let cmd = "/bin/bash -c \\\"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\\\""
            Shell.run("osascript", ["-e", "tell application \"Terminal\" to activate", "-e", "tell application \"Terminal\" to do script \"\(cmd)\""])
            // Wait for it, so the steps after this one (Dock, Finder favorites) find their tools.
            guard waitForHomebrew(log: log) else {
                log("✗ Homebrew did not finish within 30 minutes. Run Apply again once the installer in Terminal is done.")
                return false
            }
            log("✓ Homebrew is installed")
        }
        #if arch(arm64)
        // Some apps still need Rosetta. Installed once; later runs skip it.
        if !FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime") {
            log("Installing Rosetta…")
            Shell.run("softwareupdate", ["--install-rosetta", "--agree-to-license"], onLine: log)
        }
        #endif
        // Tools Ignition itself relies on.
        let own = tools
        var merged = packages
        for e in own.brews where !merged.brews.contains(where: { $0.name == e.name }) { merged.brews.append(e) }
        for e in own.casks where !merged.casks.contains(where: { $0.name == e.name }) { merged.casks.append(e) }
        // App Store apps are installed below, one by one: `brew bundle` runs `mas`, which calls a plain `sudo`
        // that cannot ask for the password here.
        var forBundle = merged
        forBundle.mas = []
        do {
            try Brew.brewfile(for: forBundle).write(to: AppPaths.generatedBrewfile, atomically: true, encoding: .utf8)
        } catch {
            log("Cannot write Brewfile: \(error.localizedDescription)")
            return false
        }
        log("brew bundle…")
        let r = Privileged.withAskpass(!merged.casks.isEmpty) { sudo in
            Shell.run("brew", ["bundle", "--file=\(AppPaths.generatedBrewfile.path)"], env: sudo, onLine: log)
        }
        var ok = r.ok
        // App Store apps: all missing ones in one go, so the password is asked once.
        if !merged.mas.isEmpty {
            if !Mas.isInstalled {
                log("✗ mas is not installed, so the App Store apps were skipped")
                ok = false
            } else {
                let have = Set(Mas.installed().map(\.id))
                let missing = merged.mas.filter { !have.contains($0.id) }
                if !missing.isEmpty {
                    log("App Store: installing " + missing.map(\.name).joined(separator: ", "))
                    let result = Mas.install(missing.map(\.id), log: log)
                    let failedIDs = result.status == 130 ? Set(missing.map(\.id)) : Mas.failedIDs(in: result)
                    let failed = missing.filter { failedIDs.contains($0.id) }
                    if !failed.isEmpty {
                        ok = false
                        let names = failed.map(\.name).joined(separator: ", ")
                        if Privileged.cancelledByUser {
                            log("✗ App Store apps skipped: no password was given (\(names))")
                        } else if result.combined.lowercased().contains("sign in") || result.combined.lowercased().contains("not signed") {
                            log("✗ Sign in to the App Store, then run Apply again (\(names))")
                        } else {
                            log("✗ Not installed: \(names). Paid apps must be bought first; Apply lists them with an App Store button.")
                        }
                    }
                }
            }
        }
        // Extensions of the other tools (VS Code's go through the Brewfile above).
        for tool in ExtensionTool.all where tool.id != "vscode" {
            let wanted = merged.extensions[tool.id] ?? []
            guard !wanted.isEmpty else { continue }
            guard tool.command != nil else { log("\(tool.title) is not installed here – skipping its extensions"); continue }
            let have = tool.listInstalled()
            for e in wanted where !(have?.contains(e.name.lowercased()) ?? false) {
                log("\(tool.title): installing \(e.name)")
                if !tool.install(e.name, log: log).ok { ok = false; log("✗ \(tool.title): \(e.name) did not install") }
            }
        }
        return ok
    }

    /// Waits until the Homebrew installer started in Terminal has finished (up to 30 minutes).
    private static func waitForHomebrew(log: Log) -> Bool {
        let start = Date()
        var lastNote = start
        while Date().timeIntervalSince(start) < 30 * 60 {
            if Brew.isInstalled { return true }
            if Date().timeIntervalSince(lastNote) >= 60 {
                log("Still waiting for the Homebrew installer in Terminal…")
                lastNote = Date()
            }
            Thread.sleep(forTimeInterval: 3)
        }
        return Brew.isInstalled
    }

    // MARK: Preferences

    @discardableResult
    public static func applyPreferences(_ values: [String: PrefValue], log: Log) -> Bool {
        var ok = true
        var restart = Set<ProcessToRestart>()
        var privileged: [String] = []
        for (id, value) in values.sorted(by: { $0.key < $1.key }) {
            guard let def = PreferenceCatalog.byID[id] else { log("unknown preference \(id) – skipped"); continue }
            if def.scope == .system && def.custom == nil {
                privileged.append((["defaults"] + DefaultsService.writeArguments(def, value)).map(Shell.quote).joined(separator: " "))
            } else {
                let r = DefaultsService.write(def, value)
                if !r.ok { ok = false; log("✗ \(def.title): \(DefaultsService.failureMessage(def, r))") } else { log("✓ \(def.title)") }
            }
            restart.formUnion(def.restart)
        }
        if !privileged.isEmpty {
            let r = Shell.runPrivileged(privileged.joined(separator: "; "))
            if !r.ok { ok = false; log("✗ system preferences: \(r.combined)") } else { log("✓ \(privileged.count) system preferences") }
        }
        DefaultsService.restart(restart)
        return ok
    }

    // MARK: Dotfiles

    public static func linkDotfiles(profiles: [String], copyFiles: [String], log: Log) -> Bool {
        var ok = true
        for entry in Dotfiles.scan(profiles: profiles, copyFiles: copyFiles) {
            do { try Dotfiles.apply(entry, log: log) }
            catch { ok = false; log("✗ ~/\(entry.relativePath): \(error.localizedDescription)") }
        }
        return ok
    }
}

extension Packages {
    /// Dependencies of Ignition's own features.
    /// Only the helpers this plan uses: mas for App Store apps, dockutil for a Dock layout, mysides for Finder favorites.
    public static func ignitionTools(for profile: Profile) -> Packages {
        let all = ignitionTools
        var p = Packages()
        p.brews = all.brews.filter { ($0.name == "mas" && !profile.packages.mas.isEmpty) || ($0.name == "dockutil" && profile.dock != nil) }
        p.casks = all.casks.filter { $0.name == "mysides" && profile.finderSidebar != nil }
        return p
    }

    public static var ignitionTools: Packages {
        var p = Packages()
        p.brews = [PackageEntry(name: "mas", comment: "Mac App Store CLI"), PackageEntry(name: "dockutil", comment: "Dock layout")]
        p.casks = [PackageEntry(name: "mysides", comment: "Finder sidebar")]
        return p
    }
}
