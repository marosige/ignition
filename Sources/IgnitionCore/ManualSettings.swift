import Foundation

/// Settings macOS does not let scripts change. Ignition links to the right pane
/// and keeps a note of how they should be set.
public struct ManualSetting: Identifiable {
    public let id: String
    public let category: PrefCategory
    public let title: String
    public let detail: String
    public let settingsURL: String
    public let placeholder: String
}

public enum ManualSettings {
    /// The menu bar list has its own editor (apps with allowed / hidden) instead of a free note.
    public static let menuBarAppsID = "menubar.allowed-apps"

    public static let all: [ManualSetting] = [
        ManualSetting(
            id: "menubar.allowed-apps",
            category: .menuBar,
            title: "Menu bar apps: allowed and hidden",
            detail: "macOS 26 keeps the “Allow in the Menu Bar” list out of reach of scripts. List the apps here, and Apply shows what to switch in System Settings.",
            settingsURL: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension",
            placeholder: "Hidden: MonitorControl, Amphetamine\nAllowed: Magnet, Logi Options+")
    ]

    public static func items(in category: PrefCategory) -> [ManualSetting] {
        all.filter { $0.category == category }
    }
}
