import Foundation
import CoreGraphics

/// One resolution a display offers, in the terms System Settings uses: "looks like" size (points) and the pixels
/// macOS renders it with.
public struct DisplayModeInfo: Equatable {
    public var width: Int
    public var height: Int
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var refreshRate: Double
    /// macOS lists it as a mode to use for the desktop (not a TV timing or a stretched one).
    public var usable: Bool

    public init(width: Int, height: Int, pixelWidth: Int, pixelHeight: Int, refreshRate: Double = 60, usable: Bool = true) {
        self.width = width; self.height = height
        self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight
        self.refreshRate = refreshRate; self.usable = usable
    }

    /// Rendered at twice the size and scaled down ("Retina"): what System Settings' scaled resolutions are.
    public var isHiDPI: Bool { pixelWidth > width }
    public var area: Int { width * height }
}

/// "More Space": the scaled resolution at the far end of the slider in System Settings › Displays, which makes things
/// look the smallest and fits the most on the screen. Ignition sets it on every display, and a login agent does the
/// same for displays connected later (as for the wallpaper, see `Wallpaper`).
public enum DisplayModes {
    /// The largest "looks like" size among the scaled modes. `refresh` keeps a display on the refresh rate it runs now
    /// (a 120 Hz display stays at 120 Hz), when it has a More Space mode at that rate.
    public static func moreSpace(in modes: [DisplayModeInfo], refresh: Double? = nil) -> DisplayModeInfo? {
        let scaled = modes.filter { $0.usable && $0.isHiDPI }
        let same = refresh.map { r in scaled.filter { abs($0.refreshRate - r) < 1 } } ?? []
        let pool = same.isEmpty ? scaled : same
        return pool.max { a, b in
            a.area != b.area ? a.area < b.area : a.refreshRate < b.refreshRate
        }
    }

    /// Whether `mode` is what More Space means for this display (same size on screen, whatever the refresh rate).
    public static func isMoreSpace(_ mode: DisplayModeInfo, among modes: [DisplayModeInfo]) -> Bool {
        guard let target = moreSpace(in: modes, refresh: mode.refreshRate) else { return false }
        return mode.isHiDPI && mode.width == target.width && mode.height == target.height
    }

    // MARK: On this Mac

    /// The argument the login agent starts Ignition with: set More Space and quit, without opening a window.
    public static let agentArgument = "--more-space"
    private static let label = "me.marosi.ignition.displays"
    private static let agentPath = "~/Library/LaunchAgents/me.marosi.ignition.displays.plist"
    private static let fm = FileManager.default
    private static var demo: Bool { ProcessInfo.processInfo.environment["IGNITION_DEMO"] != nil }

    /// The agent that sets More Space on new displays is set up.
    public static var isKept: Bool { fm.fileExists(atPath: expandTilde(agentPath)) }

    /// Called first thing when the app starts. When the login agent started it, sets More Space and says so (the app
    /// quits then, before it shows anything).
    public static func handleLaunch(arguments: [String] = CommandLine.arguments) -> Bool {
        guard arguments.dropFirst().contains(agentArgument) else { return false }
        if arguments.contains("wait") { Thread.sleep(forTimeInterval: 3) }
        _ = applyToAll(moreSpace: true)
        return true
    }

    /// Every display is on its More Space mode and new ones will be.
    public static func isMoreSpaceEverywhere() -> Bool {
        guard isKept else { return false }
        let displays = activeDisplays()
        return !displays.isEmpty && displays.allSatisfy { id in
            guard let now = CGDisplayCopyDisplayMode(id) else { return false }
            return isMoreSpace(info(now), among: modes(of: id).map(info))
        }
    }

    /// On: More Space on every display now and on new ones. Off: the default resolution again, and new displays are
    /// left alone.
    @discardableResult
    public static func set(moreSpace on: Bool) -> ShellResult {
        if demo { return ShellResult(status: 0, out: "", err: "") }
        if on {
            do { try installAgent() } catch { return ShellResult(status: 1, out: "", err: "The login agent could not be set up: \(error.localizedDescription)") }
        } else {
            removeAgent()
        }
        let failed = applyToAll(moreSpace: on)
        return failed.isEmpty ? ShellResult(status: 0, out: "", err: "")
            : ShellResult(status: 1, out: "", err: "macOS did not switch the resolution of \(failed.joined(separator: ", ")).")
    }

    /// Sets the mode on every display; returns the ones that could not be changed (nothing to do is fine).
    private static func applyToAll(moreSpace on: Bool) -> [String] {
        var failed: [String] = []
        for id in activeDisplays() {
            // A mirrored display follows the one it mirrors.
            if CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay { continue }
            guard let now = CGDisplayCopyDisplayMode(id) else { continue }
            let all = modes(of: id)
            let wanted: CGDisplayMode?
            if on {
                wanted = moreSpace(in: all.map(info), refresh: now.refreshRate)
                    .flatMap { target in all.first { info($0) == target } }
            } else {
                wanted = all.first { $0.isUsableForDesktopGUI() && $0.ioFlags & 0x4 != 0 }   // kDisplayModeDefaultFlag
            }
            guard let wanted, !sameMode(wanted, now) else { continue }
            var config: CGDisplayConfigRef?
            guard CGBeginDisplayConfiguration(&config) == .success, let config else { failed.append(name(of: id)); continue }
            guard CGConfigureDisplayWithDisplayMode(config, id, wanted, nil) == .success,
                  CGCompleteDisplayConfiguration(config, .permanently) == .success else {
                CGCancelDisplayConfiguration(config)
                failed.append(name(of: id))
                continue
            }
        }
        return failed
    }

    private static func sameMode(_ a: CGDisplayMode, _ b: CGDisplayMode) -> Bool {
        info(a) == info(b)
    }

    private static func activeDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    private static func modes(of id: CGDirectDisplayID) -> [CGDisplayMode] {
        // The scaled (HiDPI) modes are only listed with this option.
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        return (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []
    }

    private static func info(_ m: CGDisplayMode) -> DisplayModeInfo {
        DisplayModeInfo(width: m.width, height: m.height, pixelWidth: m.pixelWidth, pixelHeight: m.pixelHeight,
                        refreshRate: m.refreshRate, usable: m.isUsableForDesktopGUI())
    }

    private static func name(of id: CGDirectDisplayID) -> String {
        CGDisplayIsBuiltin(id) != 0 ? "the built-in display" : "display \(id)"
    }

    // MARK: Agent

    /// Runs Ignition itself, so no second tool has to set the mode. It starts when you log in and whenever macOS
    /// rewrites its display list (a display was connected).
    static func agentText(executable: String, watching files: [String]) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(label)</string>
            <key>ProgramArguments</key><array><string>\(esc(executable))</string><string>\(agentArgument)</string><string>wait</string></array>
            <key>RunAtLoad</key><true/>
            <key>WatchPaths</key><array>\(files.map { "<string>\(esc($0))</string>" }.joined())</array>
            <key>KeepAlive</key><false/>
        </dict>
        </plist>
        """
    }

    private static func installAgent() throws {
        guard let executable = Bundle.main.executablePath else { throw CocoaError(.fileNoSuchFile) }
        let agent = URL(fileURLWithPath: expandTilde(agentPath))
        try fm.createDirectory(at: agent.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: agent.path) { Shell.run("launchctl", ["bootout", "gui/\(getuid())", agent.path]) }
        try agentText(executable: executable, watching: Wallpaper.displaysFiles).write(to: agent, atomically: true, encoding: .utf8)
        Shell.run("launchctl", ["bootstrap", "gui/\(getuid())", agent.path])
    }

    private static func removeAgent() {
        let agent = expandTilde(agentPath)
        guard fm.fileExists(atPath: agent) else { return }
        Shell.run("launchctl", ["bootout", "gui/\(getuid())", agent])
        try? fm.removeItem(atPath: agent)
    }
}
