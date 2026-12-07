import SwiftUI
import IgnitionCore

/// One understandable change in a profile, instead of a line of JSON.
struct PlanChange: Identifiable {
    enum Kind { case added, removed, changed }
    let id = UUID()
    let profile: String
    let kind: Kind
    let symbol: String
    let title: String
    var detail: String?
    var prefID: String?
    /// Puts the profile back the way it was (only for changes made on this Mac).
    var undo: ((inout Profile) -> Void)?
}

extension PlanChange.Kind {
    var symbol: String {
        switch self {
        case .added: return "plus.circle.fill"
        case .removed: return "minus.circle.fill"
        case .changed: return "pencil.circle.fill"
        }
    }
    var color: Color {
        switch self {
        case .added: return .green
        case .removed: return .red
        case .changed: return .orange
        }
    }
}

/// A profile as it was and as it is, plus the files that changed in its folder.
struct ProfileDelta {
    let name: String
    let old: Profile?
    let new: Profile?
    let dotfiles: [(status: String, path: String)]
    /// It was renamed: what it was called.
    var formerName: String?

    /// A renamed profile shows up as one that is gone and one that is new: makes it one again.
    static func joiningRenames(_ deltas: [ProfileDelta]) -> [ProfileDelta] {
        func file(_ path: String) -> String {
            if path.contains("/wallpaper/") { return "wallpaper/" + (path.components(separatedBy: "/wallpaper/").last ?? path) }
            return path.components(separatedBy: "/dotfiles/").last ?? path
        }
        var out = deltas
        for delta in deltas where delta.old == nil {
            guard let new = delta.new,
                  let gone = out.first(where: { $0.new == nil && $0.old != nil && new.formerNames.contains($0.name) }) else { continue }
            // A file that moved along with the profile did not change.
            let moved = Set(gone.dotfiles.map { file($0.path) }).intersection(delta.dotfiles.map { file($0.path) })
            let dot = (gone.dotfiles + delta.dotfiles).filter { !moved.contains(file($0.path)) && $0.status != "R" }
            out.removeAll { $0.name == gone.name }
            if let i = out.firstIndex(where: { $0.name == delta.name }) {
                out[i] = ProfileDelta(name: delta.name, old: gone.old, new: new, dotfiles: dot, formerName: gone.name)
            }
        }
        return out
    }
}

@MainActor
extension AppState {
    /// Reads both sides of a diff off the main thread.
    nonisolated static func loadDeltas(sync: GitSync, side: GitSync.DiffSide, folder: String) -> [ProfileDelta] {
        let paths = sync.changedPaths(side)
        let marker = folder + "/profiles/"
        var names: [String: [(status: String, path: String)]] = [:]
        for entry in paths where entry.path.hasPrefix(marker) {
            let rest = entry.path.dropFirst(marker.count)
            guard let name = rest.split(separator: "/").first.map(String.init) else { continue }
            names[name, default: []].append(entry)
        }
        let (oldRev, newRev): (GitSync.Revision, GitSync.Revision) = side == .mine ? (.base, .working) : (.base, .remote)
        func decode(_ name: String, _ rev: GitSync.Revision) -> Profile? {
            guard let data = sync.fileData("\(folder)/profiles/\(name)/profile.json", at: rev) else { return nil }
            return try? ConfigStore.profile(from: data)
        }
        // A rename is listed under the new path only: look at what it was called as well.
        for name in Array(names.keys) {
            for former in decode(name, newRev)?.formerNames ?? [] where names[former] == nil && decode(former, newRev) == nil {
                names[former] = []
            }
        }
        return ProfileDelta.joiningRenames(names.keys.sorted().map { name in
            // Files of the profile besides its data: dotfiles and the wallpaper.
            let dot = (names[name] ?? []).filter { $0.path.contains("/\(name)/dotfiles/") || $0.path.contains("/\(name)/wallpaper/") }
            return ProfileDelta(name: name, old: decode(name, oldRev), new: decode(name, newRev), dotfiles: dot)
        })
    }

    func planChanges(_ delta: ProfileDelta) -> [PlanChange] {
        let name = delta.name
        var out: [PlanChange] = []

        func add(_ kind: PlanChange.Kind, _ symbol: String, _ title: String, detail: String? = nil,
                 pref: String? = nil, undo: ((inout Profile) -> Void)? = nil) {
            out.append(PlanChange(profile: name, kind: kind, symbol: symbol, title: title, detail: detail, prefID: pref, undo: undo))
        }

        switch (delta.old, delta.new) {
        case (nil, let new?):
            // A setup that is still empty is nothing to report.
            if !(simpleMode && new == Profile()) {
                add(.added, "plus.square.on.square", simpleMode ? "Setup started" : "Profile created",
                    detail: {
                        let apps = new.packages.casks.count + new.packages.brews.count + new.packages.mas.count + new.packages.manual.count
                            + new.packages.github.count
                        return "\(new.preferences.count) setting\(new.preferences.count == 1 ? "" : "s"), \(apps) app\(apps == 1 ? "" : "s")"
                    }())
            }
        case (_?, nil):
            add(.removed, "trash", simpleMode ? "Setup removed" : "Profile deleted")
        case (let old?, let new?):
            if let former = delta.formerName, !simpleMode {
                add(.changed, "pencil", "Renamed", detail: "\(former == "default" ? "Saved" : former.capitalized) → \(name.capitalized)")
            }
            // Settings
            let oldP = old.preferences, newP = new.preferences
            for id in Set(oldP.keys).union(newP.keys).sorted() {
                guard let def = PreferenceCatalog.byID[id], oldP[id] != newP[id] else { continue }
                let o = oldP[id], n = newP[id]
                let kind: PlanChange.Kind = o == nil ? .added : (n == nil ? .removed : .changed)
                let detail: String
                switch kind {
                case .added: detail = formatted(def, n)
                case .removed: detail = "was \(formatted(def, o))"
                case .changed: detail = "\(formatted(def, o)) → \(formatted(def, n))"
                }
                add(kind, def.category.symbol, "\(def.category.title) · \(def.title)", detail: detail, pref: id) { $0.preferences[id] = o }
            }
            // Packages
            func entries(_ label: String, _ symbol: String, _ key: WritableKeyPath<Packages, [PackageEntry]>) {
                let o = old.packages[keyPath: key], n = new.packages[keyPath: key]
                for e in n where !o.contains(where: { $0.name == e.name }) {
                    add(.added, symbol, e.name, detail: label) { $0.packages[keyPath: key].removeAll { $0.name == e.name } }
                }
                for e in o where !n.contains(where: { $0.name == e.name }) {
                    add(.removed, symbol, e.name, detail: label) { $0.packages[keyPath: key].append(e) }
                }
            }
            entries("app", "app.fill", \.casks)
            entries("command line tool", "terminal.fill", \.brews)
            entries("VS Code extension", "chevron.left.forwardslash.chevron.right", \.vscode)
            entries("app from other sources", "globe", \.manual)
            for tool in ExtensionTool.all where tool.id != "vscode" {
                let o = old.packages.extensions[tool.id] ?? [], n = new.packages.extensions[tool.id] ?? []
                let toolID = tool.id
                for e in n where !o.contains(where: { $0.name == e.name }) {
                    add(.added, tool.symbol, e.name, detail: "\(tool.title) extension") {
                        $0.packages.extensions[toolID]?.removeAll { $0.name == e.name }
                    }
                }
                for e in o where !n.contains(where: { $0.name == e.name }) {
                    add(.removed, tool.symbol, e.name, detail: "\(tool.title) extension") {
                        $0.packages.extensions[toolID, default: []].append(e)
                    }
                }
            }
            for t in new.packages.github where !old.packages.github.contains(where: { $0.name == t.name }) {
                add(.added, "arrow.down.circle", t.name, detail: "from GitHub") { $0.packages.github.removeAll { $0.name == t.name } }
            }
            for t in old.packages.github where !new.packages.github.contains(where: { $0.name == t.name }) {
                add(.removed, "arrow.down.circle", t.name, detail: "from GitHub") { $0.packages.github.append(t) }
            }
            for m in new.packages.mas where !old.packages.mas.contains(where: { $0.id == m.id }) {
                add(.added, "app.badge", m.name, detail: "App Store") { $0.packages.mas.removeAll { $0.id == m.id } }
            }
            for m in old.packages.mas where !new.packages.mas.contains(where: { $0.id == m.id }) {
                add(.removed, "app.badge", m.name, detail: "App Store") { $0.packages.mas.append(m) }
            }
            for item in new.packages.ignored where !old.packages.ignored.contains(where: { $0.key == item.key }) {
                add(.added, "eye.slash", item.title, detail: "ignored") { $0.packages.ignored.removeAll { $0.key == item.key } }
            }
            for item in old.packages.ignored where !new.packages.ignored.contains(where: { $0.key == item.key }) {
                add(.removed, "eye.slash", item.title, detail: "no longer ignored") { $0.packages.ignored.append(item) }
            }
            for t in Set(new.packages.taps).subtracting(old.packages.taps).sorted() {
                add(.added, "shippingbox", t, detail: "tap") { $0.packages.taps.removeAll { $0 == t } }
            }
            for t in Set(old.packages.taps).subtracting(new.packages.taps).sorted() {
                add(.removed, "shippingbox", t, detail: "tap") { $0.packages.taps.append(t) }
            }
            // Dock
            let oldDock = old.dock ?? [], newDock = new.dock ?? []
            // Items compare by content: the ids are made up fresh every time a profile is read.
            func key(_ d: DockItem) -> String {
                "\(d.kind.rawValue)|\(d.path ?? "")|\(d.kind == .folder ? "\(d.folderDisplay.rawValue)/\(d.folderView.rawValue)/\(d.folderSort.rawValue)" : "")"
            }
            if oldDock.map(key) != newDock.map(key), oldDock.isEmpty || newDock.isEmpty {
                // A whole layout appeared or went away: one line, not one per item.
                let count = newDock.filter { $0.kind == .app || $0.kind == .folder }.count
                if newDock.isEmpty { add(.removed, "dock.rectangle", "Dock layout", detail: "removed") { $0.dock = old.dock } }
                else { add(.added, "dock.rectangle", "Dock layout", detail: "\(count) item\(count == 1 ? "" : "s")") { $0.dock = old.dock } }
            } else if oldDock.map(key) != newDock.map(key) {
                let oldPaths = oldDock.compactMap(\.path), newPaths = newDock.compactMap(\.path)
                let added = newDock.filter { $0.path != nil && !oldPaths.contains($0.path!) }
                let removed = oldDock.filter { $0.path != nil && !newPaths.contains($0.path!) }
                for d in added { add(.added, "dock.rectangle", d.title, detail: "Dock") { $0.dock = old.dock } }
                for d in removed { add(.removed, "dock.rectangle", d.title, detail: "Dock") { $0.dock = old.dock } }
                // What both sides still have: did the order, the spacers or a folder's options change?
                let keptOld = oldDock.filter { $0.path == nil || newPaths.contains($0.path!) }
                let keptNew = newDock.filter { $0.path == nil || oldPaths.contains($0.path!) }
                if keptOld.map(key) != keptNew.map(key) {
                    let samePaths = keptOld.compactMap(\.path) == keptNew.compactMap(\.path)
                    let title = samePaths ? "Dock spacers or folder options" : "Dock order"
                    add(.changed, "dock.rectangle", title, detail: "Dock") { $0.dock = old.dock }
                }
            }
            // Login apps, folders, sidebar
            for a in Set(new.startup.apps).subtracting(old.startup.apps).sorted() {
                add(.added, "power", a, detail: "login app") { $0.startup.apps.removeAll { $0 == a } }
            }
            for a in Set(old.startup.apps).subtracting(new.startup.apps).sorted() {
                add(.removed, "power", a, detail: "login app") { $0.startup.apps.append(a) }
            }
            for d in new.directories where !old.directories.contains(where: { $0.path == d.path }) {
                add(.added, "folder.badge.plus", d.path, detail: "folder") { $0.directories.removeAll { $0.path == d.path } }
            }
            for d in old.directories where !new.directories.contains(where: { $0.path == d.path }) {
                add(.removed, "folder.badge.plus", d.path, detail: "folder") { $0.directories.append(d) }
            }
            // Same folder, new description.
            for d in new.directories {
                guard let before = old.directories.first(where: { $0.path == d.path }),
                      (before.comment ?? "") != (d.comment ?? "") else { continue }
                let was = (before.comment ?? "").isEmpty ? "no description" : "“\(before.comment ?? "")”"
                let now = (d.comment ?? "").isEmpty ? "no description" : "“\(d.comment ?? "")”"
                add(.changed, "folder.badge.plus", d.path, detail: "description: \(was) → \(now)") {
                    if let i = $0.directories.firstIndex(where: { $0.path == d.path }) { $0.directories[i].comment = before.comment }
                }
            }
            // Finder favorites, itemized like the Dock (one line when a whole list appears or goes away).
            let oldSide = old.finderSidebar ?? [], newSide = new.finderSidebar ?? []
            func sideKey(_ i: SidebarItem) -> String { "\(i.name)|\(i.path)" }
            if oldSide.map(sideKey) != newSide.map(sideKey) {
                if oldSide.isEmpty || newSide.isEmpty {
                    if newSide.isEmpty { add(.removed, "sidebar.left", "Finder favorites", detail: "removed") { $0.finderSidebar = old.finderSidebar } }
                    else { add(.added, "sidebar.left", "Finder favorites", detail: "\(newSide.count) item\(newSide.count == 1 ? "" : "s")") { $0.finderSidebar = old.finderSidebar } }
                } else {
                    let oldPaths = Set(oldSide.map(\.path)), newPaths = Set(newSide.map(\.path))
                    for i in newSide where !oldPaths.contains(i.path) { add(.added, "sidebar.left", i.name, detail: "Finder favorite") { $0.finderSidebar = old.finderSidebar } }
                    for i in oldSide where !newPaths.contains(i.path) { add(.removed, "sidebar.left", i.name, detail: "Finder favorite") { $0.finderSidebar = old.finderSidebar } }
                    let keptOld = oldSide.filter { newPaths.contains($0.path) }.map(sideKey)
                    let keptNew = newSide.filter { oldPaths.contains($0.path) }.map(sideKey)
                    if keptOld != keptNew { add(.changed, "sidebar.left", "Finder favorites order", detail: "Finder favorites") { $0.finderSidebar = old.finderSidebar } }
                }
            }
            // Menu bar and looks
            for app in Set(old.menuBarApps.keys).union(new.menuBarApps.keys).sorted() where old.menuBarApps[app] != new.menuBarApps[app] {
                let o = old.menuBarApps[app], n = new.menuBarApps[app]
                let kind: PlanChange.Kind = o == nil ? .added : (n == nil ? .removed : .changed)
                let detail = n.map { "menu bar: \($0.label.lowercased())" } ?? "menu bar: no longer listed"
                add(kind, "menubar.rectangle", app, detail: detail) { $0.menuBarApps[app] = o }
            }
            if old.color != new.color { add(.changed, "paintpalette", "Color") { $0.color = old.color } }
            if old.icon != new.icon { add(.changed, "star", "Icon") { $0.icon = old.icon } }
        default:
            break
        }

        // The wallpaper: a new picture replaces the old file, so one row for both.
        let wallpaper = delta.dotfiles.filter { $0.path.contains("/wallpaper/") }
        if let picture = wallpaper.first(where: { $0.status != "D" }) {
            let name = picture.path.components(separatedBy: "/wallpaper/").last ?? picture.path
            add(wallpaper.contains { $0.status == "D" } || picture.status != "A" ? .changed : .added, "photo", "Wallpaper", detail: name)
        } else if let gone = wallpaper.first {
            add(.removed, "photo", "Wallpaper", detail: gone.path.components(separatedBy: "/wallpaper/").last)
        }
        for file in delta.dotfiles where !file.path.contains("/wallpaper/") {
            let rel = file.path.components(separatedBy: "/dotfiles/").last ?? file.path
            let kind: PlanChange.Kind = file.status == "A" ? .added : (file.status == "D" ? .removed : .changed)
            add(kind, "doc.text", "~/\(rel)", detail: "dotfile")
        }
        return out
    }

    /// Jumps to a setting: opens its page, scrolls to it and flashes the row.
    func reveal(_ prefID: String) {
        guard let def = PreferenceCatalog.byID[prefID] else { return }
        navigate(to: .pref(def.category))
        focusPref = prefID
    }

    func undo(_ change: PlanChange) {
        guard let undo = change.undo, var profile = profiles[change.profile] else { return }
        undo(&profile)
        profiles[change.profile] = profile
        persist(change.profile)
    }

    /// Applies a redo made by `redoPatch` to the profile as it is now.
    func redo(_ patch: (inout Profile) -> Void, profile name: String) {
        guard var profile = profiles[name] else { return }
        patch(&profile)
        profiles[name] = profile
        persist(name)
    }

    /// Re-applies exactly what an undo took away: only the values that differ between the
    /// profile before and after the undo are put back, so other edits made meanwhile survive.
    nonisolated static func redoPatch(before: Profile, after: Profile) -> (inout Profile) -> Void {
        func object(_ profile: Profile) -> [String: Any] {
            guard let data = try? JSONEncoder().encode(profile),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            return json
        }
        // Paths (and the value they had before the undo, nil = absent) that the undo changed.
        var patches: [(path: [String], value: Any?)] = []
        func diff(_ a: Any?, _ b: Any?, _ path: [String]) {
            if let a = a as? [String: Any], let b = b as? [String: Any] {
                for key in Set(a.keys).union(b.keys) { diff(a[key], b[key], path + [key]) }
            } else if let a = a as AnyObject?, let b = b as AnyObject?, a.isEqual(b) {
                return
            } else if a == nil && b == nil {
                return
            } else {
                patches.append((path, a))
            }
        }
        diff(object(before), object(after), [])

        func apply(_ value: Any?, at path: ArraySlice<String>, to node: inout [String: Any]) {
            guard let key = path.first else { return }
            if path.count == 1 {
                node[key] = value
            } else {
                var child = node[key] as? [String: Any] ?? [:]
                apply(value, at: path.dropFirst(), to: &child)
                node[key] = child
            }
        }
        return { profile in
            var json = object(profile)
            for patch in patches { apply(patch.value, at: patch.path[...], to: &json) }
            guard let data = try? JSONSerialization.data(withJSONObject: json),
                  let restored = try? ConfigStore.profile(from: data) else { return }
            profile = restored
        }
    }
}
