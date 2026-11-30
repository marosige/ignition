import Foundation

/// Reads and writes macOS preferences, including the few settings that are
/// not plain `defaults` keys.
public enum DefaultsService {

    // MARK: Read

    /// Screenshot mode (see Demo.swift): the Mac's settings come from a JSON file (preference id to value),
    /// and nothing is ever written to the real preferences.
    static let demoPrefs: [String: PrefValue]? = {
        guard ProcessInfo.processInfo.environment["IGNITION_DEMO"] != nil else { return nil }
        let path = ProcessInfo.processInfo.environment["IGNITION_DEMO_PREFS"] ?? ""
        return (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? JSONDecoder().decode([String: PrefValue].self, from: $0) } ?? [:]
    }()
    static var demoOn: Bool { demoPrefs != nil }

    /// The organization sets this one (a configuration profile, e.g. from Intune): a value written here is ignored,
    /// so Apply cannot change it and must not keep offering to.
    public static func isManaged(_ def: PreferenceDef) -> Bool {
        if demoPrefs != nil { return false }
        if def.custom == .lockPassword {
            return ["askForPassword", "askForPasswordDelay"].contains {
                CFPreferencesAppValueIsForced($0 as CFString, "com.apple.screensaver" as CFString)
            }
        }
        if def.custom != nil || def.scope == .system || def.domain.hasPrefix("/") { return false }
        let app: CFString = def.domain == "NSGlobalDomain" ? kCFPreferencesAnyApplication : (def.domain as CFString)
        return CFPreferencesAppValueIsForced(def.key as CFString, app)
    }

    public static func read(_ def: PreferenceDef) -> PrefValue? {
        if let demo = demoPrefs { return demo[def.id] }
        if let custom = def.custom { return readCustom(custom) }
        if def.scope == .system || def.domain.hasPrefix("/") {
            return readViaCLI(def)
        }
        let app: CFString = def.domain == "NSGlobalDomain" ? kCFPreferencesAnyApplication : (def.domain as CFString)
        let host: CFString = def.scope == .currentHost ? kCFPreferencesCurrentHost : kCFPreferencesAnyHost
        guard let raw = CFPreferencesCopyValue(def.key as CFString, app, kCFPreferencesCurrentUser, host) else {
            return nil
        }
        if def.id == "keyboard.full-access", let n = raw as? NSNumber {
            // macOS stores 0/1 for "text boxes and lists only" and 2/3 for "all controls".
            return .int(n.intValue & 2 != 0 ? 3 : 0)
        }
        if let n = raw as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
            if CFNumberIsFloatType(n as CFNumber) { return .double(n.doubleValue) }
            return .int(n.intValue)
        }
        if let s = raw as? String { return .string(s) }
        return nil
    }

    private static func readViaCLI(_ def: PreferenceDef) -> PrefValue? {
        let result = Shell.run("defaults", ["read", def.domain, def.key])
        guard result.ok else { return nil }
        let text = result.out
        switch def.osDefault {
        case .bool?: return .bool(text == "1" || text.lowercased() == "true")
        case .int?: return Int(text).map(PrefValue.int)
        case .double?: return Double(text).map(PrefValue.double)
        default:
            if let i = Int(text), def.control == .toggle { return .bool(i != 0) }
            return .string(text)
        }
    }

    // MARK: Write

    /// Arguments for `defaults write`.
    public static func writeArguments(_ def: PreferenceDef, _ value: PrefValue) -> [String] {
        var args = def.scope == .currentHost ? ["-currentHost"] : []
        args += ["write", def.domain, def.key]
        switch value {
        case .bool(let v): args += ["-bool", v ? "true" : "false"]
        case .int(let v): args += ["-int", String(v)]
        case .double(let v): args += ["-float", String(v)]
        case .string(let v): args += ["-string", v]
        }
        return args
    }

    public static func deleteArguments(_ def: PreferenceDef) -> [String] {
        (def.scope == .currentHost ? ["-currentHost"] : []) + ["delete", def.domain, def.key]
    }

    /// Turns a failed `defaults` run into something a person can act on.
    public static func failureMessage(_ def: PreferenceDef, _ result: ShellResult) -> String {
        let text = result.combined
        if text.contains("Could not write domain") {
            return "macOS does not let apps change “\(def.title)” without Full Disk Access. "
                + "Open System Settings → Privacy & Security → Full Disk Access, switch on Ignition (add it with +), "
                + "then quit and reopen Ignition and try again. If this Mac is managed by your organization, it may also be blocked by a profile."
        }
        return text.isEmpty ? "failed" : text
    }

    @discardableResult
    public static func write(_ def: PreferenceDef, _ value: PrefValue) -> ShellResult {
        if demoOn { return ShellResult(status: 0, out: "", err: "") }
        if let custom = def.custom { return writeCustom(custom, value) }
        if def.scope == .system {
            let cmd = (["defaults"] + writeArguments(def, value)).map(Shell.quote).joined(separator: " ")
            return Shell.runPrivileged(cmd)
        }
        return Shell.run("defaults", writeArguments(def, value))
    }

    /// Removes the key so macOS falls back to its own default for this OS version.
    @discardableResult
    public static func reset(_ def: PreferenceDef) -> ShellResult {
        if demoOn { return ShellResult(status: 0, out: "", err: "") }
        if let custom = def.custom { return resetCustom(custom) }
        if def.scope == .system {
            let cmd = (["defaults"] + deleteArguments(def)).map(Shell.quote).joined(separator: " ")
            return Shell.runPrivileged(cmd)
        }
        return Shell.run("defaults", deleteArguments(def))
    }

    public static func restart(_ processes: Set<ProcessToRestart>) {
        for p in processes { Shell.run("killall", [p.rawValue]) }
    }

    // MARK: Custom settings

    private static func readCustom(_ custom: PrefCustom) -> PrefValue? {
        switch custom {
        case .timezone:
            let r = Shell.run("readlink", ["/etc/localtime"])
            guard r.ok, let range = r.out.range(of: "zoneinfo/") else { return nil }
            return .string(String(r.out[range.upperBound...]))
        case .networkTime:
            // `systemsetup -get…` needs administrator rights, so read the setting from the file it lives in.
            let plist = Shell.run("defaults", ["read", "/Library/Preferences/com.apple.timed.plist", "TMAutomaticTimeOnlyEnabled"])
            if plist.ok, let on = Int(plist.out.trimmingCharacters(in: .whitespacesAndNewlines)) { return .bool(on != 0) }
            let r = Shell.run("systemsetup", ["-getusingnetworktime"])
            let text = r.out.lowercased()
            guard r.ok, text.contains("network time") else { return nil }
            return .bool(text.hasSuffix("on"))
        case .lockPassword:
            let domain = "com.apple.screensaver" as CFString
            let ask = (CFPreferencesCopyAppValue("askForPassword" as CFString, domain) as? NSNumber)?.boolValue ?? true
            if !ask { return .int(-1) }
            let delay = (CFPreferencesCopyAppValue("askForPasswordDelay" as CFString, domain) as? NSNumber)?.intValue ?? 5
            return .int(delay)
        case .trackpadClick:
            guard let n = CFPreferencesCopyAppValue("FirstClickThreshold" as CFString, trackpadDomains[0] as CFString) as? NSNumber else { return nil }
            return .int(n.intValue)
        case .showLibrary:
            let r = Shell.run("ls", ["-ldO", expandTilde("~/Library")])
            return .bool(!r.out.contains("hidden"))
        case .inputSource:
            let r = Shell.run("defaults", ["read", "com.apple.HIToolbox", "AppleEnabledInputSources"])
            for line in r.out.components(separatedBy: "\n") where line.contains("KeyboardLayout Name") {
                let name = line.components(separatedBy: "=").last?
                    .trimmingCharacters(in: CharacterSet(charactersIn: " ;\""))
                if let name, !name.isEmpty, name != "U.S." { return .string(name) }
            }
            return nil
        case .handoff:
            let value = CFPreferencesCopyValue("ActivityAdvertisingAllowed" as CFString, handoffDomain as CFString,
                                               kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? NSNumber
            return .bool(value?.boolValue ?? true)
        case .languages:
            guard let list = CFPreferencesCopyAppValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication) as? [String], !list.isEmpty else { return nil }
            return .string(list.joined(separator: ", "))
        // Without their own key these follow the region: what the Mac uses then is what it shows (and what counts).
        case .firstWeekday:
            if let days = CFPreferencesCopyAppValue("AppleFirstWeekday" as CFString, kCFPreferencesAnyApplication) as? [String: Any],
               let day = (days["gregorian"] as? NSNumber)?.intValue { return .int(day) }
            return .int(regionLocale.firstWeekday)
        case .measurement:
            if let metric = (CFPreferencesCopyAppValue("AppleMetricUnits" as CFString, kCFPreferencesAnyApplication) as? NSNumber)?.boolValue {
                return .string(metric ? "metric" : "us")
            }
            return .string(regionLocale.locale.measurementSystem == .us ? "us" : "metric")
        case .temperature:
            if let unit = CFPreferencesCopyAppValue("AppleTemperatureUnit" as CFString, kCFPreferencesAnyApplication) as? String { return .string(unit) }
            return .string(UnitTemperature(forLocale: regionLocale.locale, usage: .weather) == .fahrenheit ? "Fahrenheit" : "Celsius")
        case .accentColor:
            guard let n = CFPreferencesCopyAppValue("AppleAccentColor" as CFString, kCFPreferencesAnyApplication) as? NSNumber else { return .string("multicolor") }
            return .string(accentNames[n.intValue] ?? "multicolor")
        case .highlightColor:
            guard let text = CFPreferencesCopyAppValue("AppleHighlightColor" as CFString, kCFPreferencesAnyApplication) as? String,
                  let name = text.components(separatedBy: " ").last?.lowercased(), highlightValues[name] != nil else { return .string("accent") }
            return .string(name)
        case .appearance:
            let any = kCFPreferencesAnyApplication
            if (CFPreferencesCopyAppValue("AppleInterfaceStyleSwitchesAutomatically" as CFString, any) as? NSNumber)?.boolValue == true {
                return .string("auto")
            }
            let style = CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, any) as? String
            return .string(style == "Dark" ? "dark" : "light")
        case .moreSpace:
            return .bool(DisplayModes.isMoreSpaceEverywhere())
        case .defaultShell:
            let r = Shell.run("dscl", [".", "-read", expandTilde("~"), "UserShell"])
            guard let path = r.out.components(separatedBy: " ").last else { return nil }
            return .string((path as NSString).lastPathComponent)
        }
    }

    private static func writeCustom(_ custom: PrefCustom, _ value: PrefValue) -> ShellResult {
        switch custom {
        case .timezone:
            return Shell.runPrivileged("systemsetup -settimezone \(Shell.quote(value.stringValue ?? "UTC"))")
        case .networkTime:
            return Shell.runPrivileged("systemsetup -setusingnetworktime \(value.boolValue == true ? "on" : "off")")
        case .lockPassword:
            let seconds = value.intValue ?? 5
            let ask = Shell.run("defaults", ["write", "com.apple.screensaver", "askForPassword", "-bool", seconds < 0 ? "false" : "true"])
            guard seconds >= 0, ask.ok else { return ask }
            return Shell.run("defaults", ["write", "com.apple.screensaver", "askForPasswordDelay", "-int", String(seconds)])
        case .trackpadClick:
            var last = ShellResult(status: 0, out: "", err: "")
            for domain in trackpadDomains {
                for key in ["FirstClickThreshold", "SecondClickThreshold"] {
                    let r = Shell.run("defaults", ["write", domain, key, "-int", String(value.intValue ?? 1)])
                    if !r.ok { last = r }
                }
            }
            return last
        case .showLibrary:
            return Shell.run("chflags", [value.boolValue == true ? "nohidden" : "hidden", expandTilde("~/Library")])
        case .inputSource:
            guard let name = value.stringValue, !name.isEmpty else { return resetCustom(.inputSource) }
            _ = Shell.run("defaults", ["delete", "com.apple.HIToolbox", "AppleEnabledInputSources"])
            let entry = "<dict><key>InputSourceKind</key><string>Keyboard Layout</string><key>KeyboardLayout ID</key><integer>1111</integer><key>KeyboardLayout Name</key><string>\(name)</string></dict>"
            return Shell.run("defaults", ["write", "com.apple.HIToolbox", "AppleEnabledInputSources", "-array-add", entry])
        case .moreSpace:
            return DisplayModes.set(moreSpace: value.boolValue ?? false)
        case .defaultShell:
            let name = value.stringValue ?? "zsh"
            return setDefaultShell(name)
        case .appearance:
            return setAppearance(value.stringValue ?? "light")
        case .handoff:
            return setHandoff(value.boolValue ?? true)
        case .languages:
            let list = (value.stringValue ?? "").components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !list.isEmpty else { return ShellResult(status: 1, out: "", err: "Name at least one language, e.g. en-US.") }
            return Shell.run("defaults", ["write", "-g", "AppleLanguages", "-array"] + list)
        case .firstWeekday:
            return Shell.run("defaults", ["write", "-g", "AppleFirstWeekday", "-dict", "gregorian", "-int", String(value.intValue ?? 2)])
        case .temperature:
            return Shell.run("defaults", ["write", "-g", "AppleTemperatureUnit", "-string", value.stringValue == "Fahrenheit" ? "Fahrenheit" : "Celsius"])
        case .measurement:
            let metric = value.stringValue != "us"
            let units = Shell.run("defaults", ["write", "-g", "AppleMeasurementUnits", "-string", metric ? "Centimeters" : "Inches"])
            guard units.ok else { return units }
            return Shell.run("defaults", ["write", "-g", "AppleMetricUnits", "-bool", metric ? "true" : "false"])
        case .accentColor:
            let name = value.stringValue ?? "multicolor"
            let r = accentNames.first { $0.value == name }.map { Shell.run("defaults", ["write", "-g", "AppleAccentColor", "-int", String($0.key)]) }
                ?? deleting("AppleAccentColor")
            colorsChanged()
            return r
        case .highlightColor:
            let r = highlightValues[value.stringValue ?? ""].map { Shell.run("defaults", ["write", "-g", "AppleHighlightColor", "-string", $0]) }
                ?? deleting("AppleHighlightColor")
            colorsChanged()
            return r
        }
    }

    /// The region the Mac is set to (AppleLocale), read fresh: Ignition's own Locale.current is fixed at launch.
    private static var regionLocale: (locale: Locale, firstWeekday: Int) {
        let id = CFPreferencesCopyAppValue("AppleLocale" as CFString, kCFPreferencesAnyApplication) as? String ?? Locale.current.identifier
        let locale = Locale(identifier: id)
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return (locale, calendar.firstWeekday)
    }

    private static let handoffDomain = "com.apple.coreservices.useractivityd"

    /// Handoff is two switches System Settings sets together: offering activities to other devices, and taking theirs.
    private static func setHandoff(_ on: Bool) -> ShellResult {
        for key in ["ActivityAdvertisingAllowed", "ActivityReceivingAllowed"] {
            let r = Shell.run("defaults", ["-currentHost", "write", handoffDomain, key, "-bool", on ? "true" : "false"])
            if !r.ok { return r }
        }
        return ShellResult(status: 0, out: "", err: "")
    }

    /// AppleAccentColor values (no key: Multicolor).
    private static let accentNames: [Int: String] = [-1: "graphite", 0: "red", 1: "orange", 2: "yellow", 3: "green", 4: "blue", 5: "purple", 6: "pink"]
    /// AppleHighlightColor values as System Settings writes them (no key: the accent color).
    private static let highlightValues: [String: String] = [
        "blue": "0.698039 0.843137 1.000000 Blue", "purple": "0.968627 0.831373 1.000000 Purple",
        "pink": "1.000000 0.749020 0.823529 Pink", "red": "1.000000 0.733333 0.721569 Red",
        "orange": "1.000000 0.874510 0.701961 Orange", "yellow": "1.000000 0.937255 0.690196 Yellow",
        "green": "0.752941 0.964706 0.678431 Green", "graphite": "0.847059 0.847059 0.862745 Graphite",
    ]

    /// Removes a global key (a missing key is fine).
    private static func deleting(_ key: String) -> ShellResult {
        _ = Shell.run("defaults", ["delete", "-g", key])
        return ShellResult(status: 0, out: "", err: "")
    }

    /// Tells running apps the colors changed (as System Settings does).
    private static func colorsChanged() {
        for name in ["AppleColorPreferencesChangedNotification", "AppleAquaColorVariantChanged"] {
            DistributedNotificationCenter.default().postNotificationName(Notification.Name(name), object: nil, userInfo: nil, deliverImmediately: true)
        }
    }

    /// Light and Dark switch at once (through System Events, as System Settings does); Auto is the switch System
    /// Settings keeps, and the look follows the time of day from then on.
    private static func setAppearance(_ mode: String) -> ShellResult {
        let auto = Shell.run("defaults", ["write", "-g", "AppleInterfaceStyleSwitchesAutomatically", "-bool", mode == "auto" ? "true" : "false"])
        guard auto.ok else { return auto }
        if mode == "auto" {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, userInfo: nil, deliverImmediately: true)
            return auto
        }
        return Shell.run("osascript", ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to \(mode == "dark")"])
    }

    /// Both places System Settings writes the trackpad click strength to.
    private static let trackpadDomains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]

    private static func resetCustom(_ custom: PrefCustom) -> ShellResult {
        switch custom {
        case .timezone, .networkTime: return ShellResult(status: 0, out: "", err: "")
        case .lockPassword:
            for key in ["askForPassword", "askForPasswordDelay"] {
                _ = Shell.run("defaults", ["delete", "com.apple.screensaver", key])
            }
            return ShellResult(status: 0, out: "", err: "")
        case .trackpadClick:
            for domain in trackpadDomains {
                for key in ["FirstClickThreshold", "SecondClickThreshold"] {
                    _ = Shell.run("defaults", ["delete", domain, key])
                }
            }
            return ShellResult(status: 0, out: "", err: "")
        case .showLibrary: return Shell.run("chflags", ["hidden", expandTilde("~/Library")])
        case .inputSource: return Shell.run("defaults", ["delete", "com.apple.HIToolbox", "AppleEnabledInputSources"])
        case .moreSpace: return DisplayModes.set(moreSpace: false)
        case .defaultShell: return setDefaultShell("zsh")
        case .appearance: return setAppearance("light")
        // The languages are never removed: a Mac without any would fall back to what it was set up with, which is
        // rarely what was meant; "Reset" leaves them as they are.
        case .languages: return ShellResult(status: 0, out: "", err: "")
        case .handoff: return setHandoff(true)
        case .firstWeekday: return deleting("AppleFirstWeekday")
        case .measurement: _ = deleting("AppleMeasurementUnits"); return deleting("AppleMetricUnits")
        case .temperature: return deleting("AppleTemperatureUnit")
        case .accentColor: let r = deleting("AppleAccentColor"); colorsChanged(); return r
        case .highlightColor: let r = deleting("AppleHighlightColor"); colorsChanged(); return r
        }
    }

    private static func setDefaultShell(_ name: String) -> ShellResult {
        let which = Shell.run("which", [name])
        guard which.ok, !which.out.isEmpty else {
            return ShellResult(status: 1, out: "", err: "Shell '\(name)' is not installed")
        }
        let path = which.out
        // Homebrew shells have to be listed in /etc/shells first.
        let script = "grep -qx \(Shell.quote(path)) /etc/shells || echo \(Shell.quote(path)) >> /etc/shells; chsh -s \(Shell.quote(path)) \(NSUserName())"
        return Shell.runPrivileged(script)
    }
}
