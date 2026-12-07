import SwiftUI
import IgnitionCore

// MARK: - The Apps & Tools list, built away from the main thread

/// What the Apps & Tools list is made of, copied so it can be built in the background.
struct InstalledListInput {
    /// "~saved": what the profiles list; nil: this Mac.
    let scope: String?
    let profile: String?
    let installed: [BrewPackage]
    let masEntries: [MasEntry]
    let masDescriptions: [Int: String]
    let masInstalled: Set<Int>
    let otherApps: [OtherApp]
    let otherMatches: [String: BrewPackage]
    let catalog: [BrewPackage]
    let profiles: [String: Profile]
    let profileNames: [String]
    let layers: [String]
    /// Names and descriptions saved with the profiles: used where the catalog does not say.
    let savedInfo: [String: SoftwareInfo]
}

/// The built list, with what the filters ask about each row worked out in advance.
struct InstalledList {
    /// The rows of the chosen scope (this Mac, one profile, or all of them).
    var items: [SoftwareItem] = []
    /// What the profiles in view ignore (only on "In a profile").
    var ignored: [SoftwareItem] = []
    /// Keys of this Mac's software that is in no profile and ignored by none of this Mac's.
    var unassigned: Set<String> = []
    /// Keys of this Mac's software that only profiles switched off here list.
    var profileOff: Set<String> = []
    /// Everything the profiles list, counted once.
    var allSavedCount = 0

    static func build(_ input: InstalledListInput) -> InstalledList {
        var out = InstalledList()
        let installedIDs = Set(input.installed.map(\.id))
        var catalog: [String: BrewPackage] = [:]
        catalog.reserveCapacity(input.catalog.count)
        for package in input.catalog { catalog[package.id] = package }
        for package in input.installed where catalog[package.id] == nil { catalog[package.id] = package }

        // Which profiles list or ignore what, by item key.
        var listing: [String: Set<String>] = [:]
        var ignoring: [String: Set<String>] = [:]
        var allSaved = Set<String>()
        for (name, profile) in input.profiles {
            let pk = profile.packages
            let keys = pk.casks.map { "cask:\($0.name)" } + pk.brews.map { "formula:\($0.name)" }
                + pk.mas.map { "mas:\($0.id)" } + pk.manual.map { "manual:\($0.name)" }
            for key in keys { listing[key, default: []].insert(name) }
            if input.profileNames.contains(name) { allSaved.formUnion(keys) }
            for entry in pk.ignored { ignoring[entry.key, default: []].insert(name) }
        }
        // Both forms of one app (from the web, and its Homebrew cask) count once.
        out.allSavedCount = Set(allSaved.map { key in
            key.hasPrefix("manual:") ? (input.otherMatches[String(key.dropFirst(7))]?.ref.key ?? key) : key
        }).count
        let layers = Set(input.layers)
        // An app installed from the web here and the Homebrew cask that has it are one app (as in BrewStore.aliases).
        var webAppOfCask: [String: String] = [:]
        for (app, cask) in input.otherMatches.sorted(by: { $0.key < $1.key }) where webAppOfCask[cask.token] == nil {
            webAppOfCask[cask.token] = app
        }
        func keys(_ ref: PackageRef) -> [String] {
            switch ref {
            case .manual(let name): if let cask = input.otherMatches[name] { return [ref.key, cask.ref.key] }
            case .cask(let token): if let app = webAppOfCask[token] { return [ref.key, "manual:\(app)"] }
            default: break
            }
            return [ref.key]
        }
        /// The key both forms of an app share, so the list shows it once.
        func canonical(_ ref: PackageRef) -> String {
            if case .manual(let name) = ref, let cask = input.otherMatches[name] { return cask.ref.key }
            return ref.key
        }
        func listed(_ ref: PackageRef) -> Bool { keys(ref).contains { !(listing[$0] ?? []).isEmpty } }
        func saved(_ ref: PackageRef) -> Bool { keys(ref).contains { !(listing[$0] ?? []).isDisjoint(with: layers) } }
        func ignored(_ ref: PackageRef) -> Bool { keys(ref).contains { !(ignoring[$0] ?? []).isDisjoint(with: layers) } }

        func isInstalled(_ ref: PackageRef) -> Bool {
            switch ref {
            case .cask, .formula: return installedIDs.contains(ref.key)
            case .mas(let id, _): return input.masInstalled.contains(id)
            case .manual(let name): return AppIconIndex.path(for: [name]) != nil
            case .vscode, .plugin, .github: return false
            }
        }
        func nonEmpty(_ text: String?) -> String? { text.flatMap { $0.isEmpty ? nil : $0 } }
        func sorted(_ items: [SoftwareItem]) -> [SoftwareItem] {
            items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }

        // This Mac: always built, the "Off profile" choice depends on it.
        let brew = input.installed.map {
            SoftwareItem(ref: $0.ref, name: $0.name, desc: $0.desc, source: $0.kind == .cask ? .cask : .formula, package: $0)
        }
        let mas = input.masEntries.map {
            SoftwareItem(ref: .mas($0.id, $0.name), name: $0.name,
                         desc: input.masDescriptions[$0.id] ?? nonEmpty(input.savedInfo["mas:\($0.id)"]?.desc) ?? "Mac App Store", source: .appStore, package: nil)
        }
        let other = input.otherApps.map { app in
            SoftwareItem(ref: .manual(app.name), name: app.name,
                         desc: input.otherMatches[app.name].map { "Installed from other sources · Homebrew has it as “\($0.token)”" } ?? "Installed from other sources",
                         source: .other, package: nil)
        }
        let thisMac = sorted(brew + mas + other)
        for item in thisMac where !item.ref.isIgnitionTool {
            let isListed = listed(item.ref), isIgnored = ignored(item.ref)
            if !isListed && !isIgnored { out.unassigned.insert(item.ref.key) }
            if isListed && !saved(item.ref) && !isIgnored { out.profileOff.insert(item.ref.key) }
        }
        guard input.scope == "~saved" else { out.items = thisMac; return out }

        func entry(_ kind: BrewPackage.Kind, _ token: String) -> BrewPackage {
            let key = "\(kind.rawValue):\(token)"
            if let known = catalog[key] { return known }
            let info = input.savedInfo[key]
            return BrewPackage(kind: kind, token: token, name: info?.name, desc: info?.desc ?? "")
        }
        func profileItems(_ name: String) -> [SoftwareItem] {
            guard let pk = input.profiles[name]?.packages else { return [] }
            var items: [SoftwareItem] = []
            for e in pk.casks {
                // Listed as a Homebrew app but installed here from the web: shown as what this Mac has.
                if !installedIDs.contains("cask:\(e.name)"), let app = webAppOfCask[e.name] {
                    items.append(SoftwareItem(ref: .manual(app), name: app,
                                              desc: "Installed from other sources · Homebrew has it as “\(e.name)”", source: .other, package: nil))
                    continue
                }
                let p = entry(.cask, e.name)
                items.append(SoftwareItem(ref: .cask(e.name), name: p.name, desc: p.desc.isEmpty ? (e.comment ?? "") : p.desc,
                                          source: .cask, package: p, installed: isInstalled(.cask(e.name))))
            }
            for e in pk.brews {
                let p = entry(.formula, e.name)
                items.append(SoftwareItem(ref: .formula(e.name), name: p.name, desc: p.desc.isEmpty ? (e.comment ?? "") : p.desc,
                                          source: .formula, package: p, installed: isInstalled(.formula(e.name))))
            }
            for m in pk.mas {
                items.append(SoftwareItem(ref: .mas(m.id, m.name), name: m.name, desc: input.masDescriptions[m.id] ?? nonEmpty(input.savedInfo["mas:\(m.id)"]?.desc) ?? "Mac App Store",
                                          source: .appStore, package: nil, installed: input.masInstalled.contains(m.id)))
            }
            for e in pk.manual {
                items.append(SoftwareItem(ref: .manual(e.name), name: e.name, desc: "Installed from other sources",
                                          source: .other, package: nil, installed: isInstalled(.manual(e.name))))
            }
            return items
        }

        let names = input.profile.flatMap { input.profileNames.contains($0) ? [$0] : nil } ?? input.profileNames
        var seen = Set<String>()
        out.items = sorted(names.flatMap(profileItems).filter { seen.insert(canonical($0.ref)).inserted })

        var seenIgnored = Set<String>()
        var ignoredRows: [SoftwareItem] = []
        for name in names {
            guard let packages = input.profiles[name]?.packages else { continue }
            for e in packages.ignored where !seenIgnored.contains(e.key) {
                guard let ref = PackageRef(ignoredKey: e.key, title: e.title) else { continue }
                // A profile that lists it as well (two Macs edited it) shows it in the list, not here. Another
                // profile including it does not matter: then it is in both parts.
                if keys(ref).contains(where: { (listing[$0] ?? []).contains(name) }) { continue }
                seenIgnored.insert(e.key)
                let package: BrewPackage? = {
                    switch ref {
                    case .cask(let t): return entry(.cask, t)
                    case .formula(let t): return entry(.formula, t)
                    default: return nil
                    }
                }()
                let source: SoftwareSource = { switch ref { case .cask: return .cask; case .formula: return .formula; case .mas: return .appStore; default: return .other } }()
                var desc = package?.desc ?? ""
                if desc.isEmpty { desc = source == .appStore ? "Mac App Store" : (source == .other ? "Installed from other sources" : "") }
                ignoredRows.append(SoftwareItem(ref: ref, name: package?.name ?? e.title, desc: desc, source: source, package: package,
                                                installed: isInstalled(ref), ignored: true))
            }
        }
        out.ignored = sorted(ignoredRows)
        return out
    }
}

// MARK: - Rows that leave the list wait a moment

/// Tells the software list that you are changing a row's profiles (a pill or the + was used), so rows that no
/// longer belong in the list stay a little longer: a misclick can be undone before the row is gone.
/// A plain object, the same one for the whole list, so handing it down redraws nothing.
final class ListHold {
    var touched: () -> Void = {}
    /// Popovers of the list's pills that are open: rows do not leave while one is.
    var open = 0
}

private struct ListHoldKey: EnvironmentKey {
    static let defaultValue: ListHold? = nil
}

extension EnvironmentValues {
    var listHold: ListHold? {
        get { self[ListHoldKey.self] }
        set { self[ListHoldKey.self] = newValue }
    }
}

// MARK: - Placeholders while a list loads

/// Gray shapes laid out like the rows that are coming, with a light sweeping across them.
struct SkeletonList: View {
    var rows = 12

    var body: some View {
        Form {
            Section {
                ForEach(0..<rows, id: \.self) { SkeletonRow(seed: $0) }
            }
        }
        .formStyle(.grouped)
        .allowsHitTesting(false)
        .accessibilityLabel("Loading")
    }
}

/// One placeholder row: icon, name, description, a pill and a button, as a software row has them.
struct SkeletonRow: View {
    let seed: Int
    private static let names: [CGFloat] = [120, 86, 150, 104, 132, 92, 160, 112]
    private static let descriptions: [CGFloat] = [260, 210, 300, 180, 240, 280, 200, 230]

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9).frame(width: 34, height: 34).padding(.trailing, 3.4)
            VStack(alignment: .leading, spacing: 7) {
                Capsule().frame(width: Self.names[seed % Self.names.count], height: 11)
                Capsule().frame(width: Self.descriptions[(seed * 3) % Self.descriptions.count], height: 8)
            }
            Spacer()
            Capsule().frame(width: 44, height: 16)
            Circle().frame(width: 16, height: 16)
        }
        .foregroundStyle(Color.primary.opacity(0.09))
        .padding(.vertical, 2)
        .shimmer()
    }
}

extension View {
    /// A soft highlight sweeping across the view's shapes, for placeholders (still when Reduce Motion is on).
    func shimmer() -> some View { modifier(Shimmer()) }
}

private struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One sweep across, in seconds.
    private let period: Double = 1.4

    func body(content: Content) -> some View {
        content.overlay {
            if !reduceMotion {
                // Driven by the clock, frame by frame: an animation started on appear does not run inside list rows.
                TimelineView(.animation) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                    GeometryReader { geo in
                        let band = max(geo.size.width * 0.35, 120)
                        LinearGradient(colors: [.clear, Color.white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: band, height: geo.size.height)
                            .offset(x: -band + phase * (geo.size.width + band))
                    }
                }
                .mask(content)
                .allowsHitTesting(false)
            }
        }
    }
}
