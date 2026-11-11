import Foundation
import IOKit.ps

/// A few facts about this Mac for the device card.
public struct HardwareInfo {
    /// Raw model identifier, e.g. "Mac16,7".
    public let model: String
    /// Apple's marketing name for it, e.g. "MacBook Pro (16-inch, 2024)", when it is in the built-in table.
    public let marketingName: String?
    public let chip: String
    public let memoryGB: Int
    /// Internal SSD size as sold, e.g. "1 TB" (nil when it cannot be read).
    public let storage: String?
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

    /// Apple's marketing names for Apple Silicon model identifiers (source: Apple Support "Identify your Mac").
    /// The chip is left out on purpose, the device card shows it separately.
    static let marketingNames: [String: String] = {
        var t: [String: String] = [:]
        func add(_ ids: [String], _ name: String) { for id in ids { t[id] = name } }
        // MacBook Pro
        add(["MacBookPro17,1"], "MacBook Pro (13-inch, 2020)")
        add(["MacBookPro18,3", "MacBookPro18,4"], "MacBook Pro (14-inch, 2021)")
        add(["MacBookPro18,1", "MacBookPro18,2"], "MacBook Pro (16-inch, 2021)")
        add(["Mac14,7"], "MacBook Pro (13-inch, 2022)")
        add(["Mac14,5", "Mac14,9"], "MacBook Pro (14-inch, 2023)")
        add(["Mac14,6", "Mac14,10"], "MacBook Pro (16-inch, 2023)")
        add(["Mac15,3", "Mac15,6", "Mac15,8", "Mac15,10"], "MacBook Pro (14-inch, Nov 2023)")
        add(["Mac15,7", "Mac15,9", "Mac15,11"], "MacBook Pro (16-inch, Nov 2023)")
        add(["Mac16,1", "Mac16,6", "Mac16,8"], "MacBook Pro (14-inch, 2024)")
        add(["Mac16,5", "Mac16,7"], "MacBook Pro (16-inch, 2024)")
        add(["Mac17,2"], "MacBook Pro (14-inch, 2025)")
        add(["Mac17,7", "Mac17,9"], "MacBook Pro (14-inch, 2026)")
        add(["Mac17,6", "Mac17,8"], "MacBook Pro (16-inch, 2026)")
        // MacBook Air
        add(["MacBookAir10,1"], "MacBook Air (2020)")
        add(["Mac14,2"], "MacBook Air (13-inch, 2022)")
        add(["Mac14,15"], "MacBook Air (15-inch, 2023)")
        add(["Mac15,12"], "MacBook Air (13-inch, 2024)")
        add(["Mac15,13"], "MacBook Air (15-inch, 2024)")
        add(["Mac16,12"], "MacBook Air (13-inch, 2025)")
        add(["Mac16,13"], "MacBook Air (15-inch, 2025)")
        add(["Mac17,3"], "MacBook Air (13-inch, 2026)")
        add(["Mac17,4"], "MacBook Air (15-inch, 2026)")
        // Mac mini
        add(["Macmini9,1"], "Mac mini (2020)")
        add(["Mac14,3", "Mac14,12"], "Mac mini (2023)")
        add(["Mac16,10", "Mac16,11"], "Mac mini (2024)")
        // iMac
        add(["iMac21,1", "iMac21,2"], "iMac (24-inch, 2021)")
        add(["Mac15,4", "Mac15,5"], "iMac (24-inch, 2023)")
        add(["Mac16,2", "Mac16,3"], "iMac (24-inch, 2024)")
        // Mac Studio
        add(["Mac13,1", "Mac13,2"], "Mac Studio (2022)")
        add(["Mac14,13", "Mac14,14"], "Mac Studio (2023)")
        add(["Mac15,14", "Mac16,9"], "Mac Studio (2025)")
        add(["Mac17,14", "Mac17,15"], "Mac Studio (2026)")
        return t
    }()

    private static func marketingName(for identifier: String) -> String? {
        marketingNames[identifier]
    }

    /// Total capacity of the system volume's container, rounded up to the usual sold sizes.
    private static func storageLabel() -> String? {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey])
        guard let bytes = values?.volumeTotalCapacity, bytes > 0 else { return nil }
        let gb = Double(bytes) / 1_000_000_000
        let sizes: [Double] = [128, 256, 512, 1000, 2000, 4000, 8000, 16000]
        guard let size = sizes.first(where: { $0 >= gb * 0.97 }) else { return "\(Int(gb)) GB" }
        return size >= 1000 ? "\(Int(size / 1000)) TB" : "\(Int(size)) GB"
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
            storage: storageLabel(),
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
