import Foundation

public struct DotfileEntry: Identifiable, Hashable {
    public enum State: String { case linked, copied, missing, conflict, outdatedCopy }
    public let relativePath: String
    public let profile: String
    public let source: URL
    public let destination: URL
    public let copy: Bool
    public var state: State
    public var id: String { relativePath }
}

public enum Dotfiles {
    private static let fm = FileManager.default
    private static let ignored: Set<String> = [".DS_Store", ".gitkeep"]

    /// All dotfiles of the given layered profiles; later profiles win per path.
    public static func scan(profiles: [String], copyFiles: [String]) -> [DotfileEntry] {
        let map = files(of: profiles)
        let home = URL(fileURLWithPath: AppPaths.home)
        return map.keys.sorted().map { rel in
            let (profile, source) = map[rel]!
            let dest = home.appendingPathComponent(rel)
            let copy = copyFiles.contains(rel)
            var entry = DotfileEntry(relativePath: rel, profile: profile, source: source, destination: dest, copy: copy, state: .missing)
            entry.state = state(of: entry)
            return entry
        }
    }

    /// The tracked paths (relative to $HOME) of these profiles, without checking the home folder: cheap enough for counts.
    public static func trackedPaths(profiles: [String]) -> [String] {
        files(of: profiles).keys.sorted()
    }

    /// Relative path to (owning profile, file in the profile); later profiles win.
    private static func files(of profiles: [String]) -> [String: (String, URL)] {
        var map: [String: (String, URL)] = [:]
        for name in profiles {
            let root = AppPaths.dotfilesDir(name)
            // Relative URLs from the enumerator itself: right even when the folder sits behind a symlink (/tmp).
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                             options: [.producesRelativePathURLs]) else { continue }
            for case let url as URL in walker {
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values?.isRegularFile == true || values?.isSymbolicLink == true else { continue }
                if ignored.contains(url.lastPathComponent) { continue }
                map[url.relativePath] = (name, root.appendingPathComponent(url.relativePath))
            }
        }
        return map
    }

    public static func state(of e: DotfileEntry) -> DotfileEntry.State {
        let path = e.destination.path
        guard (try? fm.attributesOfItem(atPath: path)) != nil else { return .missing }
        if e.copy {
            // A symlink left from when the file was linked still has to be replaced by a real copy.
            if (try? fm.destinationOfSymbolicLink(atPath: path)) != nil { return .outdatedCopy }
            return fm.contentsEqual(atPath: e.source.path, andPath: path) ? .copied : .outdatedCopy
        }
        if let target = try? fm.destinationOfSymbolicLink(atPath: path), target == e.source.path { return .linked }
        return .conflict
    }

    /// Links (or copies) one file. An existing different file is moved to ~/.ignition-backup first.
    public static func apply(_ e: DotfileEntry, log: (String) -> Void) throws {
        try fm.createDirectory(at: e.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? fm.attributesOfItem(atPath: e.destination.path)) != nil {
            if state(of: e) == .linked || state(of: e) == .copied { return }
            let backup = AppPaths.backups
                .appendingPathComponent(ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-"))
                .appendingPathComponent(e.relativePath)
            try fm.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: e.destination, to: backup)
            log("Backed up ~/\(e.relativePath)")
        }
        if e.copy {
            try fm.copyItem(at: e.source, to: e.destination)
            log("Copied ~/\(e.relativePath)")
        } else {
            try fm.createSymbolicLink(at: e.destination, withDestinationURL: e.source)
            log("Linked ~/\(e.relativePath)")
        }
    }

    /// Moves a file (or every file in a folder) from $HOME into the profile's dotfiles
    /// and links it back, so the repo becomes the source of truth.
    public static func adopt(_ url: URL, into profile: String, copy: Bool = false) throws -> [String] {
        let home = AppPaths.home
        guard url.path.hasPrefix(home + "/") else {
            throw NSError(domain: "Ignition", code: 2, userInfo: [NSLocalizedDescriptionKey: "Only files inside your home folder can be tracked."])
        }
        var adopted: [String] = []
        var isDir: ObjCBool = false
        fm.fileExists(atPath: url.path, isDirectory: &isDir)
        let files: [URL]
        if isDir.boolValue {
            files = (fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey])?.compactMap { $0 as? URL } ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true && !ignored.contains($0.lastPathComponent) }
        } else {
            files = [url]
        }
        for file in files {
            let rel = String(file.path.dropFirst(home.count + 1))
            let target = AppPaths.dotfilesDir(profile).appendingPathComponent(rel)
            // Already linked to the repo: copying it over itself would delete the only copy.
            if (try? fm.destinationOfSymbolicLink(atPath: file.path)) == target.path { continue }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            // A link (for example into a dotfiles repository) is saved as the file it points to.
            try fm.copyItem(at: file.resolvingSymlinksInPath(), to: target)
            // A test run never replaces files in the real home folder.
            if !copy && !AppPaths.isTestRun {
                try fm.removeItem(at: file)
                try fm.createSymbolicLink(at: file, withDestinationURL: target)
            }
            adopted.append(rel)
        }
        return adopted
    }

    /// The profiles (of these) that have a file for this path.
    public static func profiles(having relativePath: String, among names: [String]) -> [String] {
        names.filter { fm.fileExists(atPath: AppPaths.dotfilesDir($0).appendingPathComponent(relativePath).path) }
    }

    /// Puts the same file into another profile too (the home folder is left as it is).
    public static func include(_ e: DotfileEntry, in profile: String) throws {
        let target = AppPaths.dotfilesDir(profile).appendingPathComponent(e.relativePath)
        guard !fm.fileExists(atPath: target.path) else { return }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: e.source.resolvingSymlinksInPath(), to: target)
    }

    /// Takes the file out of its profile. When the home folder links to it, the link moves to `fallback` (another
    /// profile's file for the same path); without one, the file itself is put back in its place, so nothing on this
    /// Mac goes missing.
    public static func exclude(_ e: DotfileEntry, fallback: URL?) throws {
        if e.state == .linked {
            try fm.removeItem(at: e.destination)
            if let fallback { try fm.createSymbolicLink(at: e.destination, withDestinationURL: fallback) }
            else { try fm.copyItem(at: e.source.resolvingSymlinksInPath(), to: e.destination) }
        }
        try fm.removeItem(at: e.source)
    }

    /// Moves a tracked file to another profile's folder, keeping the link in the home folder pointing at it.
    public static func move(_ e: DotfileEntry, to profile: String) throws {
        let target = AppPaths.dotfilesDir(profile).appendingPathComponent(e.relativePath)
        if fm.fileExists(atPath: target.path) {
            throw NSError(domain: "Ignition", code: 3, userInfo: [NSLocalizedDescriptionKey:
                "\(profile.capitalized) already has ~/\(e.relativePath)."])
        }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let wasLinked = e.state == .linked
        if wasLinked { try fm.removeItem(at: e.destination) }
        try fm.moveItem(at: e.source, to: target)
        if wasLinked { try fm.createSymbolicLink(at: e.destination, withDestinationURL: target) }
    }

    /// Links in the home folder that point at this profile's files under a name it had before: points them at its
    /// folder of today.
    public static func followRename(of profile: String, from formerNames: [String]) {
        for (rel, file) in files(of: [profile]).mapValues(\.1) {
            let link = AppPaths.home + "/" + rel
            guard let target = try? fm.destinationOfSymbolicLink(atPath: link), target != file.path,
                  formerNames.contains(where: { AppPaths.dotfilesDir($0).appendingPathComponent(rel).path == target }),
                  !fm.fileExists(atPath: target) else { continue }
            try? fm.removeItem(atPath: link)
            try? fm.createSymbolicLink(at: URL(fileURLWithPath: link), withDestinationURL: file)
        }
    }

    public struct MergeError: LocalizedError {
        public let path: String
        public var errorDescription: String? {
            "“\(path)” is a file in one profile and a folder in the other, so they cannot be merged. Nothing was changed."
        }
    }

    /// Copies the files of one profile into another; `overwrite`: where both have a file, this one's wins. Everything is
    /// checked first, and nothing of `source` is touched: it is only to be deleted once this has succeeded.
    public static func copyFiles(of source: String, into target: String, overwrite: Bool) throws {
        let from = AppPaths.dotfilesDir(source), to = AppPaths.dotfilesDir(target)
        func isFolder(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        func exists(_ url: URL) -> Bool { (try? fm.attributesOfItem(atPath: url.path)) != nil }   // a dangling link too
        let found = files(of: [source]).keys.sorted()
        for rel in found {
            if isFolder(to.appendingPathComponent(rel)) { throw MergeError(path: rel) }
            var parent = (rel as NSString).deletingLastPathComponent
            while !parent.isEmpty {
                let url = to.appendingPathComponent(parent)
                if exists(url), !isFolder(url) { throw MergeError(path: parent) }
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        for rel in found {
            let dest = to.appendingPathComponent(rel)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if exists(dest) {
                guard overwrite else { continue }
                try fm.removeItem(at: dest)
            }
            try fm.copyItem(at: from.appendingPathComponent(rel), to: dest)
        }
    }

    public static func remove(_ e: DotfileEntry) throws {
        if e.state == .linked { try fm.removeItem(at: e.destination) }
        try fm.removeItem(at: e.source)
    }

    /// Well-known configuration files (paths relative to $HOME). Files that usually hold secrets (.npmrc, .netrc,
    /// docker and cloud credentials, SSH keys) are left out on purpose.
    public static let commonFiles: [String] = [
        // Shells
        ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".p10k.zsh", ".bashrc", ".bash_profile", ".profile", ".inputrc",
        ".aliases", ".exports", ".functions", ".hushlogin", ".env.sh",
        ".config/fish/config.fish", ".config/fish/fish_plugins", ".config/starship.toml",
        // Git
        ".gitconfig", ".gitignore_global", ".gitignore", ".config/git/config", ".config/git/ignore", ".config/gh/config.yml",
        ".config/lazygit/config.yml",
        // Editors
        ".vimrc", ".ideavimrc", ".config/nvim/init.lua", ".config/nvim/init.vim", ".editorconfig", ".nanorc",
        "Library/Application Support/Code/User/settings.json", "Library/Application Support/Code/User/keybindings.json",
        "Library/Application Support/Cursor/User/settings.json", "Library/Application Support/Cursor/User/keybindings.json",
        ".config/zed/settings.json", ".config/zed/keymap.json",
        // Terminals and tools
        ".tmux.conf", ".config/tmux/tmux.conf", ".config/ghostty/config", ".config/alacritty/alacritty.toml",
        ".config/kitty/kitty.conf", ".wezterm.lua", ".config/wezterm/wezterm.lua", ".config/btop/btop.conf",
        ".config/htop/htoprc", ".config/karabiner/karabiner.json", ".hammerspoon/init.lua", ".config/aerospace/aerospace.toml",
        ".aerospace.toml", ".ssh/config", ".curlrc", ".wgetrc", ".psqlrc", ".sqliterc", ".irbrc", ".gemrc",
        ".tool-versions", ".config/mise/config.toml", ".asdfrc",
    ]

    /// Common configuration files that exist on this Mac and are not tracked yet. A link counts too (for example
    /// into a dotfiles repository), unless it already points into Ignition's own data.
    public static func suggestions(tracked: Set<String>) -> [String] {
        let home = AppPaths.home
        let own = AppPaths.support.resolvingSymlinksInPath().path
        return commonFiles.filter { rel in
            let path = home + "/" + rel
            guard !tracked.contains(rel), fm.fileExists(atPath: path) else { return false }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue { return false }
            if let target = try? fm.destinationOfSymbolicLink(atPath: path) {
                let absolute = target.hasPrefix("/") ? target : (path as NSString).deletingLastPathComponent + "/" + target
                return !URL(fileURLWithPath: absolute).resolvingSymlinksInPath().path.hasPrefix(own)
            }
            return true
        }
    }
}
