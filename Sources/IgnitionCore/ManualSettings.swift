import Foundation

/// The "Allow in the Menu Bar" list. Profiles store which apps should be allowed or hidden (`Profile.menuBarApps`).
/// With Full Disk Access Ignition reads and sets it (see `MenuBarStore`); without it, Apply lists what to switch by
/// hand in System Settings.
public enum MenuBarSettings {
    public static let category = PrefCategory.menuBar
    public static let title = "Allow in the Menu Bar"
    public static let settingsURL = "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension"
    public static let fullDiskURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
}
