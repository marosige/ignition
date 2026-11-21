import SwiftUI
import AppKit
import ApplicationServices

/// A macOS permission Ignition can use, what it is for, and where to grant it.
struct AppPermission: Identifiable {
    enum Status { case granted, missing, unknown }

    let id: String
    let title: String
    let reason: String
    let symbol: String
    let pane: String
    let optional: Bool
    let check: () -> Status

    static let all: [AppPermission] = [
        AppPermission(id: "appmgmt", title: "App Management",
                      reason: "Update and remove apps (macOS asks for this when an app is changed or moved to the Trash).",
                      symbol: "app.badge", pane: "Privacy_AppBundles", optional: false, check: { .unknown }),
        AppPermission(id: "automation", title: "Automation",
                      reason: "Read and remove login items (System Events) and start the Homebrew installer (Terminal).",
                      symbol: "gearshape.2", pane: "Privacy_Automation", optional: false,
                      check: { automationStatus("com.apple.systemevents") }),
        AppPermission(id: "fulldisk", title: "Full Disk Access",
                      reason: "Read settings of protected apps such as Safari and Mail. Optional: only those settings need it.",
                      symbol: "internaldrive", pane: "Privacy_AllFiles", optional: true,
                      check: { fullDiskStatus() }),
    ]

    func open() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) { NSWorkspace.shared.open(url) }
    }
}

/// Automation permission for one target app, without showing a prompt.
private func automationStatus(_ bundleID: String) -> AppPermission.Status {
    let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
    guard let desc = target.aeDesc else { return .unknown }
    let result = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, false)
    switch Int(result) {
    case 0: return .granted
    case -1743, -1744: return .missing   // denied, or not asked yet
    default: return .unknown
    }
}

/// Whether Ignition can read a folder that only apps with Full Disk Access may read.
private func fullDiskStatus() -> AppPermission.Status {
    let probe = NSHomeDirectory() + "/Library/Safari"
    guard FileManager.default.fileExists(atPath: probe) else { return .unknown }
    return (try? FileManager.default.contentsOfDirectory(atPath: probe)) != nil ? .granted : .missing
}

/// Overview card: the permissions Ignition works best with, with a button to open each one.
/// The permissions Ignition uses, each with its state and a button to the right System Settings pane.
struct PermissionsList: View {
    @State private var statuses: [String: AppPermission.Status] = [:]

    var body: some View {
        ForEach(AppPermission.all) { permission in row(permission) }
            .onAppear(perform: refresh)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func row(_ permission: AppPermission) -> some View {
        let status = statuses[permission.id] ?? .unknown
        return HStack(spacing: 12) {
            Image(systemName: permission.symbol).foregroundStyle(.secondary).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(permission.title)
                    if permission.optional {
                        Text("optional").font(.caption2).foregroundStyle(.secondary)
                    }
                    switch status {
                    case .granted: tag("Granted", .green)
                    case .missing: tag("Not granted", .orange)
                    case .unknown: tag("macOS asks when needed", .secondary)
                    }
                }
                Text(permission.reason).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings") { permission.open() }.controlSize(.small)
        }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 1)
            .background(color.opacity(0.15), in: .capsule)
            .foregroundStyle(color)
    }

    private func refresh() {
        Task.detached {
            var result: [String: AppPermission.Status] = [:]
            for permission in AppPermission.all { result[permission.id] = permission.check() }
            let snapshot = result
            await MainActor.run { statuses = snapshot }
        }
    }
}
