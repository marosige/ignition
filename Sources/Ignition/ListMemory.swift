import SwiftUI
import AppKit
import IgnitionCore

/// What the software lists were showing (search, filters, results), kept outside the views so
/// that opening an app's page and coming back finds the list exactly as it was left.
@MainActor
final class DiscoverMemory: ObservableObject {
    @Published var query = ""
    @Published var storeResults: [MasEntry] = []
    @Published var searchedStore = ""
}

@MainActor
final class InstalledMemory: ObservableObject {
    @Published var query = ""
    /// nil: what is installed on this Mac; a profile name: what that profile lists.
    @Published var scope: String? = ListMemory.testTab == "profile" ? "~saved" : nil
    /// With several profiles, the one the saved list shows (nil: all of them).
    @Published var profile: String? = ListMemory.testProfile
    /// On "This Mac": only software that none of this Mac's profiles has.
    @Published var needsProfileOnly = false
    /// On "This Mac": only software whose profiles are all switched off on this Mac.
    @Published var profileOffOnly = ListMemory.testTab == "off"
    @Published var sourceFilter: InstalledView.SourceFilter = .all
    @Published var updatesOnly = false
    /// Only apps from the web that Homebrew could take over.
    @Published var adoptableOnly = false
    @Published var stateFilter: InstalledView.StateFilter = .all

    /// Back to "This Mac" with nothing filtered.
    func resetView() {
        scope = nil; profile = nil; needsProfileOnly = false; profileOffOnly = false; updatesOnly = false; adoptableOnly = false
        sourceFilter = .all; stateFilter = .all; query = ""
    }
}

/// The "All / In a profile / Not in a profile" choice of each settings page.
enum ListMemory {
    /// Test runs only: IGNITION_TAB=profile opens the lists on their "In a profile" tab.
    /// Test runs only: IGNITION_PROFILE=work starts the "In a profile" lists on that profile.
    static let testProfile: String? = AppPaths.isTestRun ? ProcessInfo.processInfo.environment["IGNITION_PROFILE"] : nil
    static let testTab: String? = AppPaths.isTestRun ? ProcessInfo.processInfo.environment["IGNITION_TAB"] : nil
}

@MainActor
final class SettingsMemory: ObservableObject {
    /// The tab (All / In a profile / No profile) and the profile picked there: one for every settings page, so what was
    /// chosen last stays while going from one page to the next. Nil: never chosen yet.
    @Published var filter: PreferencesView.Filter?
    @Published var profileFilter: String?
}

/// Scroll positions by list name.
@MainActor
enum ScrollOffsets {
    static var values: [String: CGFloat] = [:]
}

extension View {
    /// Puts the list back where it was scrolled to the last time it was shown.
    func rememberScroll(_ key: String) -> some View {
        background(ScrollMemory(key: key))
    }
}

/// Finds the scroll view behind the list it decorates and keeps its position.
private struct ScrollMemory: NSViewRepresentable {
    let key: String

    func makeNSView(context: Context) -> Finder { Finder(key: key) }
    func updateNSView(_ view: Finder, context: Context) {}

    @MainActor
    final class Finder: NSView {
        private let key: String
        private weak var scrollView: NSScrollView?
        private var restored = false
        private var observer: NSObjectProtocol?

        init(key: String) {
            self.key = key
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }

        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // The list is laid out a moment after it appears.
            for delay in [0.05, 0.15, 0.35, 0.7] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.attach() }
            }
        }

        private func allScrollViews(in view: NSView) -> [NSScrollView] {
            var found: [NSScrollView] = []
            if let scroll = view as? NSScrollView { found.append(scroll) }
            for sub in view.subviews { found += allScrollViews(in: sub) }
            return found
        }

        /// The smallest scroll view that contains this view: the list it is the background of.
        private func findScrollView() -> NSScrollView? {
            guard let root = window?.contentView else { return nil }
            let mine = convert(bounds, to: nil)
            let center = NSPoint(x: mine.midX, y: mine.midY)
            return allScrollViews(in: root)
                .filter { $0.convert($0.bounds, to: nil).contains(center) }
                .min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        }

        private func attach() {
            if scrollView == nil, let found = findScrollView() {
                scrollView = found
                found.contentView.postsBoundsChangedNotifications = true
                observer = NotificationCenter.default.addObserver(
                    forName: NSView.boundsDidChangeNotification, object: found.contentView, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.record() }
                }
            }
            guard !restored, let scrollView else { return }
            let saved = ScrollOffsets.values[key] ?? 0
            guard saved > 0 else { restored = true; return }
            // Wait until the list is tall enough to scroll that far.
            let content = scrollView.documentView?.frame.height ?? 0
            if content >= saved + scrollView.contentView.bounds.height {
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: saved))
                scrollView.reflectScrolledClipView(scrollView.contentView)
                restored = true
            }
        }

        private func record() {
            // Do not overwrite the saved position with the initial top while it is being restored.
            guard restored || (ScrollOffsets.values[key] ?? 0) == 0, let scrollView else { return }
            ScrollOffsets.values[key] = scrollView.contentView.bounds.origin.y
        }
    }
}
