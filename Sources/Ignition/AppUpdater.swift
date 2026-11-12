import SwiftUI
import AppKit

/// Updates Ignition itself from the landing page (the repository is private, so the site serves
/// `version.txt` and `Ignition.zip`). The site address is written into Info.plist at build time.
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    enum Status: Equatable {
        case idle, checking, upToDate, available(String), downloading, installing, failed(String)
    }

    @Published var status: Status = .idle
    @Published var lastCheck: Date?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
    /// Where updates come from: the address written into Info.plist at build time, else the public site.
    private static let defaultSite = "https://ignition.marosi.me"
    private var siteURL: URL? {
        let configured = (Bundle.main.object(forInfoDictionaryKey: "IgnitionSiteURL") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return URL(string: configured.isEmpty ? Self.defaultSite : configured)
    }
    /// Built from source (no release version): it is newer than any release, so updates are off.
    var isDevelopmentBuild: Bool { currentVersion == "dev" }
    var canUpdate: Bool { siteURL != nil && !isDevelopmentBuild }

    /// "v1.2.3" and "1.2.3" compare as numbers, so 1.10 is newer than 1.9.
    private func isNewer(_ remote: String, than local: String) -> Bool {
        func parts(_ v: String) -> [Int] { v.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0) ?? 0 } }
        let a = parts(remote), b = parts(local)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    func check() async {
        if isDevelopmentBuild { status = .idle; return }
        guard let site = siteURL else { status = .failed("This build does not know where to look for updates."); return }
        if status == .downloading || status == .installing { return }
        status = .checking
        do {
            var request = URLRequest(url: site.appendingPathComponent("version.txt"))
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { throw URLError(.badServerResponse) }
            lastCheck = Date()
            status = isNewer(text, than: currentVersion) ? .available(text) : .upToDate
        } catch {
            status = .failed("Could not reach the update server.")
        }
    }

    /// Downloads the new version, then swaps it in once this app has quit, and opens it.
    func install() async {
        guard let site = siteURL, case .available = status else { return }
        status = .downloading
        do {
            let (zip, response) = try await URLSession.shared.download(from: site.appendingPathComponent("Ignition.zip"))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ignition-update-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", zip.path, dir.path]
            try unzip.run(); unzip.waitUntilExit()
            let newApp = dir.appendingPathComponent("Ignition.app")
            guard unzip.terminationStatus == 0, FileManager.default.fileExists(atPath: newApp.path) else { throw URLError(.cannotDecodeContentData) }

            status = .installing
            let target = Bundle.main.bundlePath
            let script = """
            #!/bin/bash
            while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.3; done
            rm -rf "\(target)"
            mv "\(newApp.path)" "\(target)"
            xattr -dr com.apple.quarantine "\(target)"
            open "\(target)"
            rm -rf "\(dir.path)"
            """
            let scriptURL = dir.appendingPathComponent("swap.sh")
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            let swap = Process()
            swap.executableURL = URL(fileURLWithPath: "/bin/bash")
            swap.arguments = [scriptURL.path]
            try swap.run()
            NSApp.terminate(nil)
        } catch {
            status = .failed("The update could not be installed. Try the download on the website.")
        }
    }
}

/// Version, update check and the update button, for the Overview.
struct UpdateRow: View {
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(color).font(.title3).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text("Ignition \(updater.currentVersion)").font(.headline)
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            switch updater.status {
            case .available(let version):
                Button("Update to \(version)") { Task { await updater.install() } }
                    .buttonStyle(.glassProminent)
            case .downloading, .installing, .checking:
                ProgressView().controlSize(.small)
            default:
                Button("Check for Updates") { Task { await updater.check() } }
                    .buttonStyle(.glass)
                    .disabled(!updater.canUpdate)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .task { if updater.status == .idle { await updater.check() } }
    }

    private var symbol: String {
        switch updater.status {
        case .available: return "arrow.down.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .upToDate: return "checkmark.circle.fill"
        default: return "flame.fill"
        }
    }
    private var color: Color {
        switch updater.status {
        case .available: return .orange
        case .failed: return .red
        case .upToDate: return .green
        default: return .secondary
        }
    }
    private var message: String {
        switch updater.status {
        case .idle:
            if updater.isDevelopmentBuild { return "Development build, built from source. Updates are off." }
            return updater.canUpdate ? "Not checked yet" : "Updates are not set up in this build"
        case .checking: return "Checking for updates…"
        case .upToDate: return "You have the latest version"
        case .available(let v): return "Version \(v) is available"
        case .downloading: return "Downloading the update…"
        case .installing: return "Installing, Ignition will restart…"
        case .failed(let text): return text
        }
    }
}
