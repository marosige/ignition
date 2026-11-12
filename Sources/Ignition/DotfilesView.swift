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
            ProfileTargetPicker(count: { Dotfiles.scan(profiles: [$0], copyFiles: []).count }).profilePickerRow()
            Section {
                if entries.isEmpty {
                    EmptyRow(symbol: "doc.text", title: "No dotfiles tracked in this profile yet",
                             hint: "Pick one from the suggestions below, or track any file in your home folder.")
                }
                ForEach(entries) { entry in
                    HStack(spacing: 10) {
                        // Only a file that needs attention gets a mark; linked or copied is the normal case. The column
                        // exists only while some file needs it, so a clean list starts at the left edge.
                        if entries.contains(where: { $0.state != .linked && $0.state != .copied }) {
                            Group {
                                if entry.state == .linked || entry.state == .copied { Color.clear }
                                else { Image(systemName: icon(entry.state)).foregroundStyle(color(entry.state)).help(label(entry)) }
                            }
                            .frame(width: 18)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("~/" + entry.relativePath).font(.body.monospaced())
                            Text("\(entry.profile.capitalized) · \(label(entry))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if entry.state != .linked && entry.state != .copied {
                            Button("Link") { run { try Dotfiles.apply(entry, log: { _ in }) } }.buttonStyle(.glass)
                        }
                        placementMenu(entry)
                        ProfileMoveMenu(from: entry.profile) { target in
                            run {
                                try Dotfiles.move(entry, to: target)
                                state.setCopy(entry.relativePath, copy: entry.copy, in: target)
                            }
                        }
                        Button { NSWorkspace.shared.open(entry.source) } label: { Image(systemName: "square.and.pencil") }
                            .buttonStyle(.borderless).help("Open in your editor")
                        Button { NSWorkspace.shared.activateFileViewerSelecting([entry.source]) } label: { Image(systemName: "folder") }
                            .buttonStyle(.borderless).help("Show in Finder")
                        Button(role: .destructive) {
                            run {
                                try Dotfiles.remove(entry)
                                state.setCopy(entry.relativePath, copy: false, in: entry.profile)
                            }
                        } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help("Stop tracking")
                    }
                    .cardRow()
                }
            } header: {
                Text("Tracked files").listTitle()
            } footer: {
                Text("Files live in the config repo and are symlinked into your home folder, so editing ~/.zshrc edits the repo. Some apps ignore symlinks (keyboard layouts, for example) – set those to Copy. Don’t track secrets – the repo is only as private as your GitHub account.")
                    .listCaption()
            }
            if !suggestions.isEmpty {
                Section {
                    ForEach(suggestions, id: \.self) { rel in
                        HStack(spacing: 10) {
                            Text("~/" + rel).font(.body.monospaced())
                            Spacer()
                            Button { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/" + rel)) } label: {
                                Image(systemName: "square.and.pencil")
                            }
                            .buttonStyle(.borderless).help("Open in your editor to see what it is")
                            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: NSHomeDirectory() + "/" + rel)]) } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(.borderless).help("Show in Finder")
                            Button("Track") { track(URL(fileURLWithPath: NSHomeDirectory() + "/" + rel)) }.buttonStyle(.glass)
                        }
                        .cardRow()
                    }
                } header: {
                    Text("Found on this Mac").listTitle()
                }
            }
            if let message { Section { Text(message).foregroundStyle(.secondary).cardRow() } }
        }
        .cardList()
        .navigationTitle("Dotfiles")
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    let panel = NSOpenPanel()
                    panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
                    panel.canChooseFiles = true
                    panel.canChooseDirectories = true
                    panel.showsHiddenFiles = true
                    if panel.runModal() == .OK, let url = panel.url { track(url) }
                } label: { Label("Track a File or Folder", systemImage: "plus") }
                .help("Track a file or folder from your home folder")
            }
        } }
        .onAppear {
            // Open on the profile this Mac follows that has tracked files: its main profile, else the one it builds on.
            if let current = state.layers.last(where: { !Dotfiles.scan(profiles: [$0], copyFiles: []).isEmpty }),
               current != state.device.editingProfile { state.device.editingProfile = current }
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
        let tracked = Dotfiles.scan(profiles: followed, copyFiles: []).map(\.relativePath)
        suggestions = Dotfiles.suggestions(tracked: Set(tracked))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private func run(_ body: () throws -> Void) {
        do { try body() } catch { state.errorMessage = error.localizedDescription }
        reload()
        state.refreshChanges()
        // Dotfiles live outside the profile data, so the Apply pill would not notice them on its own:
        // look at what this Mac still needs again.
        Task { if state.applyConfigured { _ = await state.computeApplyPlan() } }
    }

    private func track(_ url: URL) {
        run {
            let rels = try Dotfiles.adopt(url, into: state.device.editingProfile, copy: !state.editingIsActive)
            message = "Tracking \(rels.count) file\(rels.count == 1 ? "" : "s") in \(state.device.editingProfile.capitalized)."
        }
    }

    /// Whether the file is linked or copied into the home folder.
    private func placementMenu(_ entry: DotfileEntry) -> some View {
        Menu {
            Picker("In your home folder", selection: Binding(
                get: { entry.copy },
                set: { copy in
                    state.setCopy(entry.relativePath, copy: copy, in: entry.profile)
                    reload()
                })) {
                Label("Link to the repo", systemImage: "link").tag(false)
                Label("Copy", systemImage: "doc.on.doc").tag(true)
            }
        } label: {
            Image(systemName: entry.copy ? "doc.on.doc" : "link")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(entry.copy ? "Copied into your home folder – click to change" : "Linked to the repo – click to change")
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
