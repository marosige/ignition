import Foundation
import IOKit.ps

/// A few facts about this Mac for the device card.
public struct HardwareInfo {
    /// Raw model identifier, e.g. "Mac16,7".
    public let model: String
    /// Apple's marketing name for it, e.g. "MacBook Pro (16-inch, 2024)", when the system knows it.
    public let marketingName: String?
    public let chip: String
    public let memoryGB: Int
    public let osVersion: String
    public let isLaptop: Bool

    public static let current = read()

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    /// Looks the identifier up in the system's own model table (no subprocess, fails soft).
    private static func marketingName(for identifier: String) -> String? {
        let path = "/System/Library/PrivateFrameworks/ServerInformation.framework/Resources/English.lproj/SIMachineAttributes.plist"
        guard let data = FileManager.default.contents(atPath: path),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entry = plist[identifier] as? [String: Any] else { return nil }
        let localized = entry["_LOCALIZABLE_"] as? [String: Any]
        let name = (localized?["marketingModel"] ?? entry["marketingModel"]) as? String
        return name?.isEmpty == false ? name : nil
    }

    private static func read() -> HardwareInfo {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let os = "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
        // No subprocess here: this runs while SwiftUI is building views.
        let sources = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let list = IOPSCopyPowerSourcesList(sources).takeRetainedValue() as [CFTypeRef]
        let battery = !list.isEmpty
        let model = sysctlString("hw.model") ?? "Mac"
        return HardwareInfo(
            model: model,
            marketingName: marketingName(for: model),
            chip: sysctlString("machdep.cpu.brand_string") ?? "Mac",
            memoryGB: Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824),
            osVersion: os,
            isLaptop: battery)
    }

    /// SF Symbol that fits the device (guessing desktop models from the name).
    public func symbol(forName name: String) -> String {
        let n = name.lowercased()
        if isLaptop { return "laptopcomputer" }
        if n.contains("mini") { return "macmini" }
        if n.contains("studio") { return "macstudio" }
        return "desktopcomputer"
    }
}
