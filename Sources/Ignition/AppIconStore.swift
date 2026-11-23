import SwiftUI
import AppKit
import CryptoKit
import IgnitionCore

/// App icons saved next to the profiles (`<config>/icons/<app>.png`), so a Mac that does not have an app can still
/// show its real icon. The icon of an installed app is always read live; an icon file that no profile refers to any more
/// is deleted.
///
/// Two Macs never draw an icon into exactly the same file, so a Mac does not "correct" what another one saved: it writes
/// an icon that is missing, and one that changed here since it last looked (the app got a new icon).
enum AppIconStore {
    private static var folder: URL { AppPaths.configRoot.appendingPathComponent("icons", isDirectory: true) }

    /// "Visual Studio Code" and "visual-studio-code" are the same icon.
    nonisolated static func key(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func file(_ key: String) -> URL { folder.appendingPathComponent(key + ".png") }

    /// How each icon looked on this Mac the last time (never synced).
    private static var seenFile: URL { AppPaths.support.appendingPathComponent("icons-seen.json") }

    private static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static let lock = NSLock()
    /// This session's look at each app: its bundle's date and the fingerprint of its icon. An app that was not
    /// touched since is not drawn again (every profile edit runs a sync, and the software lists name many apps).
    nonisolated(unsafe) private static var rendered: [String: (date: Date, fingerprint: String)] = [:]

    /// The app icon as PNG data (128 pt, so it stays sharp on a Retina list).
    private static func png(forApp path: String) -> Data? {
        let icon = NSWorkspace.shared.icon(forFile: path)
        let side = 256
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// Saves the icons of the installed apps (only when they differ from what is stored) and deletes the files nothing
    /// refers to. `apps`: every app the profiles mention, with its path on this Mac if it is installed here.
    /// Returns whether anything changed.
    @discardableResult
    static func sync(apps: [(name: String, path: String?)]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        var changed = false
        var keep = Set<String>()
        let before = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: seenFile))) ?? [:]
        var seen = before
        for app in apps {
            let key = key(app.name)
            guard !key.isEmpty else { continue }
            keep.insert(key)
            guard let path = app.path, fm.fileExists(atPath: path) else { continue }
            let stored = fm.fileExists(atPath: file(key).path)
            let date = (try? fm.attributesOfItem(atPath: path)[.modificationDate]) as? Date
            if stored, let date, let memo = rendered[path], memo.date == date, seen[key] == memo.fingerprint { continue }
            guard let data = png(forApp: path) else { continue }
            let now = fingerprint(data)
            if let date { rendered[path] = (date, now) }
            // Saved already, and this Mac's icon is as it was (or is seen for the first time): leave what is there.
            if stored, seen[key] == nil || seen[key] == now { seen[key] = now; continue }
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? data.write(to: file(key), options: .atomic)) != nil { changed = true; seen[key] = now }
        }
        seen = seen.filter { keep.contains($0.key) }
        if seen != before, let data = try? JSONEncoder().encode(seen) { try? data.write(to: seenFile, options: .atomic) }
        for url in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where url.pathExtension == "png" && !keep.contains(url.deletingPathExtension().lastPathComponent) {
            try? fm.removeItem(at: url)
            changed = true
        }
        // An empty icons folder is not worth keeping in the repo.
        if let rest = try? fm.contentsOfDirectory(atPath: folder.path), rest.isEmpty { try? fm.removeItem(at: folder) }
        return changed
    }

    /// The stored icon of an app, re-read when its file changed.
    @MainActor private static var cache: [String: (date: Date, image: NSImage)] = [:]

    @MainActor static func image(for name: String) -> NSImage? {
        let key = key(name)
        let url = file(key)
        guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            cache[key] = nil
            return nil
        }
        if let hit = cache[key], hit.date == date { return hit.image }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache[key] = (date, image)
        return image
    }
}
