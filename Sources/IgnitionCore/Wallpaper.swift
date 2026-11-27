import Foundation
import CryptoKit

/// A profile's wallpaper: one picture, kept as a file in the profile's folder (`profiles/<name>/wallpaper/`), not in
/// profile.json, so an older Ignition that saves the profile leaves it alone.
///
/// On a Mac it goes on every display. A login agent keeps it there: it runs when you log in and whenever macOS rewrites
/// its display list (a display was connected), and sets the picture on each display that shows another one. It does
/// that through AppKit from a JavaScript for Automation script, which needs no Automation permission.
public enum Wallpaper {
    public static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp"]
    private static let fm = FileManager.default

    public static func isImage(_ url: URL) -> Bool { imageExtensions.contains(url.pathExtension.lowercased()) }

    // MARK: In a profile

    public static func folder(_ profile: String) -> URL {
        AppPaths.profileDir(profile).appendingPathComponent("wallpaper", isDirectory: true)
    }

    /// The profile's wallpaper, if it has one.
    public static func file(of profile: String) -> URL? {
        ((try? fm.contentsOfDirectory(at: folder(profile), includingPropertiesForKeys: nil)) ?? [])
            .filter(isImage)
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .first
    }

    /// Makes this picture the profile's wallpaper (replacing the one it had). `name`: the file name to keep it under
    /// (macOS's own copy has a made-up one; the original's name is nicer).
    public static func save(_ source: URL, to profile: String, name: String? = nil) throws {
        let dir = folder(profile)
        let fileName = name ?? source.lastPathComponent
        // Copied aside first: the picture may be the profile's own file.
        let staged = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + fileName)
        try fm.copyItem(at: source.resolvingSymlinksInPath(), to: staged)
        if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.moveItem(at: staged, to: dir.appendingPathComponent(fileName))
    }

    /// macOS keeps its own full-size copy of a picture wallpaper (in the wallpaper image extension's cache), so the
    /// desktop still shows it after the original file was deleted. Nothing says which copy belongs to which picture:
    /// the newest one is taken (the one set last).
    public static func macOSCopy() -> URL? {
        let caches = URL(fileURLWithPath: AppPaths.home + "/Library/Containers/com.apple.wallpaper.extension.image/Data/Library/Caches")
        let files = (try? fm.contentsOfDirectory(at: caches, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter(isImage).max { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
    }

    /// The file a display's picture can be saved from: the picture itself, or, when it was deleted since, macOS's copy.
    public static func savableFile(for path: String) -> URL? {
        let url = URL(fileURLWithPath: path)
        guard isImage(url) else { return nil }
        if fm.fileExists(atPath: path) { return url }
        return macOSCopy()
    }

    public static func remove(from profile: String) throws {
        let dir = folder(profile)
        if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
    }

    /// The wallpaper a Mac with these profiles (bottom to top) gets: the topmost one that has one.
    public static func effective(layers: [String]) -> URL? {
        layers.reversed().lazy.compactMap(file(of:)).first
    }

    /// Whether two pictures are the same file content.
    public static func same(_ a: URL, _ b: URL) -> Bool {
        fm.contentsEqual(atPath: a.resolvingSymlinksInPath().path, andPath: b.resolvingSymlinksInPath().path)
    }

    // MARK: On this Mac

    private static var installedFolder: URL { URL(fileURLWithPath: expandTilde("~/.ignition/wallpaper"), isDirectory: true) }
    private static let scriptPath = "~/.ignition/wallpaper.js"
    private static let agentPath = "~/Library/LaunchAgents/me.marosi.ignition.wallpaper.plist"
    private static let label = "me.marosi.ignition.wallpaper"
    /// macOS rewrites these when the displays change: the Mac's list, and the user's own copy (named after the Mac).
    private static var displaysFiles: [String] {
        let byHost = AppPaths.home + "/Library/Preferences/ByHost"
        let own = ((try? fm.contentsOfDirectory(atPath: byHost)) ?? [])
            .filter { $0.hasPrefix("com.apple.windowserver.displays.") && $0.hasSuffix(".plist") }
            .map { byHost + "/" + $0 }
        return ["/Library/Preferences/com.apple.windowserver.displays.plist"] + own
    }

    /// Where the picture is put on this Mac: named after its content, so a new picture never reuses a path macOS
    /// already shows (it would keep the old image).
    private static func installedPath(for file: URL) -> URL? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let hash = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        return installedFolder.appendingPathComponent("wallpaper-\(hash).\(file.pathExtension.lowercased())")
    }

    /// The picture of every display now (one path per display). Screenshot mode: IGNITION_DEMO_WALLPAPER.
    public static func current() -> [String] {
        let env = ProcessInfo.processInfo.environment
        if env["IGNITION_DEMO"] != nil { return (env["IGNITION_DEMO_WALLPAPER"] ?? "").isEmpty ? [] : [env["IGNITION_DEMO_WALLPAPER"]!] }
        let js = """
        ObjC.import("AppKit"); var ws = $.NSWorkspace.sharedWorkspace; var s = $.NSScreen.screens; var out = [];
        for (var i = 0; i < s.count; i++) { var u = ws.desktopImageURLForScreen(s.objectAtIndex(i)); if (!u.isNil()) out.push(u.path.js) }
        out.join("\\n")
        """
        return Shell.run("osascript", ["-l", "JavaScript", "-e", js]).out
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The agent that keeps the wallpaper on new displays is set up.
    public static var isKept: Bool { fm.fileExists(atPath: expandTilde(agentPath)) }

    /// Every display shows this picture, and new ones will.
    public static func isCurrent(_ file: URL) -> Bool {
        guard isKept, let target = installedPath(for: file), fm.fileExists(atPath: target.path) else { return false }
        let screens = current()
        return !screens.isEmpty && screens.allSatisfy { $0 == target.path }
    }

    /// Puts the picture on every display now, and keeps it there (also on displays connected later).
    public static func apply(_ file: URL, log: (String) -> Void) -> Bool {
        // Screenshot mode touches nothing of the real Mac (as with settings, see DefaultsService).
        if ProcessInfo.processInfo.environment["IGNITION_DEMO"] != nil { log("Wallpaper \(file.lastPathComponent) (demo: not set)"); return true }
        guard let target = installedPath(for: file) else { log("The wallpaper \(file.lastPathComponent) could not be read."); return false }
        do {
            try fm.createDirectory(at: installedFolder, withIntermediateDirectories: true)
            for old in (try? fm.contentsOfDirectory(at: installedFolder, includingPropertiesForKeys: nil)) ?? [] where old != target {
                try? fm.removeItem(at: old)
            }
            if !fm.fileExists(atPath: target.path) { try fm.copyItem(at: file.resolvingSymlinksInPath(), to: target) }

            let script = URL(fileURLWithPath: expandTilde(scriptPath))
            try fm.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
            try scriptText(target.path).write(to: script, atomically: true, encoding: .utf8)

            let agent = URL(fileURLWithPath: expandTilde(agentPath))
            try fm.createDirectory(at: agent.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: agent.path) { Shell.run("launchctl", ["bootout", "gui/\(getuid())", agent.path]) }
            try agentText(script: script.path, watching: displaysFiles).write(to: agent, atomically: true, encoding: .utf8)
            Shell.run("launchctl", ["bootstrap", "gui/\(getuid())", agent.path])

            let now = Shell.run("osascript", ["-l", "JavaScript", script.path])
            guard now.ok else { log("The wallpaper could not be set: \(now.combined)"); return false }
            log("Wallpaper \(file.lastPathComponent) on every display (also on displays connected later)")
            return true
        } catch {
            log("The wallpaper could not be set: \(error.localizedDescription)")
            return false
        }
    }

    /// No profile of this Mac has a wallpaper any more: new displays are left alone (the picture stays as it is).
    public static func stopKeeping(log: (String) -> Void) {
        if ProcessInfo.processInfo.environment["IGNITION_DEMO"] != nil { return }
        let agent = expandTilde(agentPath)
        if fm.fileExists(atPath: agent) {
            Shell.run("launchctl", ["bootout", "gui/\(getuid())", agent])
            try? fm.removeItem(atPath: agent)
        }
        try? fm.removeItem(atPath: expandTilde(scriptPath))
        log("The wallpaper is no longer kept on new displays")
    }

    /// Sets the picture on every display that shows another one. Run by the agent, it first waits a moment, so a
    /// display that was just connected is there.
    static func scriptText(_ path: String) -> String {
        let quoted = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return """
        // Ignition: keeps the wallpaper on every display.
        ObjC.import("AppKit");
        function run(argv) {
            if (argv.length > 0 && argv[0] === "wait") delay(3);
            var path = "\(quoted)";
            if (!$.NSFileManager.defaultManager.fileExistsAtPath(path)) return;
            var url = $.NSURL.fileURLWithPath(path);
            var ws = $.NSWorkspace.sharedWorkspace;
            var screens = $.NSScreen.screens;
            for (var i = 0; i < screens.count; i++) {
                var screen = screens.objectAtIndex(i);
                var now = ws.desktopImageURLForScreen(screen);
                if (now.isNil() || now.path.js !== path) ws.setDesktopImageURLForScreenOptionsError(url, screen, $({}), null);
            }
        }
        """
    }

    static func agentText(script: String, watching files: [String]) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(label)</string>
            <key>ProgramArguments</key><array><string>/usr/bin/osascript</string><string>-l</string><string>JavaScript</string><string>\(script)</string><string>wait</string></array>
            <key>RunAtLoad</key><true/>
            <key>WatchPaths</key><array>\(files.map { "<string>\($0)</string>" }.joined())</array>
            <key>KeepAlive</key><false/>
        </dict>
        </plist>
        """
    }
}
