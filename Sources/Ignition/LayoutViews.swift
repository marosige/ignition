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
        Image(nsImage: Self.icon(path))
            .resizable().frame(width: size, height: size)
    }

    /// Icons are asked for on every redraw of every row: each one is read once, and again after a few minutes
    /// (an app update can bring a new one).
    @MainActor private static var cache: [String: (date: Date, image: NSImage)] = [:]
    @MainActor static func icon(_ path: String) -> NSImage {
        if let hit = cache[path], Date().timeIntervalSince(hit.date) < 300 { return hit.image }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[path] = (Date(), image)
        return image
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
    /// What this Mac has right now (read only), to copy into the list: a short description, and the copy itself.
    var thisMac: (summary: String, copy: () -> Void)?
    /// The list has something that would be replaced.
    var replaces = false
    let onCopy: (String) -> Void
    @State private var asking: (() -> Void)?

    var body: some View {
        // Only when there is something to copy: from this Mac, or from another profile.
        if thisMac != nil || !sources.isEmpty {
            menu.alert("Replace what is saved?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
                Button("Replace") { asking?(); asking = nil }
                Button("Cancel", role: .cancel) { asking = nil }
            } message: {
                Text("The list as it is now is replaced by the copy.")
            }
        }
    }

    private func request(_ copy: @escaping () -> Void) {
        if replaces { asking = copy } else { copy() }
    }

    /// A button like the others in the toolbar, that opens the list of profiles.
    private var menu: some View {
        Button {
            var choices: [AddButton.Choice] = []
            if let thisMac {
                choices.append(.init(title: "This Mac · \(thisMac.summary)", symbol: "desktopcomputer") { request(thisMac.copy) })
            }
            choices += sources.map { source in
                .init(title: "\(source.name.capitalized) · \(source.summary)", symbol: state.symbol(of: source.name)) {
                    request { onCopy(source.name) }
                }
            }
            AddButton.popUp(choices)
        } label: { Label("Copy from…", systemImage: "doc.on.doc") }
        .labelStyle(.titleAndIcon)
        .help("Replace this with what this Mac or another profile has")
    }
}

// MARK: - Dock

struct DockEditorView: View {
    @EnvironmentObject var state: AppState
    @State private var showPicker = false
    /// Showing this Mac (read only) instead of a profile. What was picked in the bar counts for the Dock, Finder and
    /// login pages; `pageThisMac` is this page's own (nothing saved yet, or just saved) and is not remembered.
    private var thisMac: Bool { pageThisMac ?? state.workspaceThisMac ?? false }
    @State private var pageThisMac: Bool?
    @State private var live: [DockItem] = []

    private var saved: [DockItem] { state.editing.dock ?? [] }
    private var items: [DockItem] { thisMac ? live : saved }
    private var editable: Bool { !thisMac }
    private func count(_ list: [DockItem]) -> Int { list.filter { $0.kind == .app || $0.kind == .folder }.count }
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
            if editable { Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary) }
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
                if exists { AppIcon(path: path, size: 26) } else { MissingAppIcon(name: item.title) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                    if !exists {
                        Text("Not installed on this Mac").font(.caption).foregroundStyle(.orange)
                    }
                }
            case .folder:
                Image(systemName: "folder.fill").foregroundStyle(.blue).frame(width: 26)
                Text(item.title)
                if editable { folderOptions(item) } else { Text(folderSummary(item)).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if editable {
                Button {
                    update { $0.removeAll { $0.id == item.id } }
                } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .help("Remove from the Dock layout")
            }
        }
        .cardRow()
        .contextMenu {
            if editable {
                Button("Move Up") { move(item, in: group, by: -1) }.disabled(group.first?.id == item.id)
                Button("Move Down") { move(item, in: group, by: 1) }.disabled(group.last?.id == item.id)
            }
        }
    }

    private func folderSummary(_ item: DockItem) -> String {
        "\(item.folderDisplay.label) · \(item.folderView.label) · \(item.folderSort.label)"
    }

    private func moveApps(from: IndexSet, to: Int) {
        var moved = apps
        moved.move(fromOffsets: from, toOffset: to)
        let rest = folders
        update { $0 = moved + rest }
    }

    private func moveFolders(from: IndexSet, to: Int) {
        var moved = folders
        moved.move(fromOffsets: from, toOffset: to)
        let rest = apps
        update { $0 = rest + moved }
    }

    private func deleteApps(_ offsets: IndexSet) {
        let ids = offsets.map { apps[$0].id }
        update { $0.removeAll { ids.contains($0.id) } }
    }

    private func deleteFolders(_ offsets: IndexSet) {
        let ids = offsets.map { folders[$0].id }
        update { $0.removeAll { ids.contains($0.id) } }
    }

    var body: some View {
        List {
            PageIntro(thisMac
                ? "The Dock of this Mac as it is now. Save it, and Apply sets it up the same way on another Mac."
                : "The saved Dock, left to right. Apply arranges the Dock this way. Drag to reorder.")
            if editable, saved.isEmpty {
                EmptyRow(symbol: "dock.rectangle", title: "No Dock layout saved yet",
                         hint: "Save it from This Mac, or add apps one by one.")
            } else {
                dockRows
            }
        }
        .cardList()
        .thisMacBar(selection: Binding(
            get: { thisMac ? nil : state.device.editingProfile },
            set: { name in
                pageThisMac = nil
                state.workspaceThisMac = name == nil
                if let name { state.device.editingProfile = name; state.saveDevice() }
            }), count: { name in name.map { count(state.profiles[$0]?.dock ?? []) } ?? count(live) })
        .navigationTitle("Dock Layout")
        .onAppear {
            live = Setup.currentDock()
            // Nothing saved: start with what there is to save.
            if state.workspaceThisMac == nil { pageThisMac = saved.isEmpty }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in live = Setup.currentDock() }
        .toolbar { PageToolbar {
            if thisMac {
                ToolbarItem(placement: .primaryAction) {
                    SaveThisMacButton(what: "Dock layout", empty: live.isEmpty,
                                      same: { state.profiles[$0]?.dock == live },
                                      replaces: { !(state.profiles[$0]?.dock ?? []).isEmpty }) { name in
                        state.updateProfile(name) { $0.dock = live }
                        state.device.editingProfile = name
                        state.saveDevice()
                        pageThisMac = false
                    }
                }
            } else {
            ToolbarItem(placement: .primaryAction) {
                AddButton(help: "Add an app, a folder or a spacer", choices: [
                    .init(title: "App…", symbol: "app") { showPicker = true },
                    .init(title: "Folder…", symbol: "folder") { pickFolder() },
                    .init(title: "Small Spacer", symbol: "rectangle.split.2x1") { update { $0.append(DockItem(kind: .spacer)) } },
                    .init(title: "Large Spacer", symbol: "rectangle.split.3x1") { update { $0.append(DockItem(kind: .largeSpacer)) } },
                ])
            }
            if !live.isEmpty || state.profileNames.contains(where: { $0 != state.device.editingProfile && !(state.profiles[$0]?.dock ?? []).isEmpty }) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    CopyFromProfileMenu(sources: state.profileNames
                        .filter { $0 != state.device.editingProfile && !(state.profiles[$0]?.dock ?? []).isEmpty }
                        .map { (name: $0, summary: "\(state.profiles[$0]?.dock?.count ?? 0) items") },
                        thisMac: live.isEmpty ? nil : ("\(live.count) items", {
                            let copied = live.map { item -> DockItem in var c = item; c.id = UUID(); return c }
                            update { $0 = copied }
                        }), replaces: !saved.isEmpty) { name in
                            let copied = (state.profiles[name]?.dock ?? []).map { item -> DockItem in var c = item; c.id = UUID(); return c }
                            update { $0 = copied }
                        }
                }
            }
            }
        } }
        .sheet(isPresented: $showPicker) {
            AppPickerSheet { app in update { $0.append(DockItem(kind: .app, path: collapseTilde(app.path))) } }
        }
    }

    @ViewBuilder
    private var dockRows: some View {
        Section {
            fixedRow(name: "Finder", note: "always first") {
                AppIcon(path: "/System/Library/CoreServices/Finder.app", size: 26)
            }
            ForEach(apps) { item in itemRow(item, group: apps) }
                .onMove(perform: editable ? moveApps : nil)
                .onDelete(perform: editable ? deleteApps : nil)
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
                .onMove(perform: editable ? moveFolders : nil)
                .onDelete(perform: editable ? deleteFolders : nil)
            fixedRow(name: "Trash", note: "always last") {
                Image(systemName: "trash.fill").foregroundStyle(.secondary).frame(width: 26, height: 26)
            }
        }
    }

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
            Text(folderSummary(item)).font(.caption)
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
    /// Showing this Mac (read only) instead of a profile. What was picked in the bar counts for the Dock, Finder and
    /// login pages; `pageThisMac` is this page's own (nothing saved yet, or just saved) and is not remembered.
    private var thisMac: Bool { pageThisMac ?? state.workspaceThisMac ?? false }
    @State private var pageThisMac: Bool?
    /// Nil: not read yet, or macOS does not let Ignition read them.
    @State private var live: [String]?
    @State private var loading = false

    private var apps: [String] { sorted(state.editing.startup.apps) }

    private func sorted(_ names: [String]) -> [String] {
        names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// The login items of this Mac a profile does not have.
    private func missing(in name: String) -> [String] {
        let saved = state.profiles[name]?.startup.apps ?? []
        return (live ?? []).filter { app in !saved.contains { $0.caseInsensitiveCompare(app) == .orderedSame } }
    }

    var body: some View {
        List {
            PageIntro(thisMac
                ? "The apps this Mac opens at login. Save them, and Apply adds them to Login Items on another Mac."
                : "The saved apps that open at login. Apply adds them to Login Items in System Settings.")
            if thisMac { liveRows } else { savedRows }
        }
        .cardList()
        .thisMacBar(selection: Binding(
            get: { thisMac ? nil : state.device.editingProfile },
            set: { name in
                pageThisMac = nil
                state.workspaceThisMac = name == nil
                if let name { state.device.editingProfile = name; state.saveDevice() }
                else if live == nil { Task { await load(asking: true) } }
            }), count: { name in name.map { state.profiles[$0]?.startup.apps.count ?? 0 } ?? live?.count ?? 0 })
        .navigationTitle("Login Apps")
        .onAppear {
            // Nothing saved: start with what there is to save.
            if state.workspaceThisMac == nil { pageThisMac = apps.isEmpty }
        }
        .task { await load(asking: thisMac) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await load(asking: false) }
        }
        .toolbar { PageToolbar {
            if thisMac {
                // What this Mac opens at login is changed in System Settings: one click away.
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: { Label("Open System Settings", systemImage: "arrow.up.forward.app") }
                    .labelStyle(.titleAndIcon)
                    .help("Open Login Items in System Settings")
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    SaveThisMacButton(what: "login apps", empty: (live ?? []).isEmpty,
                                      same: { missing(in: $0).isEmpty },
                                      replaces: { _ in false }) { name in
                        let added = missing(in: name)
                        state.updateProfile(name) { $0.startup.apps += added }
                        state.device.editingProfile = name
                        state.saveDevice()
                        pageThisMac = false
                    }
                }
            } else {
                ToolbarItem(placement: .primaryAction) {
                    AddButton(help: "Add an app") { showPicker = true }
                }
                let others = state.profileNames.filter { $0 != state.device.editingProfile && !(state.profiles[$0]?.startup.apps ?? []).isEmpty }
                if !(live ?? []).isEmpty || !others.isEmpty {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    ToolbarItem(placement: .primaryAction) {
                        CopyFromProfileMenu(
                            sources: others.map { (name: $0, summary: "\(state.profiles[$0]?.startup.apps.count ?? 0) apps") },
                            thisMac: (live ?? []).isEmpty ? nil : ("\((live ?? []).count) apps", {
                                let copied = live ?? []
                                update { $0.startup.apps = copied }
                            }), replaces: !apps.isEmpty) { name in
                                let copied = state.profiles[name]?.startup.apps ?? []
                                update { $0.startup.apps = copied }
                            }
                    }
                }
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

    /// What System Settings opens at login on this Mac.
    @ViewBuilder
    private var liveRows: some View {
        if let live {
            if live.isEmpty { EmptyRow(symbol: "power", title: "This Mac opens no apps at login") }
            ForEach(sorted(live), id: \.self) { name in row(name, removable: false) }
        } else if loading {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 22)
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
        } else {
            EmptyRow(symbol: "lock", title: "Ignition may not read the login items",
                     hint: "Allow it to control System Events in System Settings › Privacy & Security › Automation.")
        }
    }

    @ViewBuilder
    private var savedRows: some View {
            Section {
                ForEach(apps, id: \.self) { name in row(name) }
                if apps.isEmpty {
                    EmptyRow(symbol: "power", title: "No login apps saved yet", hint: "Save them from This Mac, or add apps one by one.")
                }
            } header: {
                Text("Open at login").listTitle()
            }
            Section {
                optionRow("Remove other login items", state.simpleMode
                          ? "Apply removes the login items on this Mac that are not in this list."
                          : "Apply removes the login items that no profile on the Mac lists (the apps of all its profiles stay). On in one profile, it counts for the whole Mac.",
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

    private func row(_ name: String, removable: Bool = true) -> some View {
        HStack(spacing: 12) {
            let path = AppIconIndex.path(for: [name])
            if let path { AppIcon(path: path, size: 26) } else { MissingAppIcon(name: name) }
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                if path == nil, removable { Text("Not installed on this Mac").font(.caption).foregroundStyle(.orange) }
            }
            Spacer()
            if removable {
                Button { update { $0.startup.apps.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame } } } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Stop opening it at login")
            }
        }
        .cardRow()
    }

    /// `asking`: macOS may ask for permission to read them (only when the user looks at this Mac's list).
    private func load(asking: Bool) async {
        guard !loading else { return }
        loading = asking && live == nil
        let found = await Task.detached { asking ? Setup.systemLoginItems() : Setup.loginItemNamesIfPermitted() }.value
        loading = false
        if let found { live = found }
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
    /// Showing this Mac (read only) instead of a profile. What was picked in the bar counts for the Dock, Finder and
    /// login pages; `pageThisMac` is this page's own (nothing saved yet, or just saved) and is not remembered.
    private var thisMac: Bool { pageThisMac ?? state.workspaceThisMac ?? false }
    @State private var pageThisMac: Bool?
    /// Nil: mysides, which reads the sidebar, is not installed.
    @State private var live: [SidebarItem]?

    private var items: [SidebarItem] { state.editing.finderSidebar ?? [] }

    var body: some View {
        List {
            PageIntro(thisMac
                ? "The folders in the Finder sidebar of this Mac. Save them, and Apply sets them up on another Mac."
                : "The saved Finder sidebar, top to bottom. Apply sets it up this way. Drag to reorder.")
            if thisMac { liveRows } else { savedRows }
        }
        .cardList()
        .thisMacBar(selection: Binding(
            get: { thisMac ? nil : state.device.editingProfile },
            set: { name in
                pageThisMac = nil
                state.workspaceThisMac = name == nil
                if let name { state.device.editingProfile = name; state.saveDevice() }
            }), count: { name in name.map { state.profiles[$0]?.finderSidebar?.count ?? 0 } ?? live?.count ?? 0 })
        .navigationTitle("Finder Favorites")
        .onAppear {
            // Nothing saved: start with what there is to save.
            if state.workspaceThisMac == nil { pageThisMac = items.isEmpty }
        }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await load() } }
        .toolbar { PageToolbar {
            if thisMac {
                ToolbarItem(placement: .primaryAction) {
                    SaveThisMacButton(what: "Finder favorites", empty: (live ?? []).isEmpty,
                                      same: { state.profiles[$0]?.finderSidebar == live },
                                      replaces: { !(state.profiles[$0]?.finderSidebar ?? []).isEmpty }) { name in
                        state.updateProfile(name) { $0.finderSidebar = live }
                        state.device.editingProfile = name
                        state.saveDevice()
                        pageThisMac = false
                    }
                }
            } else {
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
                if !(live ?? []).isEmpty || state.profileNames.contains(where: { $0 != state.device.editingProfile && !(state.profiles[$0]?.finderSidebar ?? []).isEmpty }) {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    ToolbarItem(placement: .primaryAction) {
                        CopyFromProfileMenu(sources: state.profileNames
                            .filter { $0 != state.device.editingProfile && !(state.profiles[$0]?.finderSidebar ?? []).isEmpty }
                            .map { (name: $0, summary: "\(state.profiles[$0]?.finderSidebar?.count ?? 0) folders") },
                            thisMac: (live ?? []).isEmpty ? nil : ("\((live ?? []).count) folders", {
                                let copied = (live ?? []).map { item -> SidebarItem in var c = item; c.id = UUID(); return c }
                                update { $0 = copied }
                            }), replaces: !(state.editing.finderSidebar ?? []).isEmpty) { name in
                                let copied = (state.profiles[name]?.finderSidebar ?? []).map { item -> SidebarItem in var c = item; c.id = UUID(); return c }
                                update { $0 = copied }
                            }
                    }
                }
            }
        } }
    }

    /// The Finder sidebar as it is now.
    @ViewBuilder
    private var liveRows: some View {
        if let live {
            if live.isEmpty { EmptyRow(symbol: "sidebar.left", title: "No favorites in the Finder sidebar") }
            ForEach(live) { item in
                HStack(spacing: 12) { label(item); Spacer() }.cardRow()
            }
        } else {
            EmptyRow(symbol: "sidebar.left", title: "Ignition needs mysides to read the Finder sidebar",
                     hint: "Install mysides in Apps & Tools.")
        }
    }

    private var savedRows: some View {
        Section {
            ForEach(items) { item in
                HStack(spacing: 12) {
                    Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                    label(item)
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
                         hint: "Save them from This Mac, or add folders one by one.")
            }
        }
    }

    @ViewBuilder
    private func label(_ item: SidebarItem) -> some View {
        Image(systemName: "folder.fill").font(.title3).foregroundStyle(.blue).frame(width: 28)
        VStack(alignment: .leading, spacing: 1) {
            Text(item.name)
            Text(item.path).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func load() async {
        live = await Task.detached { Setup.currentSidebar() }.value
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
            PageIntro("Folders Apply creates when they are missing. Existing folders and their contents are left alone.")
            Section {
                if adding { editRow(id: nil) }
                ForEach(sorted) { dir in
                    if editingID == dir.id { editRow(id: dir.id) } else { row(dir) }
                }
                if sorted.isEmpty, !adding {
                    EmptyRow(symbol: "folder", title: "No folders saved yet", hint: "Add the folders Apply should create.")
                }
            } header: {
                Text("Folders").listTitle()
            }
        }
        .cardList()
        .profileBar(count: { name in state.profiles[name]?.directories.count ?? 0 })
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { startAdding() } label: { Label("Type a Path…", systemImage: "character.cursor.ibeam") }
                    .labelStyle(.titleAndIcon)
                    .help("Type the path of a folder, even one that does not exist yet")
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                Button { browse() } label: { Label("Choose Folder…", systemImage: "folder") }
                    .labelStyle(.titleAndIcon)
                    .help("Pick a folder that exists on this Mac")
            }
        } }
        .navigationTitle("Folder Structure")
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
