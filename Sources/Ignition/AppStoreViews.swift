import SwiftUI
import AppKit
import IgnitionCore

/// Finds the icon of an installed app by name, for lists that only know a Homebrew token or a title.
/// Safe to use from any thread.
enum AppIconIndex {
    /// Read from list builders in the background too, so every access goes through the lock.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var index: [String: String] = [:]
    nonisolated(unsafe) private static var builtAt = Date.distantPast
    /// Answers of the near-match search (a walk over every app), kept until the index is rebuilt.
    nonisolated(unsafe) private static var fuzzy: [String: String?] = [:]

    private static func normalize(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Call with the lock held.
    private static func refreshIndex() {
        if Date().timeIntervalSince(builtAt) > 30 {
            index = Dictionary(InstalledApp.scan().map { (normalize($0.name), $0.path) }, uniquingKeysWith: { first, _ in first })
            fuzzy = [:]
            builtAt = Date()
        }
    }

    /// The installed app with exactly this name ("visual-studio-code" is "Visual Studio Code"), no guessing: for
    /// saving icons, where a near match would store another app's icon under this name.
    static func exactPath(for name: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        refreshIndex()
        return index[normalize(name)]
    }

    /// The path of the installed app that best matches one of the names, if any.
    static func path(for names: [String?]) -> String? {
        lock.lock(); defer { lock.unlock() }
        refreshIndex()
        let wanted = names.compactMap { $0 }.map(normalize).filter { !$0.isEmpty }
        for name in wanted { if let path = index[name] { return path } }
        let memoKey = wanted.joined(separator: "|")
        if let known = fuzzy[memoKey] { return known }
        // "visual-studio-code" vs "Visual Studio Code" already match above; this catches
        // names with extra words, e.g. a cask "zoom" for "zoom.us".
        var found: String?
        for name in wanted where name.count >= 4 {
            if let hit = index.first(where: { $0.key.hasPrefix(name) || name.hasPrefix($0.key) && $0.key.count >= 4 }) { found = hit.value; break }
        }
        fuzzy[memoKey] = found
        return found
    }
}

private let appStoreAppPath = "/System/Applications/App Store.app"

/// The App Store's own icon, or a symbol where it cannot be found.
struct AppStoreLogo: View {
    var size: CGFloat = 34
    var body: some View {
        if FileManager.default.fileExists(atPath: appStoreAppPath) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: appStoreAppPath))
                .resizable().interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "bag.fill")
                .font(.system(size: size * 0.5)).foregroundStyle(.blue)
                .frame(width: size, height: size)
                .glassEffect(.regular, in: .rect(cornerRadius: size * 0.27))
        }
    }
}

// MARK: - Detail page for an App Store app

struct AppStoreDetailView: View {
    @EnvironmentObject var store: BrewStore
    @EnvironmentObject var state: AppState
    let entry: MasEntry
    @State private var info: AppStoreInfo?
    @State private var loaded = false
    @State private var confirmGet = false
    @State private var showAllText = false
    @State private var output: [String] = []

    private var ref: PackageRef { .mas(entry.id, entry.name) }
    private var isInstalled: Bool { store.masInstalled.contains(entry.id) }
    private var isWorking: Bool { store.working.contains(ref.key) }
    private var inProfiles: [String] { store.profiles(containing: ref, state: state) }
    private var activeHave: [String] { inProfiles.filter { state.layers.contains($0) } }
    private var appURL: URL? {
        if let id = info?.bundleId, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        return AppIconIndex.path(for: [entry.name]).map { URL(fileURLWithPath: $0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if let text = info?.description, !text.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(text)
                            .font(.body)
                            .lineLimit(showAllText ? nil : 6)
                            .textSelection(.enabled)
                        if text.count > 400 {
                            Button(showAllText ? "Show less" : "Show more") { showAllText.toggle() }
                                .buttonStyle(.link)
                        }
                    }
                }

                DetailCard("Details") {
                    DetailRow("On this Mac") {
                        Label(isInstalled ? "Installed" : "Not installed",
                              systemImage: isInstalled ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(isInstalled ? Color.green : Color.secondary)
                    }
                    DetailRow("Source") { Text("Mac App Store") }
                    if !loaded {
                        DetailRow("Loading") { ProgressView().controlSize(.small) }
                    } else if let info {
                        if let v = info.version, !v.isEmpty { DetailRow("Version") { Text(v) } }
                        if let size = info.sizeText { DetailRow("Size") { Text(size) } }
                        if let price = info.formattedPrice { DetailRow("Price") { Text(price) } }
                        if let seller = info.sellerName { DetailRow("Developer") { Text(seller) } }
                        if let genre = info.primaryGenreName { DetailRow("Category") { Text(genre) } }
                        if let rating = info.averageUserRating, rating > 0 {
                            DetailRow("Rating") {
                                Label(String(format: "%.1f", rating) + (info.userRatingCount.map { " (\($0.formatted()) ratings)" } ?? ""),
                                      systemImage: "star.fill")
                                    .foregroundStyle(.orange)
                            }
                        }
                        if let os = info.minimumOsVersion { DetailRow("Requires") { Text("macOS \(os) or later") } }
                        if let date = info.updatedDate { DetailRow("Updated") { Text(date.formatted(date: .abbreviated, time: .omitted)) } }
                        if let age = info.contentAdvisoryRating { DetailRow("Age rating") { Text(age) } }
                        if let languages = info.languageCodesISO2A, !languages.isEmpty {
                            DetailRow("Languages") { Text("\(languages.count) language\(languages.count == 1 ? "" : "s")") }
                        }
                        if let bundle = info.bundleId { DetailRow("Bundle ID") { Text(bundle).textSelection(.enabled).font(.body.monospaced()) } }
                        if let site = info.sellerUrl, let url = URL(string: site) {
                            DetailRow("Website") {
                                Link(destination: url) { Label(url.host() ?? site, systemImage: "arrow.up.forward.square") }
                            }
                        }
                    } else {
                        DetailRow("Details") {
                            Text("Could not load the App Store details (offline?).").foregroundStyle(.secondary)
                        }
                    }
                    DetailRow("App Store ID") { Text(String(entry.id)).textSelection(.enabled).font(.body.monospaced()) }
                }

                if let notes = info?.releaseNotes, !notes.isEmpty {
                    DetailCard("What’s new" + (info?.version.map { " in \($0)" } ?? "")) {
                        Text(notes).textSelection(.enabled).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                ProfilesCard(ref: ref)

                if !output.isEmpty {
                    DetailCard("Output") {
                        ScrollView {
                            Text(output.suffix(200).joined(separator: "\n"))
                                .font(.callout.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(height: 160)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .navigationTitle(entry.name)
        .task(id: entry.id) {
            loaded = false
            info = await AppStoreCatalog.lookup(id: entry.id)
            loaded = true
            await store.refreshEverything()
        }
        .confirmationDialog("Get \(entry.name)", isPresented: $confirmGet) {
            ForEach(state.layers, id: \.self) { name in
                Button("Install and add to \(state.title(of: name))") { install(addTo: name) }
            }
            Button("Install on this Mac only") { install(addTo: nil) }
        } message: {
            Text(state.simpleMode ? "Save it to have it installed again when you restore your setup."
                 : "Put it in a profile so every Mac that uses it gets it. You can also add it to other profiles with the + pill without installing.")
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(alignment: .center, spacing: 20) {
            Group {
                if let art = info?.artworkUrl512, let url = URL(string: art) {
                    AsyncImage(url: url) { image in
                        image.resizable().interpolation(.high)
                    } placeholder: {
                        AppStoreLogo(size: 88)
                    }
                    .frame(width: 88, height: 88)
                    .clipShape(.rect(cornerRadius: 20))
                } else if let appURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                        .resizable().interpolation(.high).frame(width: 88, height: 88)
                } else {
                    AppStoreLogo(size: 88)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(info?.trackName ?? entry.name).font(.system(size: 32, weight: .bold))
                HStack(spacing: 6) {
                    AppStoreLogo(size: 18)
                    Text(["Mac App Store", info?.version].compactMap { $0 }.joined(separator: " · "))
                }
                .font(.title3).foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)
            actions
        }
    }

    @ViewBuilder
    private var actions: some View {
        if isWorking {
            ProgressView().controlSize(.large)
        } else {
            HStack(spacing: 10) {
                if isInstalled {
                    if let update = store.update(for: ref) {
                        Button { Task { await store.upgrade(ref, brew: nil) } } label: {
                            Label("Update to \(update.to)", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(.glassProminent).controlSize(.large)
                    }
                } else if Mas.isInstalled {
                    Button("Get") {
                        if activeHave.isEmpty { confirmGet = true } else { install(addTo: nil) }
                    }
                    .buttonStyle(.glassProminent).controlSize(.large)
                }
                // Cannot install from here: opening the App Store page is the way to get it.
                if !isInstalled && !Mas.isInstalled { openInStoreButton }
                AddToProfileButton(ref: ref)
                if isInstalled {
                    UninstallButton(ref: ref, assumeInstalled: true).controlSize(.large)
                }
                MoreMenu {
                    if isInstalled, let appURL {
                        Button { NSWorkspace.shared.open(appURL) } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                        Button { NSWorkspace.shared.activateFileViewerSelecting([appURL]) } label: { Label("Show in Finder", systemImage: "folder") }
                    }
                    Button { openInStore() } label: { Label("Open in App Store", systemImage: "bag") }
                }
            }
        }
    }

    /// The main button when Ignition cannot install the app itself.
    private var openInStoreButton: some View {
        Button { openInStore() } label: { Label("Open in App Store", systemImage: "bag") }
            .buttonStyle(.glassProminent).controlSize(.large)
    }

    private func openInStore() {
        if let url = AppStoreCatalog.storeURL(id: entry.id) { NSWorkspace.shared.open(url) }
    }

    private func install(addTo profile: String?) {
        output = []
        Task {
            let result = await store.installFromAppStore(entry)
            if !result.ok { output = [result.combined.isEmpty ? "Install failed." : result.combined] }
            if result.ok, let profile { store.add(ref, to: profile, state: state) }
        }
    }

}
