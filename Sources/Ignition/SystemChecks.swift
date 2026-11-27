import Foundation
import IOKit.ps
import Network

/// Small looks at the Mac that "Before You Start" uses.
enum SystemChecks {
    /// Running on battery (a Mac without a battery is never on battery).
    static var onBattery: Bool {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        guard let type = IOPSGetProvidingPowerSourceType(info)?.takeRetainedValue() as String? else { return false }
        return type == kIOPSBatteryPowerValue
    }

    private static let monitor: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in lock.lock(); reachable = path.status == .satisfied; lock.unlock() }
        monitor.start(queue: DispatchQueue(label: "me.marosi.ignition.network"))
        return monitor
    }()
    private static let lock = NSLock()
    private nonisolated(unsafe) static var reachable = true

    /// Has a network connection (assumed yes until the system says otherwise).
    static var online: Bool {
        _ = monitor
        lock.lock(); defer { lock.unlock() }
        return reachable
    }
}
