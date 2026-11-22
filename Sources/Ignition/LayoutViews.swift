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

// MARK: - Shared list look

extension View {
    /// A rounded card row for the Dock and Finder lists: roomy, no separator lines.
    func cardRow() -> some View {
        self
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(minHeight: 40)
            .listRowInsets(EdgeInsets(top: 3, leading: 0, bottom: 3, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .padding(.vertical, 1)
            )
    }

    /// The list container: no system separators, side padding like the Form screens.
    func cardList() -> some View {
        self
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .safeAreaPadding(.horizontal, 24)
            .safeAreaPadding(.vertical, 10)
    }
}

/// The call-to-action look (accent fill) for a toolbar button, only while `on`.
struct ProminentWhen: ViewModifier {
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if on { content.buttonStyle(.borderedProminent) } else { content }
    }
}

/// A notice at the top of a layout page whose part is not saved yet, with the button that saves this Mac's version.
struct SaveFromMacRow: View {
    let title: String
    let detail: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle.fill").font(.title3).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(button, action: action).buttonStyle(.glassProminent)
        }
        .padding(.vertical, 6)
        .cardRow()
    }
}

/// A note in a bordered box with an info icon: the one look for explanations, in lists and forms alike.
struct InfoBox: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
    }
}

/// What a page is for, in one or two sentences, as its first row: the same place and look on every page,
/// instead of notes scattered in headers and footers.
struct PageIntro: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        InfoBox(text)
            .padding(.bottom, 4)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// The standard empty state inside a card list.
struct EmptyRow: View {
    let symbol: String
    let title: String
    var hint: String?

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tertiary)
            Text(title).font(.headline)
            if let hint {
                Text(hint).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}

extension View {
    /// Section title on a card list.
    func listTitle() -> some View { self.font(.headline).foregroundStyle(.primary).padding(.top, 6) }
    /// Explanation under a card list section.
    func listCaption() -> some View { self.font(.caption).foregroundStyle(.secondary).padding(.top, 6) }
    /// The "Edit for" row at the top of the profile pages.
    func profilePickerRow() -> some View { self.listRowSeparator(.hidden).listRowBackground(Color.clear) }
}

/// Copies one layout part from another profile that has it.
struct CopyFromProfileMenu: View {
    @EnvironmentObject var state: AppState
    /// Profiles that have something to copy, with a short description.
    let sources: [(name: String, summary: String)]
    let onCopy: (String) -> Void

    var body: some View {
        // Only when there is something to copy.
        if !state.simpleMode, !sources.isEmpty { menu }
    }

    /// A button like the others in the toolbar, that opens the list of profiles.
    private var menu: some View {
        Button {
            AddButton.popUp(sources.map { source in
                .init(title: "\(source.name.capitalized) · \(source.summary)", symbol: state.icon(of: source.name) ?? "square.stack.3d.up") {
                    onCopy(source.name)
                }
            })
        } label: { Label("Copy from…", systemImage: "doc.on.doc") }
        .labelStyle(.titleAndIcon)
        .help("Replace this with what another profile has")
    }
}

// MARK: - Dock

struct DockEditorView: View {
    @EnvironmentObject var state: AppState
    @State private var showPicker = false
    @State private var confirmImport = false
    @AppStorage("confirmedDockImport") private var importConfirmed = false

    private var items: [DockItem] { state.editing.dock ?? [] }
    /// Apps and spacers live on the left of the Dock's divider, folders on the right.
    private var apps: [DockItem] { items.filter { $0.kind != .folder } }
    private var folders: [DockItem] { items.filter { $0.kind == .folder } }

    /// "Show suggested and recent apps in Dock": what this Mac's plan says, else what it has now.
    private var recentsOn: Bool {
        if case .bool(let on)? = state.effective.preferences["dock.show-recents"] { return on }
        if let def = PreferenceCatalog.byID["dock.show-recents"], case .bool(let on)? = state.liveValue(def) { return on }
        return true
    }

    private var dividerMark: some View {
        Capsule().fill(Color.secondary).frame(width: 2, height: 22).frame(width: 26)
    }

    private func itemRow(_ item: DockItem, group: [DockItem]) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
            switch item.kind {
            case .spacer:
                Image(systemName: "rectangle.split.2x1").frame(width: 26)
                Text("Small spacer").foregroundStyle(.secondary)
            case .largeSpacer:
                Image(systemName: "rectangle.split.3x1").frame(width: 26)
                Text("Large spacer").foregroundStyle(.secondary)
            case .app:
                let path = expandTilde(item.path ?? "")
                let exists = FileManager.default.fileExists(atPath: path)
                if exists { AppIcon(path: path, size: 26) } else { MissingAppIcon() }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                    if !exists {
                        Text("Not installed on this Mac").font(.caption).foregroundStyle(.orange)
                    }
                }
            case .folder:
                Image(systemName: "folder.fill").foregroundStyle(.blue).frame(width: 26)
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
        .cardRow()
        .contextMenu {
            Button("Move Up") { move(item, in: group, by: -1) }.disabled(group.first?.id == item.id)
            Button("Move Down") { move(item, in: group, by: 1) }.disabled(group.last?.id == item.id)
        }
    }

    var body: some View {
        List {
            PageIntro("The apps and folders in your Dock, left to right. Apply arranges the Dock this way. Drag to reorder.")
            Section {
                fixedRow(name: "Finder", note: "always first") {
                    AppIcon(path: "/System/Library/CoreServices/Finder.app", size: 26)
                }
                ForEach(apps) { item in itemRow(item, group: apps) }
                    .onMove { from, to in
                        var moved = apps
                        moved.move(fromOffsets: from, toOffset: to)
                        update { $0 = moved + folders }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { apps[$0].id }
                        update { $0.removeAll { ids.contains($0.id) } }
                    }
                fixedRow(name: "Open apps", note: "apps that are running but not pinned appear here") {
                    Image(systemName: "app.dashed").foregroundStyle(.secondary).frame(width: 26, height: 26)
                }
                fixedRow(name: "Divider", note: "pinned apps on the left, folders on the right") { dividerMark }
                if recentsOn {
                    fixedRow(name: "Recent apps", note: "macOS adds up to 3 suggested apps here (switch it off in the Dock settings)") {
                        Image(systemName: "clock").foregroundStyle(.secondary).frame(width: 26, height: 26)
                    }
                    fixedRow(name: "Divider", note: "") { dividerMark }
                }
                ForEach(folders) { item in itemRow(item, group: folders) }
                    .onMove { from, to in
                        var moved = folders
                        moved.move(fromOffsets: from, toOffset: to)
                        update { $0 = apps + moved }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { folders[$0].id }
                        update { $0.removeAll { ids.contains($0.id) } }
                    }
                fixedRow(name: "Trash", note: "always last") {
                    Image(systemName: "trash.fill").foregroundStyle(.secondary).frame(width: 26, height: 26)
                }
            }
        }
        .cardList()
        .profileBar(count: { name in (state.profiles[name]?.dock ?? []).filter { $0.kind == .app || $0.kind == .folder }.count })
        .navigationTitle("Dock Layout")
        // Open on the layout this Mac actually uses: the last switched-on profile that has one.
        .onAppear {
            if let current = state.layers.last(where: { !(state.profiles[$0]?.dock ?? []).isEmpty }),
               current != state.device.editingProfile { state.device.editingProfile = current }
        }
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                AddButton(help: "Add an app, a folder or a spacer", choices: [
                    .init(title: "App…", symbol: "app") { showPicker = true },
                    .init(title: "Folder…", symbol: "folder") { pickFolder() },
                    .init(title: "Small Spacer", symbol: "rectangle.split.2x1") { update { $0.append(DockItem(kind: .spacer)) } },
                    .init(title: "Large Spacer", symbol: "rectangle.split.3x1") { update { $0.append(DockItem(kind: .largeSpacer)) } },
                ])
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItemGroup(placement: .primaryAction) {
                let unsaved = items.isEmpty
                Button {
                    // An empty list has nothing to overwrite, so no question.
                    if unsaved || importConfirmed { importDock() } else { confirmImport = true }
                } label: {
                    Label("Load from This Mac", systemImage: "square.and.arrow.down")
                }
                .labelStyle(.titleAndIcon)
                .modifier(ProminentWhen(on: unsaved))
                .help("Replace this layout with the Dock as it is on this Mac right now")
            }
            if state.profileNames.contains(where: { $0 != state.device.editingProfile && !(state.profiles[$0]?.dock ?? []).isEmpty }) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    CopyFromProfileMenu(sources: state.profileNames
                        .filter { $0 != state.device.editingProfile && !(state.profiles[$0]?.dock ?? []).isEmpty }
                        .map { (name: $0, summary: "\(state.profiles[$0]?.dock?.count ?? 0) items") }) { name in
                            let copied = (state.profiles[name]?.dock ?? []).map { item -> DockItem in var c = item; c.id = UUID(); return c }
                            update { $0 = copied }
                        }
                }
            }
        } }
        .confirmationDialog("Replace this layout with this Mac's Dock?", isPresented: $confirmImport, titleVisibility: .visible) {
            Button("Load", role: .destructive) { importConfirmed = true; importDock() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The list here is replaced with this Mac's Dock. The Dock itself doesn't change.")
        }
        .sheet(isPresented: $showPicker) {
            AppPickerSheet { app in update { $0.append(DockItem(kind: .app, path: collapseTilde(app.path))) } }
        }
    }

    private func importDock() { update { $0 = Setup.currentDock() } }

    /// How the folder opens: stack or folder, the view, and the sort order.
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
        .deleteDisabled(true)
        .cardRow()
    }

    private func move(_ item: DockItem, in group: [DockItem], by delta: Int) {
        guard let i = group.firstIndex(where: { $0.id == item.id }), group.indices.contains(i + delta) else { return }
        var moved = group
        moved.swapAt(i, i + delta)
        update { $0 = item.kind == .folder ? apps + moved : moved + folders }
    }

    private func update(_ change: (inout [DockItem]) -> Void) {
        var p = state.editing
        var list = p.dock ?? []
        change(&list)
        // Folders always sit after the divider, after every app and spacer.
        list = list.filter { $0.kind != .folder } + list.filter { $0.kind == .folder }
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
    @State private var loading = false

    private var apps: [String] {
        (state.editing.startup.apps).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var body: some View {
        List {
            PageIntro("Apps that open when you log in. Apply adds them to Login Items in System Settings.")
            Section {
                ForEach(apps, id: \.self) { name in row(name) }
                if apps.isEmpty { EmptyRow(symbol: "power", title: "No login apps saved yet") }
            } header: {
                Text("Open at login").listTitle()
            }
            Section {
                optionRow("Remove other login items", "Apply removes the login items on this Mac that are not in this list.",
                          symbol: "minus.circle", isOn: Binding(
                    get: { state.editing.startup.removeOthers },
                    set: { on in update { $0.startup.removeOthers = on } }))
                optionRow("Close Finder windows after login", "Finder opens a window at login; this closes it again.",
                          symbol: "macwindow", isOn: Binding(
                    get: { state.editing.startup.closeFinderWindows },
                    set: { on in update { $0.startup.closeFinderWindows = on } }))
            } header: {
                Text("Options").listTitle()
            }
        }
        .cardList()
        .profileBar(count: { name in state.profiles[name]?.startup.apps.count ?? 0 })
        .navigationTitle("Login Apps")
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                AddButton(help: "Add an app") { showPicker = true }
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await loadFromMac() } } label: {
                    if loading { ProgressView().controlSize(.small) }
                    else { Label("Load from This Mac", systemImage: "square.and.arrow.down") }
                }
                .labelStyle(.titleAndIcon)
                .modifier(ProminentWhen(on: apps.isEmpty))
                .help("Add the apps System Settings opens at login on this Mac")
            }
        } }
        .sheet(isPresented: $showPicker) {
            AppPickerSheet { app in
                update { p in
                    if !p.startup.apps.contains(where: { $0.caseInsensitiveCompare(app.name) == .orderedSame }) { p.startup.apps.append(app.name) }
                }
            }
        }
    }

    private func optionRow(_ title: String, _ detail: String, symbol: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch)
        }
        .padding(.vertical, 4)
        .cardRow()
    }

    private func row(_ name: String) -> some View {
        HStack(spacing: 12) {
            let path = AppIconIndex.path(for: [name])
            if let path { AppIcon(path: path, size: 26) } else { MissingAppIcon() }
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                if path == nil { Text("Not installed on this Mac").font(.caption).foregroundStyle(.orange) }
            }
            Spacer()
            Button { update { $0.startup.apps.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame } } } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Stop opening it at login")
        }
        .cardRow()
    }

    private func loadFromMac() async {
        loading = true
        let found = await Task.detached { Setup.systemLoginItems() }.value
        loading = false
        guard let items = found else {
            state.errorMessage = "To read the login items, allow Ignition to control System Events in Privacy & Security › Automation."
            return
        }
        update { p in
            for name in items where !p.startup.apps.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { p.startup.apps.append(name) }
        }
    }

    private func update(_ change: (inout Profile) -> Void) {
        var p = state.editing
        change(&p)
        state.editing = p
    }
}

// MARK: - Finder sidebar

struct FinderSidebarView: View {
    @EnvironmentObject var state: AppState

    private var items: [SidebarItem] { state.editing.finderSidebar ?? [] }

    var body: some View {
        List {
            PageIntro("The folders in the Finder sidebar, top to bottom. Apply sets them up this way. Drag to reorder.")
            Section {
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Image(systemName: "folder.fill").font(.title3).foregroundStyle(.blue).frame(width: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name)
                            Text(item.path).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ProfileMoveMenu(from: state.device.editingProfile) { target in moveFavorite(item, to: target) }
                        Button {
                            update { $0.removeAll { $0.id == item.id } }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Remove from the favorites")
                    }
                    .cardRow()
                    .contextMenu {
                        Button("Move Up") { move(item, by: -1) }.disabled(items.first?.id == item.id)
                        Button("Move Down") { move(item, by: 1) }.disabled(items.last?.id == item.id)
                    }
                }
                .onMove { from, to in update { $0.move(fromOffsets: from, toOffset: to) } }
                .onDelete { offsets in update { $0.remove(atOffsets: offsets) } }
                if items.isEmpty {
                    EmptyRow(symbol: "sidebar.left", title: "No favorites saved yet",
                             hint: "Load them from this Mac, or add folders one by one.")
                }
            }
        }
        .cardList()
        .profileBar(count: { name in state.profiles[name]?.finderSidebar?.count ?? 0 })
        .navigationTitle("Finder Favorites")
        .onAppear {
            if let current = state.layers.last(where: { !(state.profiles[$0]?.finderSidebar ?? []).isEmpty }),
               current != state.device.editingProfile { state.device.editingProfile = current }
        }
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                AddButton(help: "Add a folder") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    if panel.runModal() == .OK, let url = panel.url {
                        update { $0.append(SidebarItem(name: url.lastPathComponent, path: collapseTilde(url.path))) }
                    }
                }
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                let unsaved = (state.editing.finderSidebar ?? []).isEmpty
                Button {
                    if let current = Setup.currentSidebar() { update { $0 = current } }
                    else { state.errorMessage = "Install the mysides tool first (it is in the Software list)." }
                } label: { Label("Load from This Mac", systemImage: "square.and.arrow.down") }
                .labelStyle(.titleAndIcon)
                .modifier(ProminentWhen(on: unsaved))
                .help("Replace this list with the Finder favorites as they are on this Mac right now")
            }
            if state.profileNames.contains(where: { $0 != state.device.editingProfile && !(state.profiles[$0]?.finderSidebar ?? []).isEmpty }) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    CopyFromProfileMenu(sources: state.profileNames
                        .filter { $0 != state.device.editingProfile && !(state.profiles[$0]?.finderSidebar ?? []).isEmpty }
                        .map { (name: $0, summary: "\(state.profiles[$0]?.finderSidebar?.count ?? 0) folders") }) { name in
                            let copied = (state.profiles[name]?.finderSidebar ?? []).map { item -> SidebarItem in var c = item; c.id = UUID(); return c }
                            update { $0 = copied }
                        }
                }
            }
        } }
    }

    private func moveFavorite(_ item: SidebarItem, to target: String) {
        guard var destination = state.profiles[target] else { return }
        var list = destination.finderSidebar ?? []
        if !list.contains(where: { $0.path == item.path }) { list.append(item) }
        destination.finderSidebar = list
        state.profiles[target] = destination
        state.persist(target)
        update { $0.removeAll { $0.id == item.id } }
    }

    private func move(_ item: SidebarItem, by delta: Int) {
        update { list in
            guard let i = list.firstIndex(where: { $0.id == item.id }), list.indices.contains(i + delta) else { return }
            list.swapAt(i, i + delta)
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
    /// A new folder row is open for typing a path.
    @State private var adding = false
    /// The existing folder whose path is being edited.
    @State private var editingID: UUID?
    @State private var draft = ""
    @State private var draftComment = ""
    /// The path typed into the always-open row at the top of the list.
    @State private var newPath = ""
    /// A renamed folder that has sub-folders listed: waiting for the answer whether they follow.
    @State private var pendingRename: PendingRename?

    struct PendingRename: Identifiable {
        let id: UUID
        let old: String
        let new: String
        let children: Int
    }

    /// Alphabetical, so the list is easy to scan.
    private var sorted: [DirectorySpec] {
        state.editing.directories.sorted { $0.path.localizedCaseInsensitiveCompare($1.path) == .orderedAscending }
    }

    var body: some View {
        List {
            PageIntro("Folders Apply creates when they are missing. Existing folders and their contents are left alone.")
            Section {
                newRow
                ForEach(sorted) { dir in
                    if editingID == dir.id { editRow(id: dir.id) } else { row(dir) }
                }
            } header: {
                Text("Folders").listTitle()
            }
        }
        .cardList()
        .profileBar(count: { name in state.profiles[name]?.directories.count ?? 0 })
        .navigationTitle("Folder Structure")
        // Open on the profile this Mac follows that actually has folders: its main profile, else the one it builds on.
        .onAppear {
            if let current = state.layers.last(where: { !(state.profiles[$0]?.directories ?? []).isEmpty }),
               current != state.device.editingProfile { state.device.editingProfile = current }
        }
        .confirmationDialog(
            "Rename inside the other paths too?",
            isPresented: Binding(get: { pendingRename != nil }, set: { if !$0 { pendingRename = nil } }),
            presenting: pendingRename
        ) { rename in
            Button("Rename \(rename.children) other folder\(rename.children == 1 ? "" : "s") too") { applyRename(rename, children: true) }
            Button("Only This Folder") { applyRename(rename, children: false) }
            Button("Cancel", role: .cancel) {}
        } message: { rename in
            Text("\(rename.children) other folder\(rename.children == 1 ? " is" : "s are") inside “\(rename.old)”. Change that part to “\(rename.new)” as well?")
        }
    }

    // MARK: Rows

    /// The empty row at the top: type a path and press Return, or choose a folder with the button.
    private var newRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill").foregroundStyle(.secondary)
            LeftTextField(text: $newPath, prompt: "~/workspace/work", onSubmit: { addTyped() })
                .frame(height: 20)
            Button { browse() } label: { Label("Choose Folder…", systemImage: "folder") }
                .buttonStyle(.borderless)
                .help("Pick a folder that exists on this Mac")
        }
        .cardRow()
    }

    private func addTyped() {
        let path = newPath.trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { return }
        var p = state.editing
        if !p.directories.contains(where: { $0.path == path }) {
            p.directories.append(DirectorySpec(path: path, comment: nil))
            state.editing = p
        }
        newPath = ""
    }

    private func row(_ dir: DirectorySpec) -> some View {
        HStack(spacing: 10) {
            // Only a folder that is missing gets a mark; existing is the normal case.
            let exists = FileManager.default.fileExists(atPath: expandTilde(dir.path))
            // The column exists only while some folder is missing, so a complete list starts at the left edge.
            if sorted.contains(where: { !FileManager.default.fileExists(atPath: expandTilde($0.path)) }) {
                Group {
                    if exists { Color.clear } else {
                        Image(systemName: "plus.circle.dashed").foregroundStyle(.orange).help("Does not exist on this Mac yet: Apply creates it")
                    }
                }
                .frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(dir.path).font(.body.monospaced())
                if let c = dir.comment, !c.isEmpty { Text(c).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            ProfileMoveMenu(from: state.device.editingProfile) { target in moveFolder(dir, to: target) }
            Button {
                adding = false
                editingID = dir.id
                draft = dir.path
                draftComment = dir.comment ?? ""
                    } label: { Image(systemName: "pencil") }
            .buttonStyle(.borderless)
            .help("Edit the path")
            Button(role: .destructive) {
                var p = state.editing
                p.directories.removeAll { $0.id == dir.id }
                state.editing = p
            } label: { Image(systemName: "minus.circle") }
            .buttonStyle(.borderless)
            .help("Remove")
        }
        .cardRow()
    }

    /// The row while a path is typed: a text field with the cursor in it; Return or the check mark saves.
    private func editRow(id: UUID?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.badge.plus").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                LeftTextField(text: $draft, prompt: "~/workspace/work", focusOnAppear: true,
                              onSubmit: { commit(id) }, onCancel: { cancel() })
                    .frame(height: 20)
                LeftTextField(text: $draftComment, prompt: "Description (optional)",
                              font: .systemFont(ofSize: NSFont.smallSystemFontSize),
                              color: .secondaryLabelColor,
                              onSubmit: { commit(id) }, onCancel: { cancel() })
                    .frame(height: 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { commit(id) } label: { Image(systemName: "checkmark.circle.fill") }
                .buttonStyle(.borderless).foregroundStyle(.green)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                .help("Save")
            Button { cancel() } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless)
                .help("Cancel")
        }
        .cardRow()
    }

    // MARK: Actions

    private func startAdding() {
        editingID = nil
        draft = ""
        draftComment = ""
        adding = true
    }

    private func cancel() {
        adding = false; editingID = nil; draft = ""; draftComment = ""
    }

    private func commit(_ id: UUID?) {
        let path = draft.trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { cancel(); return }
        let note = draftComment.trimmingCharacters(in: .whitespaces)
        var p = state.editing
        if let id, let index = p.directories.firstIndex(where: { $0.id == id }) {
            p.directories[index].comment = note.isEmpty ? nil : note
            let old = p.directories[index].path
            let children = p.directories.filter { $0.id != id && $0.path.hasPrefix(old + "/") }.count
            if old != path, children > 0 {
                pendingRename = PendingRename(id: id, old: old, new: path, children: children)
                cancel()
                return
            }
            p.directories[index].path = path
        } else if !p.directories.contains(where: { $0.path == path }) {
            p.directories.append(DirectorySpec(path: path, comment: note.isEmpty ? nil : note))
        }
        state.editing = p
        cancel()
    }

    private func moveFolder(_ dir: DirectorySpec, to target: String) {
        guard var destination = state.profiles[target] else { return }
        if !destination.directories.contains(where: { $0.path == dir.path }) { destination.directories.append(dir) }
        state.profiles[target] = destination
        state.persist(target)
        var p = state.editing
        p.directories.removeAll { $0.id == dir.id }
        state.editing = p
    }

    private func applyRename(_ rename: PendingRename, children: Bool) {
        var p = state.editing
        for index in p.directories.indices {
            if p.directories[index].id == rename.id {
                p.directories[index].path = rename.new
            } else if children, p.directories[index].path.hasPrefix(rename.old + "/") {
                p.directories[index].path = rename.new + p.directories[index].path.dropFirst(rename.old.count)
            }
        }
        state.editing = p
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = collapseTilde(url.path)
        var p = state.editing
        if !p.directories.contains(where: { $0.path == path }) {
            p.directories.append(DirectorySpec(path: path, comment: nil))
            state.editing = p
        }
    }
}
