import Foundation

/// The "Allow in the Menu Bar" list. macOS keeps it out of reach of scripts, so Ignition stores
/// which apps should be allowed or hidden (`Profile.menuBarApps`) and Apply lists what to switch
/// by hand in System Settings.
public enum MenuBarSettings {
    public static let category = PrefCategory.menuBar
    public static let title = "Menu bar apps: allowed and hidden"
    public static let settingsURL = "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension"
}
