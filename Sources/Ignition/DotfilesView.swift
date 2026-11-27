import SwiftUI
import AppKit
import UniformTypeIdentifiers
import IgnitionCore

struct DotfilesView: View {
    @EnvironmentObject var state: AppState
    @State private var entries: [DotfileEntry] = []
    @State private var suggestions: [String] = []
    @State private var message: String?
    /// Which profiles have each listed file (a file can be in several, like an app).
    @State private var owners: [String: [String]] = [:]

    var body: some View {
        List {
            PageIntro("Configuration files from your home folder. Apply puts them back on every Mac. Don't save passwords or keys here.")
            Section {
                if entries.isEmpty {
                    EmptyRow(symbol: "doc.text", title: "No files saved yet",
                             hint: "Save one found on this Mac below, or add any file from your home folder.")
                }
                ForEach(entries) { entry in savedRow(entry).cardRow() }
            } header: {
                Text("Saved files").listTitle()
            }
            if !suggestions.isEmpty {
                Section {
                    ForEach(suggestions, id: \.self) { rel in suggestionRow(rel).cardRow() }
                } header: {
                    Text("Found on this Mac").listTitle()
                }
            }
            if let message { Section { Text(message).foregroundStyle(.secondary).cardRow() } }
        }
        .cardList()
        .profileBar(count: { Dotfiles.trackedPaths(profiles: [$0]).count })
        .navigationTitle("Dotfiles")
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                AddButton(help: "Add a file or folder from your home folder") {
                    let panel = NSOpenPanel()
                    panel.directoryURL = URL(fileURLWithPath: AppPaths.home)
                    panel.canChooseFiles = true
                    panel.canChooseDirectories = true
                    panel.showsHiddenFiles = true
                    if panel.runModal() == .OK, let url = panel.url { track(url) }
                }
            }
        } }
        .onAppear {
            reload()
        }
        .onChange(of: state.device.editingProfile) { _, _ in reload() }
    }

    private func reload() {
        // Only the files of the profile chosen at the top. A profile that builds on Base gets Base's files
        // when it is applied, but they belong to Base and are listed there.
        let name = state.device.editingProfile
        let own = state.profiles[name]?.copyFiles ?? []
        entries = Dotfiles.scan(profiles: [name], copyFiles: own)
            .sorted { $0.relativePath.localizedCaseInsensitiveCompare($1.relativePath) == .orderedAscending }
        owners = Dictionary(uniqueKeysWithValues: entries.map { ($0.relativePath, Dotfiles.profiles(having: $0.relativePath, among: state.profileNames)) })
        // Not suggested when it is already tracked by a profile this Mac follows or by the one being edited.
        // A profile this Mac does not follow (say Work on a private Mac) does not count: the file here may be
        // a different one (another git email) and is worth tracking for the profiles that are used here.
        let followed = Array(Set(state.layers + [name]))
        let tracked = Dotfiles.trackedPaths(profiles: followed)
        suggestions = Dotfiles.suggestions(tracked: Set(tracked))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private func run(_ body: () throws -> Void) {
        do { try body() } catch { state.errorMessage = error.localizedDescription }
        reload()
        state.refreshChanges()
        // Dotfiles live outside the profile data, so the Apply pill would not notice them on its own:
        // look at what this Mac still needs again.
        Task { if state.hasConfig { _ = await state.computeApplyPlan() } }
    }

    private func track(_ url: URL) {
        run {
            let rels = try Dotfiles.adopt(url, into: state.device.editingProfile, copy: !state.editingIsActive)
            message = "Tracking \(rels.count) file\(rels.count == 1 ? "" : "s") in \(state.title(of: state.device.editingProfile))."
        }
    }

    // MARK: Rows

    /// A saved file, laid out like a row of Apps & Tools: what it is on the left, what needs doing on the right, and
    /// everything else in the "…" menu.
    private func savedRow(_ entry: DotfileEntry) -> some View {
        let fine = entry.state == .linked || entry.state == .copied
        return HStack(spacing: 12) {
            FileTile(kind: FileKind(entry.relativePath), copy: entry.copy, dimmed: entry.state == .missing)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(fileName(entry.relativePath)).font(.headline)
                    if !fine { statusPill(entry) }
                }
                Text("~/" + entry.relativePath).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if !fine {
                Button(entry.copy ? "Copy Here" : "Link") { run { try Dotfiles.apply(entry, log: { _ in }) } }
                    .buttonStyle(.glass).controlSize(.small)
                    .help(entry.state == .conflict ? "Put the saved file here; the file on this Mac is backed up first"
                          : entry.copy ? "Copy the saved file into your home folder" : "Link the saved file into your home folder")
            }
            profilePills(entry)
            moreMenu {
                Button { openInEditor(entry.source) } label: { Label("Open in Editor", systemImage: "square.and.pencil") }
                Button { NSWorkspace.shared.activateFileViewerSelecting([entry.source]) } label: { Label("Show in Finder", systemImage: "folder") }
                Divider()
                Picker(selection: Binding(
                    get: { entry.copy },
                    set: { copy in
                        state.setCopy(entry.relativePath, copy: copy, inEach: owners[entry.relativePath] ?? [entry.profile])
                        reload()
                    })) {
                    Label("Link to the Saved File", systemImage: "link").tag(false)
                    Label("Copy into the Home Folder", systemImage: "doc.on.doc").tag(true)
                } label: { Text("In Your Home Folder") }
                .pickerStyle(.inline)
                Divider()
                let alsoIn = (owners[entry.relativePath] ?? []).filter { $0 != entry.profile }
                Button(role: .destructive) {
                    run { try exclude(entry.relativePath, from: entry.profile) }
                } label: {
                    Label(alsoIn.isEmpty ? "Stop Tracking" : "Remove from \(state.title(of: entry.profile))", systemImage: "minus.circle")
                }
            }
        }
    }

    /// A file found on this Mac that could be saved.
    private func suggestionRow(_ rel: String) -> some View {
        let url = URL(fileURLWithPath: AppPaths.home + "/" + rel)
        return HStack(spacing: 12) {
            FileTile(kind: FileKind(rel), copy: nil, dimmed: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(fileName(rel)).font(.headline)
                Text("~/" + rel).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button("Save") { track(url) }.buttonStyle(.glass).controlSize(.small)
                .help("Save it in \(state.title(of: state.device.editingProfile))")
            moreMenu {
                Button { openInEditor(url) } label: { Label("Open in Editor", systemImage: "square.and.pencil") }
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Label("Show in Finder", systemImage: "folder") }
            }
        }
    }

    /// Opens the file in the text editor, whatever kind of file it is: opening it the usual way would run a script
    /// (a shell script opens in Terminal and runs).
    private func openInEditor(_ url: URL) {
        if let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) {
            NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    // MARK: Profiles of a file

    /// The profiles that have the file, and the + to put it in another one (like a row of Apps & Tools).
    private func profilePills(_ entry: DotfileEntry) -> some View {
        let have = owners[entry.relativePath] ?? [entry.profile]
        return HStack(spacing: 5) {
            ForEach(have, id: \.self) { name in
                DotfilePill(entry: entry, profile: name, owners: have) { included in apply(entry, included: included) }
            }
            AddPill(targets: state.profileNames.filter { !have.contains($0) }, help: "Add to another profile") { name in
                run {
                    try Dotfiles.include(entry, in: name)
                    state.setCopy(entry.relativePath, copy: entry.copy, inEach: have + [name])
                }
            }
        }
    }

    /// Puts the file in exactly these profiles.
    private func apply(_ entry: DotfileEntry, included: Set<String>) {
        let have = owners[entry.relativePath] ?? [entry.profile]
        guard !included.isEmpty || !have.isEmpty else { return }
        run {
            for name in state.profileNames where included.contains(name) && !have.contains(name) {
                try Dotfiles.include(entry, in: name)
            }
            for name in have where !included.contains(name) {
                try exclude(entry.relativePath, from: name)
            }
            state.setCopy(entry.relativePath, copy: entry.copy, inEach: Array(included))
        }
    }

    /// Takes the file out of one profile. The home folder keeps a link to it when another profile still has it
    /// (one this Mac follows first).
    private func exclude(_ relativePath: String, from profile: String) throws {
        guard let entry = Dotfiles.scan(profiles: [profile], copyFiles: state.profiles[profile]?.copyFiles ?? [])
            .first(where: { $0.relativePath == relativePath }) else { return }
        let rest = Dotfiles.profiles(having: relativePath, among: state.profileNames).filter { $0 != profile }
        let next = rest.first(where: state.layers.contains) ?? rest.first
        try Dotfiles.exclude(entry, fallback: next.map { AppPaths.dotfilesDir($0).appendingPathComponent(relativePath) })
        // The profiles that still have it keep the choice; the one it left forgets it.
        state.setCopy(relativePath, copy: entry.copy && !rest.isEmpty, inEach: rest)
    }

    /// The "…" at the end of a row.
    private func moreMenu<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Menu { content() } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15)) }
            .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
            .help("More")
    }

    private func fileName(_ rel: String) -> String { (rel as NSString).lastPathComponent }

    private func statusPill(_ entry: DotfileEntry) -> some View {
        let text: String
        switch entry.state {
        case .missing: text = "Not on this Mac"
        case .conflict: text = "Different file here"
        case .outdatedCopy: text = "Copy differs"
        case .linked, .copied: text = ""
        }
        return HStack(spacing: 3) {
            Image(systemName: icon(entry.state))
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(color(entry.state).opacity(0.16), in: .capsule)
        .foregroundStyle(color(entry.state))
        .help(label(entry))
    }

    private func label(_ e: DotfileEntry) -> String {
        switch e.state {
        case .linked: return "linked"
        case .copied: return "copied, up to date"
        case .missing: return "not on this Mac yet"
        case .conflict: return "a different file exists (will be backed up)"
        case .outdatedCopy: return "copy differs from repo"
        }
    }
    private func icon(_ s: DotfileEntry.State) -> String {
        switch s {
        case .linked, .copied: return "checkmark.circle.fill"
        case .missing: return "circle.dashed"
        case .conflict, .outdatedCopy: return "exclamationmark.triangle.fill"
        }
    }
    private func color(_ s: DotfileEntry.State) -> Color {
        switch s {
        case .linked, .copied: return .green
        case .missing: return .secondary
        case .conflict, .outdatedCopy: return .orange
        }
    }
}

/// A file as a tile, like an app's icon in Apps & Tools: a document, with a small mark for how it gets into the home
/// folder (a link, or a copy).
private struct FileTile: View {
    let kind: FileKind
    /// nil: not saved yet (no mark).
    let copy: Bool?
    var dimmed = false
    private let size: CGFloat = 34

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: kind.symbol)
                .font(.system(size: size * 0.46))
                .foregroundStyle(kind.tint)
                .frame(width: size, height: size)
                .background(kind.tint.opacity(0.18), in: .rect(cornerRadius: size * 0.27))
                .overlay(RoundedRectangle(cornerRadius: size * 0.27).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                .opacity(dimmed ? 0.55 : 1)
            if let copy {
                Image(systemName: copy ? "doc.on.doc.fill" : "link")
                    .font(.system(size: size * 0.26, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: size * 0.5, height: size * 0.5)
                    .background(Color(nsColor: .windowBackgroundColor), in: .circle)
                    .overlay(Circle().strokeBorder(.quaternary, lineWidth: 0.5))
                    .offset(x: size * 0.14, y: size * 0.14)
                    .help(copy ? "Copied into your home folder" : "Linked to the saved file")
            }
        }
        .frame(width: size, height: size)
        .padding(.trailing, size * 0.1)
    }
}

/// What kind of configuration a dotfile is, for its icon. Decided from its path; anything else is a plain document.
struct FileKind {
    let symbol: String
    let tint: Color

    init(_ relativePath: String) {
        let path = relativePath.lowercased()
        let name = (path as NSString).lastPathComponent
        func any(_ parts: [String]) -> Bool { parts.contains { path.contains($0) } }
        if name.hasSuffix(".keylayout") || any(["keyboard layouts/", "karabiner", "keybindings", "keymap", ".inputrc"]) {
            (symbol, tint) = ("keyboard", .purple)
        } else if any([".ssh/", ".gnupg/"]) {
            (symbol, tint) = ("key", .yellow)
        } else if any(["git"]) {
            (symbol, tint) = ("arrow.triangle.branch", .orange)
        } else if any(["zsh", "bash", "fish/", ".profile", ".aliases", ".exports", ".functions", ".hushlogin", "starship", ".env.sh"]) {
            (symbol, tint) = ("terminal", .green)
        } else if any(["vim", "nvim/", ".editorconfig", ".nanorc", "code/user/", "cursor/user/", "zed/", "sublime", "jetbrains"]) {
            (symbol, tint) = ("chevron.left.forwardslash.chevron.right", .blue)
        } else if any(["ghostty", "kitty", "alacritty", "wezterm", "tmux", "iterm", "warp"]) {
            (symbol, tint) = ("macwindow", .teal)
        } else if path.hasPrefix("bin/") || any(["/bin/", "hammerspoon"]) || [".sh", ".py", ".rb", ".js", ".swift"].contains(where: name.hasSuffix) {
            (symbol, tint) = ("scroll", .mint)
        } else if any([".npmrc", ".yarnrc", ".gemrc", "pip", ".tool-versions", "mise/", ".asdfrc", ".cargo/", "brewfile"]) {
            (symbol, tint) = ("shippingbox", .brown)
        } else {
            (symbol, tint) = ("doc.text", .gray)
        }
    }
}

/// A profile that has the file: click to choose, profile by profile, where the file is kept. Applied when the popover
/// closes, so the row stays while you switch.
private struct DotfilePill: View {
    @EnvironmentObject var state: AppState
    let entry: DotfileEntry
    let profile: String
    /// Every profile that has the file now.
    let owners: [String]
    let apply: (Set<String>) -> Void
    @State private var open = false
    @State private var included: Set<String> = []

    var body: some View {
        Button { included = Set(owners); open = true } label: {
            ProfileChip(name: profile, dimmed: !state.layers.contains(profile), showName: true)
        }
        .buttonStyle(.plain)
        .help("In the \(state.title(of: profile)) profile – click to choose which profiles keep it")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text("~/" + entry.relativePath).font(.headline.monospaced())
                VStack(spacing: 0) {
                    ForEach(Array(state.profileNames.enumerated()), id: \.element) { index, name in
                        if index > 0 { Divider() }
                        HStack(spacing: 10) {
                            ProfileChip(name: name, dimmed: !state.layers.contains(name), showName: true)
                                .frame(minWidth: 90, alignment: .leading)
                            Text(state.layers.contains(name) ? "On this Mac" : "Not on this Mac")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { included.contains(name) },
                                set: { on in if on { included.insert(name) } else { included.remove(name) } }))
                                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        }
                        .padding(.vertical, 6)
                    }
                }
                .padding(.horizontal, 10)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
                Text(included.isEmpty
                     ? "In no profile: Ignition stops tracking it. The file stays on this Mac."
                     : "Each profile keeps its own copy of the file. A Mac that uses several gets the one of the last profile.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16).frame(width: 340)
            .onDisappear { if included != Set(owners) { apply(included) } }
        }
    }
}
