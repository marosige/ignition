import Foundation
import ApplicationServices

/// Everything that turns a merged profile into a configured Mac.
public enum Setup {

    public typealias Log = (String) -> Void

    // MARK: Dock

    /// Reads the current Dock layout from the user's preferences.
    public static func currentDock() -> [DockItem] {
        // Screenshot mode: the Dock comes from a JSON file (a list of DockItem), see Demo.swift.
        if ProcessInfo.processInfo.environment["IGNITION_DEMO"] != nil {
            let path = ProcessInfo.processInfo.environment["IGNITION_DEMO_DOCK"] ?? ""
            return (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? JSONDecoder().decode([DockItem].self, from: $0) } ?? []
        }
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)   // what the Dock wrote since we last looked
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
        guard Shell.which("mysides") else { log("✗ Finder favorites need the mysides tool, which Homebrew does not offer any more. Skipped."); return false }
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

    private static let loginScript = "~/.ignition/startup.sh"
    private static let loginAgent = "~/Library/LaunchAgents/me.marosi.ignition.startup.plist"

    /// The login script: only for what macOS's Login Items cannot do (closing Finder windows), and for apps macOS
    /// did not take as login items.
    static func startupScriptText(apps: [String], closeFinderWindows: Bool) -> String {
        var sh = "#!/usr/bin/env bash\n# Generated by Ignition\nsleep 5\n"
        for app in apps { sh += "open -a \(Shell.quote(app))\n" }
        if closeFinderWindows {
            sh += "sleep 10\nosascript -e 'tell application \"Finder\" to close every window'\n"
        }
        return sh
    }

    /// The saved login apps that are installed here, with their paths.
    private static func installedLoginApps(_ startup: Startup) -> [(name: String, path: String)] {
        startup.apps.compactMap { name in appPath(named: name).map { (name, $0) } }
    }

    /// Saved login apps that are not installed on this Mac (yet).
    public static func missingLoginApps(_ startup: Startup) -> [String] {
        startup.apps.filter { appPath(named: $0) == nil }
    }

    /// Whether login items and the login script on this Mac already match. Never shows a permission prompt.
    public static func startupIsCurrent(_ startup: Startup) -> Bool {
        let wanted = installedLoginApps(startup)
        let known = loginItemsIfPermitted()
        let leftover = known.map { items in wanted.filter { w in !items.contains { $0.matches(w.name, w.path) } } } ?? wanted
        // Items that are only on this Mac are a difference when the profile says to remove them.
        if startup.removeOthers, let items = known, !extraLoginItems(startup, items).isEmpty { return false }
        let hasAgent = FileManager.default.fileExists(atPath: expandTilde(loginAgent))
        // Nothing left for the script: one from an earlier version would open the apps a second time.
        if leftover.isEmpty && !startup.closeFinderWindows { return !hasAgent }
        let expected = startupScriptText(apps: leftover.map(\.name), closeFinderWindows: startup.closeFinderWindows)
        return hasAgent && (try? String(contentsOfFile: expandTilde(loginScript), encoding: .utf8)) == expected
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

    public struct LoginItem {
        public let name: String
        public let path: String

        func matches(_ otherName: String, _ otherPath: String) -> Bool {
            func clean(_ p: String) -> String {
                var p = URL(fileURLWithPath: p).resolvingSymlinksInPath().path.lowercased()
                while p.count > 1, p.hasSuffix("/") { p.removeLast() }
                return p
            }
            return clean(path) == clean(otherPath) || name.caseInsensitiveCompare(otherName) == .orderedSame
        }
    }

    /// The apps macOS opens at login, from System Settings. Nil when System Events could not be asked (macOS asks the
    /// user for permission the first time).
    public static func loginItems() -> [LoginItem]? {
        let script = """
        tell application "System Events"
            set out to ""
            repeat with i in login items
                set out to out & (name of i) & tab & (path of i) & linefeed
            end repeat
            return out
        end tell
        """
        let r = Shell.run("osascript", ["-e", script])
        guard r.ok else { return nil }
        AppPaths.defaults.set(true, forKey: "loginItemsReadable")
        return r.out.components(separatedBy: "\n").compactMap { line in
            let parts = line.components(separatedBy: "\t")
            guard parts.count == 2, !parts[0].isEmpty else { return nil }
            return LoginItem(name: parts[0], path: parts[1])
        }
    }

    /// Same, but only when that cannot bring up a permission prompt: allowed now, or System Events is not running
    /// (then macOS cannot say) and reading worked before.
    static func loginItemsIfPermitted() -> [LoginItem]? {
        guard let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.systemevents").aeDesc else { return nil }
        let status = AEDeterminePermissionToAutomateTarget(target, typeWildCard, typeWildCard, false)
        let notRunning = Int(status) == -600
        guard status == noErr || (notRunning && AppPaths.defaults.bool(forKey: "loginItemsReadable")) else { return nil }
        return loginItems()
    }

    /// Login items of this Mac that the saved list does not have.
    static func extraLoginItems(_ startup: Startup, _ items: [LoginItem]) -> [LoginItem] {
        items.filter { item in !startup.apps.contains { saved in
            item.name.caseInsensitiveCompare(saved) == .orderedSame
                || appPath(named: saved).map { item.matches(saved, $0) } == true
        } }
    }

    /// Login items on this Mac that are not in the saved list (nil: not readable without a prompt).
    public static func extraLoginItemNames(_ startup: Startup) -> [String]? {
        loginItemsIfPermitted().map { extraLoginItems(startup, $0).map(\.name) }
    }

    /// Removes a login item through System Events. Returns nil on success, else why it failed.
    private static func removeLoginItem(_ name: String) -> String? {
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let r = Shell.run("osascript", ["-e", "tell application \"System Events\" to delete login item \"\(escaped)\""])
        if r.ok { return nil }
        let reason = r.err.trimmingCharacters(in: .whitespacesAndNewlines)
        return reason.isEmpty ? "macOS did not allow it." : reason
    }

    /// Same names, but never brings up a permission prompt (nil: not allowed yet).
    public static func loginItemNamesIfPermitted() -> [String]? { loginItemsIfPermitted()?.map(\.name) }

    /// Names of the apps macOS opens at login (nil: System Events could not be asked).
    public static func systemLoginItems() -> [String]? { loginItems()?.map(\.name) }

    /// Adds an app to Login Items. Returns nil on success, else why it failed.
    private static func addLoginItem(_ path: String) -> String? {
        let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let r = Shell.run("osascript", ["-e",
            "tell application \"System Events\" to make login item at end with properties {path:\"\(escaped)\", hidden:false}"])
        if r.ok { return nil }
        let reason = r.err.trimmingCharacters(in: .whitespacesAndNewlines)
        return reason.isEmpty ? "macOS did not allow it." : reason
    }

    /// Where an app is installed, by its name ("Magnet" → /Applications/Magnet.app).
    public static func appPath(named name: String) -> String? {
        let fm = FileManager.default
        let roots = ["/Applications", "~/Applications", "/System/Applications", "/Applications/Utilities",
                     "/System/Applications/Utilities"].map(expandTilde)
        for root in roots where fm.fileExists(atPath: "\(root)/\(name).app") { return "\(root)/\(name).app" }
        // Another spelling, or one folder further down (/Applications/Vendor/App.app).
        let wanted = name.lowercased() + ".app"
        for root in roots {
            for entry in (try? fm.contentsOfDirectory(atPath: root)) ?? [] {
                if entry.lowercased() == wanted { return "\(root)/\(entry)" }
                guard !entry.hasSuffix(".app"), !entry.hasPrefix(".") else { continue }
                if let inner = ((try? fm.contentsOfDirectory(atPath: "\(root)/\(entry)")) ?? []).first(where: { $0.lowercased() == wanted }) {
                    return "\(root)/\(entry)/\(inner)"
                }
            }
        }
        return nil
    }

    /// Adds the saved login apps to macOS's Login Items. What macOS does not take is opened by Ignition's login
    /// script instead; an app is never in both, so nothing opens twice.
    public static func applyStartup(_ startup: Startup, log: Log) -> Bool {
        let wanted = installedLoginApps(startup)
        for name in missingLoginApps(startup) { log("skipping \(name) (not installed)") }
        var leftover = wanted
        if !wanted.isEmpty || startup.removeOthers {
            if let existing = loginItems() {
                for app in wanted where !existing.contains(where: { $0.matches(app.name, app.path) }) {
                    if let why = addLoginItem(app.path) { log("\(app.name) could not be added to Login Items: \(why)") }
                    else { log("added \(app.name) to Login Items") }
                }
                if startup.removeOthers {
                    for item in extraLoginItems(startup, existing) {
                        if let why = removeLoginItem(item.name) { log("\(item.name) could not be removed from Login Items: \(why)") }
                        else { log("removed \(item.name) from Login Items") }
                    }
                }
                // Only what macOS lists afterwards counts.
                let after = loginItems() ?? existing
                leftover = wanted.filter { w in !after.contains { $0.matches(w.name, w.path) } }
            } else {
                log("Ignition may not control System Events (Privacy & Security › Automation), so a login script opens the apps instead.")
            }
        }
        if !leftover.isEmpty { log("opened by the login script: " + leftover.map(\.name).joined(separator: ", ")) }
        return writeLoginScript(apps: leftover.map(\.name), closeFinderWindows: startup.closeFinderWindows, log: log)
    }

    /// Installs the login script and its launch agent, or removes them when there is nothing for them to do.
    /// The agent is not started now: it runs at the next login (starting it would open the apps right away).
    private static func writeLoginScript(apps: [String], closeFinderWindows: Bool, log: Log) -> Bool {
        let fm = FileManager.default
        let script = URL(fileURLWithPath: expandTilde(loginScript))
        let plist = URL(fileURLWithPath: expandTilde(loginAgent))
        if fm.fileExists(atPath: plist.path) { Shell.run("launchctl", ["bootout", "gui/\(getuid())", plist.path]) }
        do {
            guard !apps.isEmpty || closeFinderWindows else {
                if fm.fileExists(atPath: plist.path) { try fm.removeItem(at: plist); log("removed the old login script") }
                if fm.fileExists(atPath: script.path) { try fm.removeItem(at: script) }
                return true
            }
            try fm.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
            try startupScriptText(apps: apps, closeFinderWindows: closeFinderWindows).write(to: script, atomically: true, encoding: .utf8)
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
            return true
        } catch {
            log("Login script failed: \(error.localizedDescription)")
            return false
        }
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
            // Homebrew needs Apple's developer tools first (usually already installed since Ignition started).
            guard DeveloperTools.install(log: log) else {
                log("✗ Apple's developer tools must be installed first. Click Install in the macOS window (or on the Overview), then run Apply again.")
                return false
            }
            if !Brew.installHomebrew(log: log) {
                if Privileged.cancelledByUser {
                    log("✗ Homebrew needs your Mac password to install. Run Apply again to enter it.")
                    return false
                }
                // The installer failed by itself: the official installer in Terminal shows what is wrong and can be followed there.
                log("Homebrew did not install by itself. The official installer opens in Terminal: follow it there (it asks for your Mac password).")
                let cmd = "/bin/bash -c \\\"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\\\""
                Shell.run("osascript", ["-e", "tell application \"Terminal\" to activate", "-e", "tell application \"Terminal\" to do script \"\(cmd)\""])
                // Wait for it, so the steps after this one (Dock, Finder favorites) find their tools.
                guard waitForHomebrew(log: log) else {
                    log("✗ Homebrew did not finish within 30 minutes. Run Apply again once the installer in Terminal is done.")
                    return false
                }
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
        // With Xcode installed, Homebrew stops until its license is accepted.
        guard DeveloperTools.acceptXcodeLicense(log: log) else { return false }
        // One item at a time (not `brew bundle`): an app that fails does not stop the rest, and every item shows up as it
        // starts. App Store apps follow below, in one go, so the password is asked once.
        let failedBrew = installBrewItems(merged, log: log)
        var ok = failedBrew.isEmpty
        if !ok { log("✗ Not installed: " + failedBrew.joined(separator: ", ")) }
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
        // Extensions of the other tools (VS Code's are installed with the Homebrew items above).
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
        // Tools straight from GitHub, after Homebrew: what they depend on is there by now.
        let github = GitHubInstaller.standard
        for tool in merged.github where github.installedPath(tool) == nil {
            log("Installing \(tool.name)")
            do { try github.install(tool, log: log) }
            catch { ok = false; log("✗ \(tool.name) did not install: \(error.localizedDescription)") }
        }
        return ok
    }

    /// Installs the Homebrew formulae and casks and the VS Code extensions of `packages`, one by one, and goes on after
    /// a failure. Returns the names that did not install.
    private static func installBrewItems(_ packages: Packages, log: @escaping Log) -> [String] {
        var failed: [String] = []
        let wantsCasks = !packages.casks.isEmpty
        Privileged.withAskpass(wantsCasks) { sudo in
            func run(_ args: [String]) -> ShellResult { Shell.run("brew", args, env: sudo, pty: true, onLine: log) }
            func names(_ args: [String]) -> Set<String> {
                Set(Shell.run("brew", args).out.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            }
            func lastLine(_ r: ShellResult) -> String {
                r.combined.components(separatedBy: "\n").last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "unknown error"
            }
            for tap in packages.taps where !names(["tap"]).contains(tap) {
                log("Tapping \(tap)")
                let r = run(["tap", tap])
                if !r.ok { log("✗ tap \(tap) failed: \(lastLine(r))"); failed.append("tap \(tap)") }
            }
            let formulae = names(["list", "--formula", "-1"])
            for e in packages.brews {
                let short = e.name.components(separatedBy: "/").last ?? e.name
                if formulae.contains(short) { log("Using \(e.name)"); continue }
                log("Installing \(e.name)")
                let r = run(["install", e.name])
                if !r.ok { log("✗ \(e.name) did not install: \(lastLine(r))"); failed.append(e.name) }
            }
            let casks = names(["list", "--cask", "-1"])
            for e in packages.casks {
                let short = e.name.components(separatedBy: "/").last ?? e.name
                if casks.contains(short) { log("Using \(e.name)"); continue }
                log("Installing \(e.name)")
                var r = run(["install", "--cask", e.name])
                // The app is there already, installed from the web: let Homebrew take it over instead of failing.
                if !r.ok, r.combined.lowercased().contains("already an app") {
                    log("\(e.name) is installed already: letting Homebrew take it over")
                    r = run(["install", "--cask", "--adopt", e.name])
                }
                if !r.ok { log("✗ \(e.name) did not install: \(lastLine(r))"); failed.append(e.name) }
            }
            if !packages.vscode.isEmpty {
                let tool = ExtensionTool.all.first { $0.id == "vscode" }
                let have = tool?.listInstalled() ?? []
                for e in packages.vscode {
                    if have.contains(e.name.lowercased()) { log("Using \(e.name)"); continue }
                    guard let tool, tool.command != nil else {
                        log("✗ \(e.name) skipped: VS Code is not installed")
                        failed.append(e.name)
                        continue
                    }
                    log("Installing \(e.name)")
                    let r = tool.install(e.name, log: log)
                    if !r.ok { log("✗ \(e.name) did not install: \(lastLine(r))"); failed.append(e.name) }
                }
            }
        }
        return failed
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
        p.casks = all.casks.filter { $0.name == "mysides" && profile.finderSidebar != nil && mysidesIsACask }
        return p
    }

    public static var ignitionTools: Packages {
        var p = Packages()
        p.brews = [PackageEntry(name: "mas", comment: "Mac App Store CLI"), PackageEntry(name: "dockutil", comment: "Dock layout")]
        if mysidesIsACask { p.casks = [PackageEntry(name: "mysides", comment: "Finder sidebar")] }
        return p
    }

    /// Homebrew does not have mysides any more (neither as a cask nor as a formula): planning it made `brew bundle`
    /// fail with "no such cask". Switch back on when it is there again.
    static let mysidesIsACask = false
}
