import SwiftUI
import AppKit
import IgnitionCore

/// Screenshot mode for the landing page (scripts/screenshots/). Does nothing unless `IGNITION_DEMO` is set.
///
/// The script runs Ignition as a test run (IGNITION_SUPPORT_DIR, IGNITION_OPEN) on a made-up user: IGNITION_HOME
/// is that user's home folder, stand-in `brew`/`mas`/`code`/... tools come first on PATH (`IGNITION_TOOLS`).
///   IGNITION_OPEN        the page to open (see AppState.init)
///   IGNITION_APPEARANCE  light | dark
///   IGNITION_QUERY       text typed into the Install Software search
/// The window is placed at a fixed spot on a soft backdrop, so the script can grab one fixed region.
@MainActor
enum Demo {
    nonisolated static var isOn: Bool { ProcessInfo.processInfo.environment["IGNITION_DEMO"] != nil }

    /// Window position (points from the top-left of the main screen) and size, shared with the capture script.
    static let origin = CGPoint(x: 80, y: 96)
    static let size = CGSize(width: 1200, height: 800)

    private static var backdrop: NSWindow?

    static func configure(discover: DiscoverMemory) {
        guard isOn else { return }
        let env = ProcessInfo.processInfo.environment
        let dark = env["IGNITION_APPEARANCE"] == "dark"
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        if let query = env["IGNITION_QUERY"], !query.isEmpty { discover.query = query }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard let screen = NSScreen.main else { return }
            let frame = NSRect(x: origin.x, y: screen.frame.maxY - origin.y - size.height,
                               width: size.width, height: size.height)
            if let window = NSApp.windows.first(where: { $0 != backdrop && $0.canBecomeMain }) {
                window.setFrame(frame, display: true)
            }
            let back = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            back.isReleasedWhenClosed = false
            back.contentView = NSHostingView(rootView: Backdrop(dark: dark))
            back.ignoresMouseEvents = true
            back.hasShadow = false
            back.orderFront(nil)
            backdrop = back
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0 != back && $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
        }
        // A person would scroll the sidebar to the page they opened: do the same, a few rows past it.
        for delay in [2.0, 4.0, 6.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { revealSelectedSidebarRow() }
        }
    }

    /// Pages in the lower sections of the sidebar (Dock, Software, ...): scroll the sidebar down so the item shows.
    private static func revealSelectedSidebarRow() {
        let lower: Set<String> = ["dock", "finder", "login", "folders", "dotfiles", "software", "extensions", "discover"]
        guard let page = ProcessInfo.processInfo.environment["IGNITION_OPEN"], lower.contains(page),
              let content = NSApp.windows.first(where: { $0 != backdrop && $0.canBecomeMain })?.contentView else { return }
        func scrollViews(in view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews(in:))
        }
        // The sidebar is the narrow scroll view on the left.
        guard let sidebar = scrollViews(in: content).filter({ $0.frame.width < 400 }).min(by: { $0.frame.minX < $1.frame.minX }),
              let doc = sidebar.documentView else { return }
        let extra = max(0, doc.frame.height - sidebar.contentView.bounds.height)
        sidebar.contentView.scroll(to: NSPoint(x: 0, y: doc.isFlipped ? extra : 0))
        sidebar.reflectScrolledClipView(sidebar.contentView)
    }
}

/// A calm wallpaper behind the window, so the sidebar's glass has something pleasant to show.
private struct Backdrop: View {
    let dark: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: dark
                ? [Color(red: 0.10, green: 0.10, blue: 0.16), Color(red: 0.20, green: 0.12, blue: 0.18)]
                : [Color(red: 0.93, green: 0.90, blue: 0.97), Color(red: 0.99, green: 0.90, blue: 0.84)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [(dark ? Color(red: 0.55, green: 0.25, blue: 0.20) : Color(red: 1.0, green: 0.70, blue: 0.45)).opacity(dark ? 0.55 : 0.60), .clear],
                           center: .bottomTrailing, startRadius: 40, endRadius: 900)
            RadialGradient(colors: [(dark ? Color(red: 0.25, green: 0.25, blue: 0.60) : Color(red: 0.70, green: 0.72, blue: 1.0)).opacity(dark ? 0.55 : 0.60), .clear],
                           center: .topLeading, startRadius: 40, endRadius: 900)
        }
        .ignoresSafeArea()
    }
}
