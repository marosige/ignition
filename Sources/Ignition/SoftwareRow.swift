import SwiftUI
import AppKit
import IgnitionCore

// MARK: - A row of Apps & Tools, drawn from plain values

/// What the rows of Apps & Tools need to know about the app, worked out once per redraw of the list.
///
/// The rows do not watch the app's state themselves. A change elsewhere in the app (a sync, a setting, another
/// row's install) then redraws none of them, and a change that matters redraws only the rows it touches: each row
/// compares what it shows with what it showed (see `SoftwareRow`). With hundreds of rows this keeps the window
/// responding.
struct RowContext: Equatable {
    var simple: Bool
    var mainProfile: String
    var profileNames: [String]
    var looks: [String: ProfileLook]
    var iconRevision: Int
    /// The Updates filter is on (failed and finished updates are shown).
    var updatesOnly: Bool
    /// "Update All" is running.
    var updatingAll: Bool
    var masAvailable: Bool
}

/// The pill next to the name.
enum RowStatus: Equatable {
    case none, installing, notInstalled, updating
    case update(from: String, to: String, waiting: Bool)
    case failed(log: String)
    case updated(to: String)
}

/// One row, as values.
struct SoftwareRowModel: Equatable {
    var item: SoftwareItem
    /// Taken out of the list by a profile change, shown dimmed for a moment.
    var leaving = false
    /// The installed app, for its icon.
    var iconPath: String?
    var status: RowStatus = .none
    /// Updating now (a spinner at the end of the row).
    var busy = false
    /// Has an update, and nothing is updating everything.
    var canUpdate = false
    /// Profiles that include it and that ignore it.
    var have: [String] = []
    var ignoring: [String] = []
    /// Profiles it can be added to, and that can ignore it.
    var addTargets: [String] = []
    var ignoreTargets: [String] = []
    /// Pills with the profile's name (else only its icon).
    var showNames = true
    /// Installed from the web, and Homebrew has it: it can take the app over.
    var adoptable: BrewPackage?
    var adoptBusy = false
    /// Not installed and being installed.
    var installing = false
    /// Has a page to open.
    var canOpen = false
}

/// What the buttons of a row do. Not compared: the same work whatever the row shows.
struct SoftwareRowActions {
    let open: (SoftwareItem) -> Void
    let add: (PackageRef, String?, String) -> Void
    let ignore: (PackageRef, String) -> Void
    let update: (SoftwareItem) -> Void
    let install: (SoftwareItem) -> Void
    let adopt: (BrewPackage) -> Void
    let uninstall: (PackageRef, [String]) -> Void
    let loadDescription: (Int) async -> Void
}

struct SoftwareRow: View, Equatable {
    let model: SoftwareRowModel
    let context: RowContext
    let actions: SoftwareRowActions

    static func == (a: SoftwareRow, b: SoftwareRow) -> Bool { a.model == b.model && a.context == b.context }

    private var item: SoftwareItem { model.item }

    var body: some View {
        let _ = Bench.count("SoftwareRow")
        HStack(spacing: 12) {
            SoftwareIcon(source: item.source, names: [item.package?.token, item.name], iconPath: model.iconPath,
                         revision: context.iconRevision)
            Button { actions.open(item) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(item.name).font(.headline)
                        // What is happening to it sits next to the name in a pill; the description stays below.
                        status
                    }
                    Text(InstalledView.shortDescription(item.desc)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .contentShape(Rectangle())
                .task { if case .mas(let id, _) = item.ref { await actions.loadDescription(id) } }
            }
            .buttonStyle(.plain)
            .disabled(!model.canOpen)
            Spacer()
            if model.busy {
                ProgressView().controlSize(.small)
            } else if model.canUpdate {
                Button("Update") { actions.update(item) }
                    .buttonStyle(.glass).controlSize(.small)
            }
            if item.installed, case .manual(let appName) = item.ref { webAppActions(appName) }
            RowPills(model: model, context: context, actions: actions)
            if item.installed {
                RowUninstallButton(ref: item.ref, activeHave: model.have.filter { context.looks[$0]?.onMac ?? false },
                                   context: context, actions: actions)
            } else if !item.ignored {
                missingActions
            }
        }
        .opacity(item.ignored ? 0.7 : 1)
        .opacity(model.leaving ? 0.45 : 1)
    }

    @ViewBuilder
    private var status: some View {
        switch model.status {
        case .none: EmptyView()
        case .installing: statusPill("Installing…", color: .orange)
        case .notInstalled: statusPill("Not installed", symbol: "arrow.down.circle.dashed", color: .orange)
        case .updating: statusPill("Updating…", color: .orange)
        case .update(let from, let to, let waiting):
            statusPill((waiting ? "Waiting · " : "") + "\(from) → \(to)", color: waiting ? .secondary : .orange)
        case .failed(let log): UpdateFailurePill(title: item.name, log: log)
        case .updated(let to): statusPill("Updated to \(to)", symbol: "checkmark.circle.fill", color: .green)
        }
    }

    private func statusPill(_ text: String, symbol: String? = nil, color: Color) -> some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(color.opacity(0.16), in: .capsule)
        .foregroundStyle(color)
    }

    /// For an app installed from the web: let Homebrew take it over when it has a cask, or look for its installer.
    @ViewBuilder
    private func webAppActions(_ appName: String) -> some View {
        if let package = model.adoptable {
            if model.adoptBusy {
                ProgressView().controlSize(.small)
            } else {
                Button("Use Homebrew") { actions.adopt(package) }
                    .buttonStyle(.glass).controlSize(.small)
                    .help("Let Homebrew manage this app, so it can be updated here and reinstalled on restore")
            }
        }
        Button { openInstallerSearch(for: appName) } label: { Image(systemName: "magnifyingglass") }
            .buttonStyle(.borderless)
            .help("Search the web for its installer")
    }

    /// What a profile lists but this Mac lacks: install it here (or look for the installer of an app from the web).
    @ViewBuilder
    private var missingActions: some View {
        if model.installing {
            ProgressView().controlSize(.small)
        } else {
            switch item.ref {
            case .cask, .formula:
                if item.package != nil {
                    Button { actions.install(item) } label: { Image(systemName: "arrow.down.to.line") }
                        .buttonStyle(.borderless)
                        .help("Install on this Mac")
                }
            case .mas:
                Button { actions.install(item) } label: { Image(systemName: "arrow.down.to.line") }
                    .buttonStyle(.borderless)
                    .help("Install from the App Store")
                    .disabled(!context.masAvailable)
            case .manual(let appName):
                Button { openInstallerSearch(for: appName) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless)
                    .help("Search the web for the installer")
            case .vscode, .plugin, .github:
                EmptyView()
            }
        }
    }
}

// MARK: - Pills

/// Which profiles include and ignore the software, and the + to add it to another or ignore it there.
private struct RowPills: View {
    let model: SoftwareRowModel
    let context: RowContext
    let actions: SoftwareRowActions
    @State private var toolInfo = false
    @Environment(\.listHold) private var hold

    private var ref: PackageRef { model.item.ref }
    private var comment: String? { model.item.desc }

    var body: some View {
        if ref.isIgnitionTool {
            Button { toolInfo = true } label: {
                HStack(spacing: 3) {
                    Image(systemName: "flame.fill")
                    Text("Ignition")
                }
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.orange.opacity(0.18), in: .capsule)
                .foregroundStyle(.orange)
            }
            .buttonStyle(.plain)
            .help("Why is this here?")
            .popover(isPresented: $toolInfo, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("A tool Ignition depends on").font(.headline)
                    Text("Ignition needs \(ref.title) to do its work, so it installs it by itself when needed. It does not have to be in a profile.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(16).frame(width: 280)
            }
        } else {
            HStack(spacing: 5) {
                ForEach(model.have, id: \.self) { name in
                    if let look = context.looks[name] {
                        RowPill(ref: ref, comment: comment, look: look, simple: context.simple, showName: model.showNames, ignored: false)
                    }
                }
                ForEach(model.ignoring, id: \.self) { name in
                    if let look = context.looks[name] {
                        RowPill(ref: ref, comment: comment, look: look, simple: context.simple, showName: model.showNames, ignored: true)
                    }
                }
                AddPillFace(looks: context.looks, simple: context.simple, mainProfile: context.mainProfile,
                            targets: model.addTargets, ignoreTargets: model.ignoreTargets,
                            highlight: model.have.isEmpty && model.ignoring.isEmpty,
                            help: model.have.isEmpty ? "Not in any profile – add it to one" : "Add to another profile",
                            add: { name in hold?.touched(); actions.add(ref, comment, name) },
                            ignore: { name in hold?.touched(); actions.ignore(ref, name) })
            }
            // The pills get their room before the description does.
            .layoutPriority(1)
        }
    }
}

/// A profile that includes (or ignores) the software: click to move it, ignore it or take it out, profile by profile.
private struct RowPill: View {
    let ref: PackageRef
    let comment: String?
    let look: ProfileLook
    let simple: Bool
    let showName: Bool
    let ignored: Bool
    @State private var open = false
    @Environment(\.listHold) private var hold

    var body: some View {
        Button { hold?.touched(); open = true } label: {
            if ignored { IgnoredFace(look: look, simple: simple, showName: showName) }
            else { ChipFace(look: look, simple: simple, dimmed: !look.onMac, showName: showName) }
        }
        .buttonStyle(.plain)
        .help(ignored ? "Ignored in \(look.title) – click to change"
              : simple ? "Saved in your setup – click to change" : "In the \(look.title) profile – click to move, ignore or remove")
        .popover(isPresented: $open, arrowEdge: .bottom) { ProfileSwitchesPopover(ref: ref, comment: comment, onApply: { hold?.touched() }) }
        .onChange(of: open) { _, isOpen in hold.map { $0.open = max(0, $0.open + (isOpen ? 1 : -1)) } }
        .onDisappear { if open, let hold { hold.open = max(0, hold.open - 1) } }
    }
}

/// A profile that knows this software and does not want it: its chip, dimmed, with a crossed-out eye.
struct IgnoredFace: View {
    let look: ProfileLook
    let simple: Bool
    var showName = false

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "eye.slash").font(.system(size: 9, weight: .bold))
            if simple {
                // With one setup there is no profile to name (its chip would say "Saved").
                Text("Ignored").font(.caption2.weight(.semibold))
            } else {
                ChipFace(look: look, simple: false, dimmed: true, showName: showName)
            }
        }
        .foregroundStyle(.secondary)
        .opacity(look.onMac ? 1 : 0.6)
    }
}

// MARK: - Uninstall

/// Trash button with the same question everywhere: remove from this Mac, and from the profiles?
private struct RowUninstallButton: View {
    let ref: PackageRef
    /// Profiles on this Mac that include it.
    let activeHave: [String]
    let context: RowContext
    let actions: SoftwareRowActions
    @State private var confirm = false

    var body: some View {
        if !ref.isIgnitionTool {
            let titles = activeHave.map { context.looks[$0]?.title ?? $0 }.joined(separator: ", ")
            Button { confirm = true } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Uninstall from this Mac")
                .confirmationDialog("Uninstall \(ref.title) from this Mac?", isPresented: $confirm) {
                    if activeHave.isEmpty {
                        Button("Uninstall", role: .destructive) { actions.uninstall(ref, []) }
                    } else {
                        Button("Uninstall and remove from \(titles)", role: .destructive) { actions.uninstall(ref, activeHave) }
                        Button(context.simple ? "Uninstall, keep it saved" : "Uninstall, keep in profiles", role: .destructive) {
                            actions.uninstall(ref, [])
                        }
                    }
                } message: {
                    Text(activeHave.isEmpty ? (context.simple ? "It is not saved in your setup." : "It is not in any profile on this Mac.")
                         : (context.simple ? "If it stays saved, the next Apply installs it again." : "If it stays in a profile, the next Apply installs it again."))
                }
        }
    }
}
