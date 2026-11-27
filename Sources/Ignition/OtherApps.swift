import SwiftUI
import AppKit
import IgnitionCore

/// An app in the Applications folder that neither Homebrew nor the App Store manages.
struct OtherApp: Identifiable, Hashable {
    let name: String
    let path: String
    var id: String { path }
}

enum OtherAppScanner {
    static func normalize(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Looks through the Applications folders. `managed` holds the normalized names of what Homebrew casks
    /// and the App Store already cover.
    nonisolated static func scan(managed: Set<String>) -> [OtherApp] {
        let fm = FileManager.default
        var roots = ["/Applications", expandTilde("~/Applications")]
        if let demo = ProcessInfo.processInfo.environment["IGNITION_DEMO_APPS"] { roots = [demo] }
        // One level of sub-folders (vendor folders like "Setapp" or "JetBrains"), but not .app bundles.
        for root in roots {
            for entry in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where !entry.hasSuffix(".app") {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: root + "/" + entry, isDirectory: &isDir), isDir.boolValue, !entry.hasPrefix(".") {
                    roots.append(root + "/" + entry)
                }
            }
        }
        var found: [OtherApp] = []
        var seen = Set<String>()
        for root in roots {
            for entry in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where entry.hasSuffix(".app") {
                let path = root + "/" + entry
                let name = (entry as NSString).deletingPathExtension
                // App Store apps carry a receipt; they are listed from `mas`.
                if fm.fileExists(atPath: path + "/Contents/_MASReceipt") { continue }
                let bundleID = Bundle(path: path)?.bundleIdentifier ?? ""
                if bundleID.hasPrefix("com.apple.") || bundleID == "me.marosi.ignition" { continue }
                let key = normalize(name)
                if managed.contains(key) || !seen.insert(key).inserted { continue }
                found.append(OtherApp(name: name, path: path))
            }
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

extension BrewStore {
    func refreshOtherApps() async {
        let managed = Set((installed.flatMap { [$0.token, $0.name] } + masEntries.map(\.name)).map(OtherAppScanner.normalize))
        let fresh = await Task.detached { OtherAppScanner.scan(managed: managed) }.value
        if fresh != otherApps { otherApps = fresh }
        updateOtherMatches()
    }

    /// Which of those apps Homebrew has a cask for (matched by name).
    func updateOtherMatches() {
        guard !catalog.isEmpty else { return }
        var byKey: [String: BrewPackage] = [:]
        for package in catalog where package.kind == .cask {
            byKey[OtherAppScanner.normalize(package.token)] = package
            let nameKey = OtherAppScanner.normalize(package.name)
            if byKey[nameKey] == nil { byKey[nameKey] = package }
        }
        var matches: [String: BrewPackage] = [:]
        for app in otherApps {
            if let package = byKey[OtherAppScanner.normalize(app.name)] { matches[app.name] = package }
        }
        if matches != otherMatches { otherMatches = matches }
    }

    /// Lets Homebrew take over several apps, one after the other; stops at the first one that fails.
    func adoptAll(_ packages: [BrewPackage], state: AppState) async {
        working.insert("adopt-all")
        for package in packages {
            guard await adopt(package, state: state) else { break }
        }
        working.remove("adopt-all")
    }

    /// A profile that listed an app as one from the web lists it as the Homebrew app now (the comment stays),
    /// so it is not left behind as an app that is "not installed".
    private func moveToHomebrew(_ pairs: [(web: String, package: BrewPackage)], state: AppState) {
        guard !pairs.isEmpty else { return }
        for name in state.profileNames {
            guard var profile = state.profiles[name] else { continue }
            var changed = false
            for pair in pairs {
                let listed = profile.packages.manual.filter { $0.name == pair.web }
                guard !listed.isEmpty else { continue }
                profile.packages.manual.removeAll { $0.name == pair.web }
                if !profile.packages.casks.contains(where: { $0.name == pair.package.token }) {
                    let comment = listed.compactMap(\.comment).first(where: { !$0.isEmpty })
                    profile.packages.casks.append(PackageEntry(name: pair.package.token,
                                                               comment: comment ?? (pair.package.desc.isEmpty ? nil : pair.package.desc)))
                }
                changed = true
            }
            if changed { state.profiles[name] = profile; state.persist(name) }
        }
    }

    /// Apps that Homebrew manages here already, though a profile still lists them as apps from the web (taken over
    /// by an earlier version, or with `brew` in the terminal): the profile lists the Homebrew app instead.
    func reconcileWebEntries(state: AppState) {
        let casks = installed.filter { $0.kind == .cask }
        guard !casks.isEmpty else { return }
        var byKey: [String: BrewPackage] = [:]
        for package in casks {
            byKey[OtherAppScanner.normalize(package.token)] = package
            let nameKey = OtherAppScanner.normalize(package.name)
            if byKey[nameKey] == nil { byKey[nameKey] = package }
        }
        var pairs: [(web: String, package: BrewPackage)] = []
        for name in state.profileNames {
            for entry in state.profiles[name]?.packages.manual ?? [] {
                if let package = byKey[OtherAppScanner.normalize(entry.name)], !pairs.contains(where: { $0.web == entry.name }) {
                    pairs.append((entry.name, package))
                }
            }
        }
        moveToHomebrew(pairs, state: state)
    }

    /// Lets Homebrew take over an app that is already installed.
    @discardableResult
    func adopt(_ package: BrewPackage, state: AppState) async -> Bool {
        let key = package.id
        working.insert(key)
        logs[key] = []
        // The apps from the web this cask replaces: their names, before the scan sees them as Homebrew apps.
        let webNames = otherMatches.filter { $0.value.id == package.id }.map(\.key)
        let missing = !Brew.isInstalled
        if missing { state.status = "Setting up Homebrew first, one moment. This takes a few minutes." }
        let result = await Task.detached { Brew.adopt(package) }.value
        if missing { state.status = nil }
        working.remove(key)
        if result.ok {
            moveToHomebrew(webNames.map { (web: $0, package: package) }, state: state)
            await refreshEverything()
            return true
        }
        if !Privileged.cancelledByUser {
            let text = result.combined.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.lowercased().contains("operation not permitted") {
                // macOS protects apps from being changed by other apps unless they were allowed to: no log, just the way out.
                state.errorMessage = "To change \(package.name), Ignition needs your OK in Privacy & Security › App Management. Switch Ignition on there, reopen Ignition, and try again."
            } else {
                state.errorMessage = "Homebrew could not take over \(package.name).\n\n" + String(text.suffix(500))
            }
        }
        return false
    }
}

/// Opens a web search for the app's installer.
func openInstallerSearch(for name: String) {
    var parts = URLComponents(string: "https://www.google.com/search")!
    parts.queryItems = [URLQueryItem(name: "q", value: "\(name) download for macOS")]
    if let url = parts.url { NSWorkspace.shared.open(url) }
}

/// Moves an app to the Trash. Apps installed with an admin password belong to root, and a plain move is refused
/// ("you don't have permission"): then Finder does it (it can ask for the password), and as a last resort the
/// move runs with administrator rights.
nonisolated func trashApp(at path: String) -> ShellResult {
    let url = URL(fileURLWithPath: path)
    if (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil { return ShellResult(status: 0, out: "", err: "") }

    let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    let finder = Shell.run("osascript", ["-e", "tell application \"Finder\" to delete (POSIX file \"\(escaped)\" as alias)"])
    if finder.ok { return finder }

    let trash = AppPaths.home + "/.Trash/"
    let name = url.lastPathComponent
    var target = trash + name
    if FileManager.default.fileExists(atPath: target) { target = trash + (name as NSString).deletingPathExtension + " " + String(Int(Date().timeIntervalSince1970)) + ".app" }
    return Privileged.run("/bin/mv \(Shell.quote(path)) \(Shell.quote(target))")
}
