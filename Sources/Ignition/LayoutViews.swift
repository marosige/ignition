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
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(minHeight: 34)
            .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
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
    func listTitle() -> some View { self.font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6) }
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
        if !state.simpleMode { menu }
    }

    private var menu: some View {
        Menu {
            ForEach(sources, id: \.name) { source in
                Button { onCopy(source.name) } label: {
                    Label("\(state.title(of: source.name)) · \(source.summary)", systemImage: state.icon(of: source.name) ?? "square.stack.3d.up")
                }
            }
        } label: { Label("Copy from…", systemImage: "doc.on.doc") }
        .labelStyle(.titleAndIcon)
        .menuIndicator(.hidden)
        .disabled(sources.isEmpty)
        .help(sources.isEmpty ? "No other profile has this yet" : "Replace this with what another profile has")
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
            ProfileTargetPicker(count: { name in (state.profiles[name]?.dock ?? []).filter { $0.kind == .app || $0.kind == .folder }.count }).profilePickerRow()
            if state.profiles[state.device.editingProfile]?.dock == nil {
                SaveFromMacRow(title: "This Mac's Dock is not saved",
                               detail: "Save it as it is now; you can rearrange it here afterwards.",
                               button: "Save This Mac's Dock") { importDock() }
            }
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
            } header: {
                Text("Dock, left to right").listTitle()
            } footer: {
                Text(state.simpleMode ? "Drag to reorder." : "Drag to reorder. The layout is stored in the “\(state.title(of: state.device.editingProfile))” profile; a profile without a Dock layout leaves the Dock of lower layers untouched.")
                    .listCaption()
            }
        }
        .cardList()
        .navigationTitle("Dock Layout")
        // Open on the layout this Mac actually uses: the last switched-on profile that has one.
        .onAppear {
            if let current = state.layers.last(where: { !(state.profiles[$0]?.dock ?? []).isEmpty }),
               current != state.device.editingProfile { state.device.editingProfile = current }
        }
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("App…") { showPicker = true }
                    Button("Small spacer") { update { $0.append(DockItem(kind: .spacer)) } }
                    Button("Large spacer") { update { $0.append(DockItem(kind: .largeSpacer)) } }
                    Button("Folder…") { pickFolder() }
                } label: { Label("Add", systemImage: "plus") }
                .labelStyle(.titleAndIcon)
                .menuIndicator(.hidden)
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    if importConfirmed { importDock() } else { confirmImport = true }
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                }
                .labelStyle(.titleAndIcon)
                .help("Replace this layout with the Dock as it is on this Mac right now")
            }
            ToolbarItem(placement: .primaryAction) {
                CopyFromProfileMenu(sources: state.profileNames
                    .filter { $0 != state.device.editingProfile && !(state.profiles[$0]?.dock ?? []).isEmpty }
                    .map { (name: $0, summary: "\(state.profiles[$0]?.dock?.count ?? 0) items") }) { name in
                        let copied = (state.profiles[name]?.dock ?? []).map { item -> DockItem in var c = item; c.id = UUID(); return c }
                        update { $0 = copied }
                    }
            }
        } }
        .confirmationDialog("Replace this layout with your current Dock?", isPresented: $confirmImport, titleVisibility: .visible) {
            Button("Import", role: .destructive) { importConfirmed = true; importDock() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This reads the Dock as it is on this Mac and overwrites the layout listed here. Your Dock itself is not changed.")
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
    /// Apps System Settings opens at login (nil: not read yet).
    @State private var systemItems: [String]?
    /// Ignition's own launch agent is installed and matches what this Mac's profiles plan.
    @State private var agentCurrent = false
    /// An item macOS would not remove (the message says which and why).
    @State private var removeFailure: String?
    /// An app listed by several profiles that the user is about to remove from all of them.
    @State private var pendingRemoval: String?

    /// One list: every app that a profile opens at login or that System Settings opens, A to Z.
    /// Adding to or removing from a profile changes a row's pills, never the layout of the page.
    private var names: [String] {
        var byKey: [String: String] = [:]
        for name in systemItems ?? [] { byKey[name.lowercased()] = name }
        for profile in state.profiles.values {
            for name in profile.startup.apps { byKey[name.lowercased()] = name }
        }
        return byKey.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Planned for this Mac by a profile it follows.
    private func plannedHere(_ name: String) -> Bool {
        state.effective.startup.apps.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func inSystem(_ name: String) -> Bool {
        (systemItems ?? []).contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    var body: some View {
        List {
            Section {
                ForEach(names, id: \.self) { name in row(name) }
                if names.isEmpty {
                    if systemItems == nil {
                        HStack { ProgressView().controlSize(.small); Text("Reading System Settings…").foregroundStyle(.secondary) }
                            .cardRow()
                    } else {
                        EmptyRow(symbol: "power", title: "No login apps yet",
                                 hint: "Add an app to open it when you log in.")
                    }
                }
            } header: {
                HStack {
                    Text("Open at login, A to Z").listTitle()
                    Spacer()
                    Text("Pills: planned in a profile. Tag: how it opens on this Mac.")
                        .font(.caption).foregroundStyle(.tertiary).padding(.top, 6)
                }
            } footer: {
                HStack {
                    Text("Profile apps are opened by one launch agent that Ignition installs, in order, a few seconds after login. System Settings items are opened by macOS itself.")
                    Spacer()
                    Button("Open Login Items Settings") { openLoginItemsSettings() }
                    .buttonStyle(.link)
                }
                .listCaption()
            }

            Section {
                Toggle("Close Finder windows after login", isOn: Binding(
                    get: { state.effective.startup.closeFinderWindows },
                    set: { setCloseFinderWindows($0) }))
                    .cardRow()
            } header: {
                Text("Option").listTitle()
            } footer: {
                Text("Applies to this Mac, through the profile it follows last.").listCaption()
            }
        }
        .cardList()
        .navigationTitle("Login Apps")
        .task { await loadSystemItems() }
        .confirmationDialog(
            "Remove “\(pendingRemoval ?? "")” from every profile?",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            presenting: pendingRemoval
        ) { name in
            Button("Remove from \(profilesListing(name).map(state.title(of:)).joined(separator: ", "))", role: .destructive) {
                removeFromAllProfiles(name)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It is no longer opened at login on Macs that follow those profiles.")
        }
        .alert("Could not remove it", isPresented: Binding(get: { removeFailure != nil }, set: { if !$0 { removeFailure = nil } })) {
            Button("Open Login Items Settings") { openLoginItemsSettings() }
            Button("OK", role: .cancel) {}
        } message: {
            Text(removeFailure ?? "")
        }
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showPicker = true } label: { Label("Add", systemImage: "plus") }
                    .labelStyle(.titleAndIcon)
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                Button { openLoginItemsSettings() } label: { Label("System Settings", systemImage: "gearshape") }
                    .labelStyle(.titleAndIcon)
                    .help("Open Login Items & Extensions in System Settings")
            }
        } }
        .sheet(isPresented: $showPicker) {
            AppPickerSheet { app in
                // New apps go to the profile this Mac follows last; the pills move them elsewhere.
                let target = state.layers.last ?? state.device.editingProfile
                guard var profile = state.profiles[target] else { return }
                if !profile.startup.apps.contains(where: { $0.caseInsensitiveCompare(app.name) == .orderedSame }) {
                    profile.startup.apps.append(app.name)
                    state.profiles[target] = profile
                    state.persist(target)
                }
            }
        }
    }

    private func row(_ name: String) -> some View {
        HStack(spacing: 12) {
            let installedHere = AppIconIndex.path(for: [name]) != nil
            if let path = AppIconIndex.path(for: [name]) { AppIcon(path: path, size: 26) }
            else { MissingAppIcon() }
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                if !installedHere {
                    Text("Not installed on this Mac").font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            LoginAppPills(name: name)
            // Fixed column, so rows line up whether or not the app is also in System Settings:
            // a tag that says it is a login item on this Mac, and a trash button to take it out.
            Group {
                if inSystem(name) {
                    HStack(spacing: 6) {
                        sourceTag("System Settings", "gearshape", .secondary,
                                  help: "A login item in System Settings on this Mac")
                        Button {
                            Task {
                                let failure = await Task.detached { Setup.removeSystemLoginItem(name) }.value
                                await loadSystemItems()
                                // Still listed: macOS refused (permission for System Events, or an item that
                                // belongs to an app's own background setting).
                                if inSystem(name) {
                                    removeFailure = "“\(name)” could not be removed here" + (failure.map { ": \($0)" } ?? ".")
                                        + " Remove it in System Settings > General > Login Items & Extensions."
                                }
                            }
                        } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .help("Remove from the Login Items in System Settings on this Mac")
                    }
                } else if plannedHere(name) {
                    // Opened by Ignition's own launch agent: that is how a profile's login apps work.
                    HStack(spacing: 6) {
                        if agentCurrent {
                            sourceTag("Opened by Ignition", "flame.fill", .secondary,
                                      help: "Ignition opens this app at login with its own launch agent (installed by Apply). It is not a login item in System Settings and Ignition does not depend on it.")
                        } else {
                            sourceTag("Not applied yet", "exclamationmark.circle", .orange, help: "Apply sets it up on this Mac")
                        }
                        Button { removeFromProfiles(name) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help("Stop opening it at login: remove it from the profiles that list it")
                    }
                } else {
                    Color.clear
                }
            }
            .frame(width: 160, alignment: .trailing)
        }
        .cardRow()
    }

    /// One switch for this Mac: on sets it in the profile this Mac follows last, off clears it everywhere it is set.
    private func setCloseFinderWindows(_ on: Bool) {
        let targets = on ? Array(state.layers.suffix(1)) : state.layers
        for name in targets {
            guard var profile = state.profiles[name], profile.startup.closeFinderWindows != on else { continue }
            profile.startup.closeFinderWindows = on
            state.profiles[name] = profile
            state.persist(name)
        }
    }

    private func profilesListing(_ name: String) -> [String] {
        state.profileNames.filter { profile in
            (state.profiles[profile]?.startup.apps ?? []).contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
    }

    /// One profile lists it: gone right away. Several: ask first.
    private func removeFromProfiles(_ name: String) {
        if profilesListing(name).count > 1 { pendingRemoval = name } else { removeFromAllProfiles(name) }
    }

    private func removeFromAllProfiles(_ name: String) {
        for profile in profilesListing(name) {
            guard var p = state.profiles[profile] else { continue }
            p.startup.apps.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
            state.profiles[profile] = p
            state.persist(profile)
        }
    }

    private func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    /// All tags are the same width, so the tags and their trash buttons line up from row to row.
    private func sourceTag(_ title: String, _ symbol: String, _ color: Color, help: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.caption2.weight(.semibold))
            .frame(width: 128)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.15), in: .capsule)
            .foregroundStyle(color)
            .help(help)
    }

    private func loadSystemItems() async {
        let startup = state.effective.startup
        agentCurrent = await Task.detached { Setup.startupIsCurrent(startup) }.value
        systemItems = await Task.detached { Setup.systemLoginItems() }.value
    }

    private func update(_ change: (inout Profile) -> Void) {
        var p = state.editing
        change(&p)
        state.editing = p
    }
}

/// Which profiles open this app at login, as pills like the settings pages: click a pill to remove it,
/// + to add the app to another profile.
struct LoginAppPills: View {
    @EnvironmentObject var state: AppState
    let name: String

    private func has(_ profile: String) -> Bool {
        (state.profiles[profile]?.startup.apps ?? []).contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func change(_ profile: String, add: Bool) {
        guard var p = state.profiles[profile] else { return }
        p.startup.apps.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
        if add { p.startup.apps.append(name) }
        state.profiles[profile] = p
        state.persist(profile)
    }

    var body: some View {
        let have = state.profileNames.filter(has)
        let missing = state.profileNames.filter { !have.contains($0) }
        HStack(spacing: 5) {
            ForEach(have, id: \.self) { profile in
                Menu {
                    Button("Remove from \(state.title(of: profile))", role: .destructive) { change(profile, add: false) }
                } label: {
                    ProfileChip(name: profile, dimmed: !state.layers.contains(profile), showName: true)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Opens at login in \(state.title(of: profile)) – click to remove")
            }
            AddPill(targets: missing) { change($0, add: true) }
        }
    }
}

// MARK: - Finder sidebar

struct FinderSidebarView: View {
    @EnvironmentObject var state: AppState

    private var items: [SidebarItem] { state.editing.finderSidebar ?? [] }

    var body: some View {
        List {
            ProfileTargetPicker(count: { name in state.profiles[name]?.finderSidebar?.count ?? 0 }).profilePickerRow()
            if state.profiles[state.device.editingProfile]?.finderSidebar == nil {
                SaveFromMacRow(title: "This Mac's Finder favorites are not saved",
                               detail: "Save them as they are now; you can change the list here afterwards.",
                               button: "Save Favorites") {
                    if let current = Setup.currentSidebar() { update { $0 = current } }
                    else { state.errorMessage = "Finder favorites can only be read with the mysides tool. Apply installs it." }
                }
            }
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
                    EmptyRow(symbol: "sidebar.left", title: "No favorites in this profile yet",
                             hint: "Add a folder, or import the favorites from this Mac.")
                }
            } header: {
                Text("Finder sidebar favorites, top to bottom").listTitle()
            } footer: {
                Text("Drag to reorder. Requires the mysides tool, which Ignition installs with your packages.")
                    .listCaption()
            }
        }
        .cardList()
        .navigationTitle("Finder Favorites")
        .onAppear {
            if let current = state.layers.last(where: { !(state.profiles[$0]?.finderSidebar ?? []).isEmpty }),
               current != state.device.editingProfile { state.device.editingProfile = current }
        }
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    if panel.runModal() == .OK, let url = panel.url {
                        update { $0.append(SidebarItem(name: url.lastPathComponent, path: collapseTilde(url.path))) }
                    }
                } label: { Label("Add", systemImage: "plus") }
                .labelStyle(.titleAndIcon)
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                Button {
                    if let current = Setup.currentSidebar() { update { $0 = current } }
                    else { state.errorMessage = "Install the mysides tool first (it is in the Software list)." }
                } label: { Label("Import", systemImage: "square.and.arrow.down") }
                .labelStyle(.titleAndIcon)
                .help("Replace this list with the Finder favorites as they are on this Mac right now")
            }
            ToolbarItem(placement: .primaryAction) {
                CopyFromProfileMenu(sources: state.profileNames
                    .filter { $0 != state.device.editingProfile && !(state.profiles[$0]?.finderSidebar ?? []).isEmpty }
                    .map { (name: $0, summary: "\(state.profiles[$0]?.finderSidebar?.count ?? 0) folders") }) { name in
                        let copied = (state.profiles[name]?.finderSidebar ?? []).map { item -> SidebarItem in var c = item; c.id = UUID(); return c }
                        update { $0 = copied }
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
            ProfileTargetPicker(count: { name in state.profiles[name]?.directories.count ?? 0 }).profilePickerRow()
            Section {
                if adding { editRow(id: nil) }
                ForEach(sorted) { dir in
                    if editingID == dir.id { editRow(id: dir.id) } else { row(dir) }
                }
                if state.editing.directories.isEmpty && !adding {
                    EmptyRow(symbol: "folder.badge.plus", title: "No folders in this profile yet",
                             hint: "Add a folder to have Apply create it on every Mac that follows this profile.")
                }
            } header: {
                Text("Folders, A to Z").listTitle()
            } footer: {
                Text("Apply creates these folders on every Mac that follows this profile, if they do not exist yet. Existing folders are left alone.")
                    .listCaption()
            }
        }
        .cardList()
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
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { browse() } label: { Label("Existing", systemImage: "folder") }
                    .labelStyle(.titleAndIcon)
                    .help("Pick a folder that already exists on this Mac")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { startAdding() } label: { Label("New", systemImage: "plus") }
                    .labelStyle(.titleAndIcon)
                    .help("Type a path; Apply creates the folder if it does not exist yet")
            }
        } }
    }

    // MARK: Rows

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
