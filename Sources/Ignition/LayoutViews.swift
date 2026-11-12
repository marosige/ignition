import SwiftUI
import AppKit
import IgnitionCore

// MARK: - App scanning

struct InstalledApp: Identifiable, Hashable {
    let path: String
    var id: String { path }
    var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    static func scan() -> [InstalledApp] {
        let roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                     "/Applications/Utilities", expandTilde("~/Applications")]
        var apps: [InstalledApp] = []
        for root in roots {
            let items = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
            apps += items.filter { $0.hasSuffix(".app") }.map { InstalledApp(path: root + "/" + $0) }
        }
        return apps.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }
}

struct AppIcon: View {
    let path: String
    var size: CGFloat = 28
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable().frame(width: size, height: size)
    }
}

struct AppPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var apps = InstalledApp.scan()
    let onPick: (InstalledApp) -> Void

    var filtered: [InstalledApp] {
        query.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Choose an app").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.glass)
            }
            .padding()
            TextField("Search", text: $query).textFieldStyle(.roundedBorder).padding(.horizontal)
            List(filtered) { app in
                Button {
                    onPick(app)
                } label: {
                    HStack { AppIcon(path: app.path); Text(app.name); Spacer(); Image(systemName: "plus.circle") }
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 420, height: 520)
    }
}

// MARK: - Dock

struct DockEditorView: View {
    @EnvironmentObject var state: AppState
    @State private var showPicker = false
    @State private var result: String?
    @State private var applying = false
    @State private var confirmImport = false
    @State private var confirmApply = false
    @AppStorage("confirmedDockImport") private var importConfirmed = false
    @AppStorage("confirmedDockApply") private var applyConfirmed = false

    private var items: [DockItem] { state.editing.dock ?? [] }

    var body: some View {
        Form {
            Section { ProfileTargetPicker() }
            Section {
                fixedRow(name: "Finder", note: "always first") {
                    AppIcon(path: "/System/Library/CoreServices/Finder.app")
                }
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        switch item.kind {
                        case .spacer:
                            Image(systemName: "rectangle.split.2x1").frame(width: 28)
                            Text("Small spacer").foregroundStyle(.secondary)
                        case .largeSpacer:
                            Image(systemName: "rectangle.split.3x1").frame(width: 28)
                            Text("Large spacer").foregroundStyle(.secondary)
                        case .app:
                            AppIcon(path: item.path ?? "")
                            VStack(alignment: .leading) {
                                Text(item.title)
                                if !FileManager.default.fileExists(atPath: item.path ?? "") {
                                    Text("Not installed on this Mac").font(.caption).foregroundStyle(.orange)
                                }
                            }
                        case .folder:
                            Image(systemName: "folder.fill").foregroundStyle(.blue).frame(width: 28)
                            Text(item.title)
                            folderOptions(item)
                        }
                        Spacer()
                        Button {
                            update { $0.removeAll { $0.id == item.id } }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Remove from the Dock layout")
                    }
                }
                .onMove { from, to in update { $0.move(fromOffsets: from, toOffset: to) } }
                .onDelete { offsets in update { $0.remove(atOffsets: offsets) } }
                fixedRow(name: "Trash", note: "always last") {
                    Image(systemName: "trash.fill").font(.title3).foregroundStyle(.secondary).frame(width: 28, height: 28)
                }
            } header: {
                Text("Pinned items, left to right")
            } footer: {
                Text("Drag to reorder. Layout is stored in the “\(state.device.editingProfile.capitalized)” profile; a profile without a Dock layout leaves the Dock of lower layers untouched.")
            }
            if let result { Section { Text(result).font(.callout) } }
        }
        .formStyle(.grouped)
        .navigationTitle("Dock Layout")
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("App…") { showPicker = true }
                    Button("Small spacer") { update { $0.append(DockItem(kind: .spacer)) } }
                    Button("Large spacer") { update { $0.append(DockItem(kind: .largeSpacer)) } }
                    Button("Folder…") { pickFolder() }
                } label: { Label("Add", systemImage: "plus") }
                .labelStyle(.titleAndIcon)
                .menuIndicator(.hidden)
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                Button {
                    if importConfirmed { importDock() } else { confirmImport = true }
                } label: {
                    Label("Import from this Mac", systemImage: "square.and.arrow.down")
                }
                .labelStyle(.titleAndIcon)
                .help("Replace this layout with the Dock as it is on this Mac right now")
                Button {
                    if applyConfirmed { applyDock() } else { confirmApply = true }
                } label: { Label("Apply to Dock", systemImage: "play.fill") }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.glassProminent)
                .help("Rearrange this Mac's Dock to match this layout")
                .disabled(applying)
            }
        }
        .confirmationDialog("Replace this layout with your current Dock?", isPresented: $confirmImport, titleVisibility: .visible) {
            Button("Import", role: .destructive) { importConfirmed = true; importDock() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This reads the Dock as it is on this Mac and overwrites the layout listed here. Your Dock itself is not changed.")
        }
        .confirmationDialog("Rearrange your Dock to match this layout?", isPresented: $confirmApply, titleVisibility: .visible) {
            Button("Apply to Dock") { applyConfirmed = true; applyDock() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This changes the real Dock on this Mac to match the list here. It does not change the list. You are only asked this once.")
        }
        .sheet(isPresented: $showPicker) {
            AppPickerSheet { app in update { $0.append(DockItem(kind: .app, path: app.path)) } }
        }
    }

    /// How the folder opens: stack or folder, the view, and the sort order.
    private func importDock() { update { $0 = Setup.currentDock() } }

    private func applyDock() {
        let dock = state.effective.dock ?? []
        applying = true
        Task {
            let ok = await Task.detached { Setup.applyDock(dock, log: { _ in }) }.value
            result = ok ? "Dock updated." : "Some Dock items could not be applied (is dockutil installed?)."
            applying = false
        }
    }

    private func folderOptions(_ item: DockItem) -> some View {
        Menu {
            Picker("Display as", selection: Binding(
                get: { item.folderDisplay },
                set: { value in updateItem(item.id) { $0.display = value } })) {
                ForEach(DockFolderDisplay.allCases) { Text($0.label).tag($0) }
            }
            Picker("View content as", selection: Binding(
                get: { item.folderView },
                set: { value in updateItem(item.id) { $0.view = value } })) {
                ForEach(DockFolderView.allCases) { Text($0.label).tag($0) }
            }
            Picker("Sort by", selection: Binding(
                get: { item.folderSort },
                set: { value in updateItem(item.id) { $0.sort = value } })) {
                ForEach(DockFolderSort.allCases) { Text($0.label).tag($0) }
            }
        } label: {
            Text("\(item.folderDisplay.label) · \(item.folderView.label) · \(item.folderSort.label)")
                .font(.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("How this folder opens in the Dock")
    }

    private func updateItem(_ id: UUID, _ change: @escaping (inout DockItem) -> Void) {
        update { list in
            if let index = list.firstIndex(where: { $0.id == id }) { change(&list[index]) }
        }
    }

    /// Items macOS always keeps in place: shown, but not editable.
    private func fixedRow<Icon: View>(name: String, note: String, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.caption).foregroundStyle(.tertiary).frame(width: 16)
            icon()
            Text(name)
            Text(note).font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .opacity(0.65)
        .moveDisabled(true)
        .deleteDisabled(true)
    }

    private func update(_ change: (inout [DockItem]) -> Void) {
        var p = state.editing
        var list = p.dock ?? []
        change(&list)
        p.dock = list
        state.editing = p
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url {
            update { $0.append(DockItem(kind: .folder, path: collapseTilde(url.path))) }
        }
    }
}

// MARK: - Login apps

struct LoginAppsView: View {
    @EnvironmentObject var state: AppState
    @State private var showPicker = false
    @State private var result: String?
    @State private var applying = false

    var body: some View {
        Form {
            Section { ProfileTargetPicker() }
            Section {
                ForEach(state.editing.startup.apps, id: \.self) { name in
                    HStack {
                        if let path = AppIconIndex.path(for: [name]) { AppIcon(path: path) }
                        Text(name)
                        Spacer()
                        moveMenu(for: name)
                        Button(role: .destructive) { update { $0.startup.apps.removeAll { $0 == name } } } label: {
                            Image(systemName: "minus.circle")
                        }.buttonStyle(.borderless)
                    }
                    .contextMenu { moveMenu(for: name) }
                }
                Button("Add App…") { showPicker = true }
            } header: { Text("Open at login") }
            Section {
                Toggle("Close Finder windows after login", isOn: Binding(
                    get: { state.editing.startup.closeFinderWindows },
                    set: { v in update { $0.startup.closeFinderWindows = v } }))
            }
            Section {
                Button("Apply now") {
                    let startup = state.effective.startup
                    applying = true
                    Task {
                        let ok = await Task.detached { Setup.applyStartup(startup, log: { _ in }) }.value
                        result = ok ? "Login apps updated." : "Could not load the launch agent."
                        applying = false
                    }
                }
                .disabled(applying)
                if let result { Text(result).foregroundStyle(.secondary) }
            } footer: {
                Text("Ignition installs one launch agent that opens these apps in order a few seconds after login.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Login Apps")
        .sheet(isPresented: $showPicker) {
            AppPickerSheet { app in update { if !$0.startup.apps.contains(app.name) { $0.startup.apps.append(app.name) } } }
        }
    }

    private func update(_ change: (inout Profile) -> Void) {
        var p = state.editing
        change(&p)
        state.editing = p
    }

    /// Moves an app to another profile (it leaves this one and joins the other).
    @ViewBuilder
    private func moveMenu(for name: String) -> some View {
        let others = state.profileNames.filter { $0 != state.device.editingProfile }
        if !others.isEmpty {
            Menu {
                ForEach(others, id: \.self) { target in
                    Button {
                        move(name, to: target)
                    } label: {
                        Label(target.capitalized, systemImage: state.icon(of: target) ?? "square.stack.3d.up")
                    }
                }
            } label: {
                Label("Move to profile", systemImage: "arrow.left.arrow.right")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Move to another profile")
        }
    }

    private func move(_ name: String, to target: String) {
        guard var destination = state.profiles[target] else { return }
        if !destination.startup.apps.contains(name) { destination.startup.apps.append(name) }
        state.profiles[target] = destination
        state.persist(target)
        update { $0.startup.apps.removeAll { $0 == name } }
    }
}

// MARK: - Finder sidebar

struct FinderSidebarView: View {
    @EnvironmentObject var state: AppState
    @State private var result: String?
    @State private var applying = false

    private var items: [SidebarItem] { state.editing.finderSidebar ?? [] }

    var body: some View {
        Form {
            Section { ProfileTargetPicker() }
            Section {
                ForEach(items) { item in
                    HStack {
                        Image(systemName: "folder").foregroundStyle(.blue)
                        Text(item.name)
                        Spacer()
                        Text(item.path).font(.caption).foregroundStyle(.secondary)
                        Button {
                            update { $0.removeAll { $0.id == item.id } }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Remove from the sidebar")
                    }
                }
                .onMove { from, to in update { $0.move(fromOffsets: from, toOffset: to) } }
                .onDelete { offsets in update { $0.remove(atOffsets: offsets) } }
                if items.isEmpty {
                    Text("No favorites in this profile yet.").foregroundStyle(.secondary)
                }
            } footer: {
                Text("Favorites shown in the Finder sidebar. Requires the mysides tool, which Ignition installs with your packages.")
            }
            if let result { Section { Text(result) } }
        }
        .formStyle(.grouped)
        .navigationTitle("Finder Sidebar")
        .toolbar {
            ToolbarItem {
                Button {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    if panel.runModal() == .OK, let url = panel.url {
                        update { $0.append(SidebarItem(name: url.lastPathComponent, path: collapseTilde(url.path))) }
                    }
                } label: { Label("Add Folder", systemImage: "plus") }
                .labelStyle(.titleAndIcon)
            }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Button {
                    let sidebar = state.effective.finderSidebar ?? []
                    applying = true
                    Task {
                        let ok = await Task.detached { Setup.applySidebar(sidebar, log: { _ in }) }.value
                        result = ok ? "Sidebar updated." : "Could not update the sidebar (is mysides installed?)."
                        applying = false
                    }
                } label: { Label("Apply to Sidebar", systemImage: "play.fill") }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.glassProminent)
                .help("Rearrange the Finder sidebar to match this list")
                .disabled(applying)
            }
        }
    }

    private func update(_ change: (inout [SidebarItem]) -> Void) {
        var p = state.editing
        var list = p.finderSidebar ?? []
        change(&list)
        p.finderSidebar = list
        state.editing = p
    }
}

// MARK: - Directories

struct DirectoriesView: View {
    @EnvironmentObject var state: AppState
    @State private var newPath = ""
    @State private var newComment = ""

    var body: some View {
        Form {
            Section { ProfileTargetPicker() }
            Section {
                ForEach(state.editing.directories) { dir in
                    LabeledContent {
                        HStack {
                            if FileManager.default.fileExists(atPath: expandTilde(dir.path)) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            }
                            Button(role: .destructive) {
                                var p = state.editing
                                p.directories.removeAll { $0.id == dir.id }
                                state.editing = p
                            } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(dir.path).font(.body.monospaced())
                            if let c = dir.comment, !c.isEmpty { Text(c).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                if state.editing.directories.isEmpty {
                    Text("No folders in this profile yet.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Folder structure")
            } footer: {
                Text("Apply creates these folders on every Mac that follows this profile, if they do not exist yet. Existing folders are left alone.")
            }
            Section("Add a folder") {
                HStack(spacing: 8) {
                    TextField("", text: $newPath, prompt: Text("~/workspace/work"))
                        .font(.body.monospaced())
                        .onSubmit(addFolder)
                    Button("Choose…", action: chooseFolder).buttonStyle(.glass)
                    Button("Add", action: addFolder)
                        .buttonStyle(.glassProminent)
                        .disabled(newPath.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !newPath.trimmingCharacters(in: .whitespaces).isEmpty {
                    TextField("", text: $newComment, prompt: Text("Note, what is it for (optional)"))
                        .onSubmit(addFolder)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Folder Structure")
        .toolbar {
            ToolbarItem {
                Button(action: chooseAndAddFolder) { Label("Add Folder…", systemImage: "plus") }
                    .labelStyle(.titleAndIcon)
            }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Button {
                    _ = Setup.createDirectories(state.effective.directories, log: { _ in })
                    state.objectWillChange.send()
                } label: { Label("Create Folders", systemImage: "play.fill") }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.glassProminent)
                .help("Create the folders above that do not exist on this Mac yet")
            }
        }
    }

    private func addFolder() {
        let path = newPath.trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { return }
        var p = state.editing
        if !p.directories.contains(where: { $0.path == path }) {
            p.directories.append(DirectorySpec(path: path, comment: newComment.isEmpty ? nil : newComment))
            state.editing = p
        }
        newPath = ""; newComment = ""
    }

    private func chooseAndAddFolder() {
        newPath = ""
        chooseFolder()
        addFolder()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { newPath = collapseTilde(url.path) }
    }
}
