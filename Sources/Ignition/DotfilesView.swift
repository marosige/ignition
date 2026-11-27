import SwiftUI
import AppKit
import IgnitionCore

struct DotfilesView: View {
    @EnvironmentObject var state: AppState
    @State private var entries: [DotfileEntry] = []
    @State private var suggestions: [String] = []
    @State private var message: String?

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
            FileTile(copy: entry.copy, dimmed: entry.state == .missing)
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
            moreMenu {
                Button { NSWorkspace.shared.open(entry.source) } label: { Label("Open in Editor", systemImage: "square.and.pencil") }
                Button { NSWorkspace.shared.activateFileViewerSelecting([entry.source]) } label: { Label("Show in Finder", systemImage: "folder") }
                Divider()
                Picker(selection: Binding(
                    get: { entry.copy },
                    set: { copy in
                        state.setCopy(entry.relativePath, copy: copy, in: entry.profile)
                        reload()
                    })) {
                    Label("Link to the Saved File", systemImage: "link").tag(false)
                    Label("Copy into the Home Folder", systemImage: "doc.on.doc").tag(true)
                } label: { Text("In Your Home Folder") }
                .pickerStyle(.inline)
                let others = state.profileNames.filter { $0 != entry.profile }
                if !others.isEmpty {
                    Menu {
                        ForEach(others, id: \.self) { target in
                            Button {
                                run {
                                    try Dotfiles.move(entry, to: target)
                                    state.setCopy(entry.relativePath, copy: entry.copy, in: target)
                                }
                            } label: { Label(state.title(of: target), systemImage: state.symbol(of: target)) }
                        }
                    } label: { Label("Move to Profile", systemImage: "arrow.left.arrow.right") }
                }
                Divider()
                Button(role: .destructive) {
                    run {
                        try Dotfiles.remove(entry)
                        state.setCopy(entry.relativePath, copy: false, in: entry.profile)
                    }
                } label: { Label("Stop Tracking", systemImage: "minus.circle") }
            }
        }
    }

    /// A file found on this Mac that could be saved.
    private func suggestionRow(_ rel: String) -> some View {
        let url = URL(fileURLWithPath: AppPaths.home + "/" + rel)
        return HStack(spacing: 12) {
            FileTile(copy: nil, dimmed: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(fileName(rel)).font(.headline)
                Text("~/" + rel).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button("Save") { track(url) }.buttonStyle(.glass).controlSize(.small)
                .help("Save it in \(state.title(of: state.device.editingProfile))")
            moreMenu {
                Button { NSWorkspace.shared.open(url) } label: { Label("Open in Editor", systemImage: "square.and.pencil") }
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Label("Show in Finder", systemImage: "folder") }
            }
        }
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
    /// nil: not saved yet (no mark).
    let copy: Bool?
    var dimmed = false
    private let size: CGFloat = 34

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "doc.text")
                .font(.system(size: size * 0.48))
                .foregroundStyle(.primary.opacity(0.7))
                .frame(width: size, height: size)
                .background(Color.gray.opacity(0.22), in: .rect(cornerRadius: size * 0.27))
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
