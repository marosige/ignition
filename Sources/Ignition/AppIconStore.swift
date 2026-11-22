import SwiftUI
import AppKit
import IgnitionCore

/// App icons saved next to the profiles (`<config>/icons/<app>.png`), so a Mac that does not have an app can still
/// show its real icon. The icon of an installed app is always read live and rewritten when it changed; an icon file
/// that no profile refers to any more is deleted.
enum AppIconStore {
    private static var folder: URL { AppPaths.configRoot.appendingPathComponent("icons", isDirectory: true) }

    /// "Visual Studio Code" and "visual-studio-code" are the same icon.
    nonisolated static func key(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func file(_ key: String) -> URL { folder.appendingPathComponent(key + ".png") }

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
        let fm = FileManager.default
        var changed = false
        var keep = Set<String>()
        for app in apps {
            let key = key(app.name)
            guard !key.isEmpty else { continue }
            keep.insert(key)
            guard let path = app.path, fm.fileExists(atPath: path), let data = png(forApp: path) else { continue }
            if let old = try? Data(contentsOf: file(key)), old == data { continue }
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? data.write(to: file(key), options: .atomic)) != nil { changed = true }
        }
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
