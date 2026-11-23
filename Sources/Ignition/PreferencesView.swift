import SwiftUI
import AppKit
import UniformTypeIdentifiers
import IgnitionCore

/// A catalogue of what profiles can set. A setting that is in a profile carries its value
/// (change it right here, or per profile through its pill); the rest are one tap from a profile.
struct PreferencesView: View {
    @EnvironmentObject var state: AppState
    let category: PrefCategory
    @EnvironmentObject var memory: SettingsMemory

    /// Remembered for every settings page, so it is still there after opening another page and coming back.
    private var filter: Filter {
        get { memory.filter ?? (ListMemory.testTab == "profile" ? .planned : .all) }
        nonmutating set { memory.filter = newValue }
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", planned = "In a profile", open = "No profile"
        var id: String { rawValue }
        func title(simple: Bool) -> String {
            guard simple else { return rawValue }
            switch self { case .all: return "All"; case .planned: return "Saved"; case .open: return "Not saved" }
        }
    }

    private var defs: [PreferenceDef] { PreferenceCatalog.defs(in: category) }
    private var plannedCount: Int { defs.filter { state.isPlanned($0) }.count }

    private var profileFilter: String? {
        // A profile that was deleted or renamed meanwhile is no filter any more.
        get { memory.profileFilter.flatMap { state.profileNames.contains($0) ? $0 : nil } }
        nonmutating set { memory.profileFilter = newValue }
    }

    private func visible(_ def: PreferenceDef) -> Bool {
        if let profile = profileFilter { return state.origins(for: def).contains { $0.profile == profile } }
        switch filter {
        case .all: return true
        case .planned: return state.isPlanned(def)
        case .open: return !state.isPlanned(def) && state.isChangedHere(def)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            form
                .onAppear { focus(proxy) }
                .onChange(of: state.focusPref) { _, _ in focus(proxy) }
        }
    }

    /// Scrolls to the setting that was asked for and lets the highlight fade out.
    private func focus(_ proxy: ScrollViewProxy) {
        guard let id = state.focusPref else { return }
        filter = .all
        profileFilter = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            withAnimation { proxy.scrollTo(id, anchor: .center) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
            if state.focusPref == id { state.focusPref = nil }
        }
    }

    private var form: some View {
        Form {
            ForEach(PreferenceCatalog.sections(in: category)) { section in
                let rows = section.defs.filter(visible)
                if !rows.isEmpty {
                    Section {
                        ForEach(rows) { def in PreferenceRow(def: def).id(def.id) }
                    } header: {
                        HStack(spacing: 12) {
                            Text(section.name)
                            Spacer()
                            // Only the category name is bright; the column titles stay quiet.
                            Group {
                                Text("This Mac")
                                Text("Saved").frame(width: PreferenceRow.savedColumn, alignment: .leading)
                            }
                            .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            if category == MenuBarSettings.category { MenuBarAppsSection(filter: filter, profile: profileFilter) }
        }
        .formStyle(.grouped)
        // Whose settings, only while looking at what is in a profile.
        .profileFilterBar(
            visible: filter == .planned || profileFilter != nil,
            selection: Binding(get: { profileFilter }, set: { profileFilter = $0; filter = .planned }),
            count: { name in
                guard let name else { return plannedCount }
                return defs.filter { state.profiles[name]?.preferences[$0.id] != nil }.count
            })
        .navigationTitle(category.title)
        .toolbar { PageToolbar {
            ToolbarItem(placement: .principal) { filterPicker }
            ToolbarItem(placement: .primaryAction) { saveAllButton }
        } }
        .onAppear { state.refreshLive() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if category == MenuBarSettings.category { Task { await state.refreshMenuBar() } }
        }
    }

    private var shownCount: Int { defs.filter(visible).count }

    /// All / Saved / Not saved, in the middle of the toolbar.
    private var filterPicker: some View {
        // Picking a profile means "in a profile", so the switch shows that.
        Picker("Show", selection: Binding(
            get: { profileFilter != nil ? .planned : filter },
            set: { filter = $0; profileFilter = nil })) {
            ForEach(Filter.allCases) { Text($0.title(simple: state.simpleMode)).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Which settings to show")
    }

    /// After looking the list over: save everything it shows, in one go.
    @ViewBuilder
    private var saveAllButton: some View {
        // What is changed on this Mac and not saved yet, of the rows shown (on "All" too).
        let rows = defs.filter { visible($0) && !state.isPlanned($0) && state.isChangedHere($0) }
            .compactMap { def in state.liveValue(def).map { (def, $0) } }
        let showsUnsaved = filter != .planned && profileFilter == nil
        let bar = category == MenuBarSettings.category && showsUnsaved ? state.unsavedHiddenMenuBarApps : []
        let count = rows.count + bar.count
        let save = { (name: String) in
            if !rows.isEmpty { state.set(rows, in: name) }
            if !bar.isEmpty { state.saveMenuBar(bar, in: name) }
        }
        if count > 0 {
            if state.simpleMode {
                Button { save(state.mainProfile) } label: {
                    Label("Save All (\(count))", systemImage: "tray.and.arrow.down")
                }
                .labelStyle(.titleAndIcon)
                .help("Save every setting on this page that is changed on this Mac and not saved yet")
            } else {
                Menu {
                    ForEach(state.profileNames, id: \.self) { name in
                        Button(state.label(of: name)) { save(name) }
                    }
                } label: {
                    Label("Add All (\(count))", systemImage: "tray.and.arrow.down")
                }
                .labelStyle(.titleAndIcon)
                .help("Add every setting on this page that is changed on this Mac to a profile")
            }
        }
    }
}

// MARK: - Row

struct PreferenceRow: View {
    @EnvironmentObject var state: AppState
    let def: PreferenceDef

    /// The state column at the right edge: the same width on every row, so it reads as one column.
    static let savedColumn: CGFloat = 150

    var body: some View {
        let origins = state.origins(for: def)
        let live = state.liveValue(def)
        let changed = state.isChangedHere(def)
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(def.title)
                    if def.scope == .system {
                        Image(systemName: "lock").font(.caption).foregroundStyle(.secondary)
                            .help("Needs administrator rights")
                    }
                    // The macOS default, next to the name, only when this Mac has something else.
                    if changed { DefaultPill(def: def, origins: origins) }
                }
                if let detail = def.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            // This Mac, right-aligned like System Settings: changes the Mac right away.
            PrefValueControl(def: def, value: live) { state.applyLive(def, $0) }
            // Whether it is saved: "Save", "Saved", or "Saved: <other value>".
            ViewThatFits(in: .horizontal) {
                // Names while they fit on one line, else icons (or first letters), wrapping.
                HStack(spacing: 4) { stateCell(origins, live: live, changed: changed, names: true) }
                ChipFlowLayout(spacing: 4) { stateCell(origins, live: live, changed: changed, names: false) }
            }
            .frame(width: Self.savedColumn, alignment: .leading)
        }
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.accentColor.opacity(state.focusPref == def.id ? 0.22 : 0))
                .padding(-4)
        )
        .animation(.easeInOut(duration: 0.4), value: state.focusPref)
    }

    @ViewBuilder
    private func stateCell(_ origins: [PrefOrigin], live: PrefValue?, changed: Bool, names: Bool) -> some View {
        if origins.isEmpty {
            // Orange when this Mac changed it and it is not saved; faint when it is just the default.
            SaveToProfileMenu(def: def, value: live ?? state.initialValue(def), labelled: true, highlight: changed)
                .opacity(changed ? 1 : 0.45)
        } else {
            OriginPills(def: def, origins: origins, names: names)
            // Every profile already has it: nothing left to add it to (change it through its pill).
            if !state.simpleMode, origins.count < state.profileNames.count {
                SaveToProfileMenu(def: def, value: live ?? state.initialValue(def), labelled: false)
            }
        }
    }
}

// MARK: - Control

/// The right control for a setting; reports changes, stores nothing itself.
struct PrefValueControl: View {
    @EnvironmentObject var state: AppState
    let def: PreferenceDef
    let value: PrefValue?
    let onChange: (PrefValue) -> Void

    var body: some View {
        switch def.control {
        case .toggle:
            Toggle("", isOn: Binding(get: { value?.boolValue ?? false }, set: { onChange(.bool($0)) }))
                .labelsHidden()
                .toggleStyle(.switch)
        case .slider(let range, let step, _):
            HStack(spacing: 6) {
                Text(state.formatted(def, value))
                    .monospacedDigit()
                Stepper("", value: Binding(
                    get: { value?.doubleValue ?? range.lowerBound },
                    set: { v in
                        if case .double? = def.osDefault { onChange(.double((v * 10).rounded() / 10)) }
                        else { onChange(.int(Int(v.rounded()))) }
                    }), in: range, step: step)
                    .labelsHidden()
            }
        case .picker(let options):
            Picker("", selection: Binding(
                get: { value ?? options.first?.value ?? .int(0) },
                set: { onChange($0) })) {
                if let value, !options.contains(where: { $0.value == value }) {
                    Text(value.description).tag(value)
                }
                ForEach(options, id: \.self) { Text($0.label).tag($0.value) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        case .text(let placeholder):
            CommitTextField(placeholder: placeholder, initial: value?.stringValue ?? "") { onChange(.string($0)) }
        }
    }
}

/// Text field that reports its value on return and when it loses focus, so no save step is needed.
struct CommitTextField: View {
    let placeholder: String
    let initial: String
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(width: 200)
            .focused($focused)
            .onSubmit { commitIfChanged() }
            .onChange(of: focused) { _, isFocused in if !isFocused { commitIfChanged() } }
            .onAppear { text = initial }
            .onChange(of: initial) { _, new in text = new }
    }

    private func commitIfChanged() {
        guard text != initial else { return }
        commit(text)
    }
}

// MARK: - Adding

/// The "+" pill next to a setting's name: saves this Mac's value into a profile.
/// Says "Add" while the setting is in no profile; afterwards it is just "+" (saving again updates).
struct SaveToProfileMenu: View {
    @EnvironmentObject var state: AppState
    let def: PreferenceDef
    let value: PrefValue
    let labelled: Bool
    /// Draws the orange "Not in a profile" pill instead of the dashed "+" pill; same menu.
    var asWarning = false
    /// The dashed pill in orange: this Mac changed the setting and it is not saved.
    var highlight = false

    var body: some View {
        if state.simpleMode {
            // One setup: "Not saved" and "Save" save it right away; once saved, its pill edits it.
            if labelled || asWarning {
                Button { state.set(def, to: value, in: state.mainProfile) } label: { label }
                    .buttonStyle(.plain).fixedSize()
                    .help("Save \(state.formatted(def, value)) (this Mac now), so Apply sets it on a restored Mac")
            }
        } else {
            menu
        }
    }

    private var menu: some View {
        Menu {
            Section(labelled ? "Add to profile" : "Save this Mac's value to") {
                ForEach(state.profileNames, id: \.self) { name in
                    Button {
                        state.set(def, to: value, in: name)
                    } label: {
                        let saved = state.profiles[name]?.preferences[def.id]
                        let suffix = saved.map { " – replaces \(state.formatted(def, $0))" } ?? (state.layers.contains(name) ? "" : " (not on this Mac)")
                        Label(state.title(of: name) + suffix, systemImage: state.symbol(of: name))
                    }
                }
            }
        } label: { label }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(asWarning ? "This Mac has a value that differs from the default, but no profile has it. Click to add it to a profile."
              : labelled ? "Add \(state.formatted(def, value)) (this Mac now) to a profile"
                       : "Save \(state.formatted(def, value)) (this Mac now) into a profile, or update it")
    }

    @ViewBuilder
    private var label: some View {
            if asWarning {
                Text(state.simpleMode ? "Not saved" : "Not in a profile")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Color.orange.opacity(0.18), in: .capsule)
                    .foregroundStyle(.orange)
            } else {
                let tint: Color = highlight ? .orange : .secondary
                HStack(spacing: 3) {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                    if labelled { Text(state.simpleMode ? "Save" : "Add").font(.caption2.weight(.semibold)) }
                }
                .padding(.horizontal, labelled ? 9 : 8).padding(.vertical, 3)
                .background(tint.opacity(0.15), in: .capsule)
                .overlay(Capsule().strokeBorder(tint.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                .foregroundStyle(tint)
            }
    }
}

// MARK: - Pills

/// One pill per profile that sets the value, in the profile's color, with its value inside.
/// Click a pill to change that profile's value or remove it.
struct OriginPills: View {
    @EnvironmentObject var state: AppState
    let def: PreferenceDef
    let origins: [PrefOrigin]
    /// Icon and name, or just the icon (first letter when there is none).
    var names = true

    var body: some View {
        ForEach(Array(origins.enumerated()), id: \.element.id) { index, origin in
            OriginPill(def: def, origins: origins, index: index, showName: names)
        }
        if origins.contains(where: \.unsaved) {
            HStack(spacing: 3) {
                Image(systemName: "icloud.and.arrow.up")
                Text("Unsaved").lineLimit(1)
            }
            .fixedSize()
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Color.orange.opacity(0.18), in: .capsule)
            .foregroundStyle(.orange)
            .help("This change only exists on this Mac. Use Save to GitHub.")
        }
    }
}

struct OriginPill: View {
    @EnvironmentObject var state: AppState
    let def: PreferenceDef
    let origins: [PrefOrigin]
    let index: Int
    var showName = true
    @State private var editing = false

    private var origin: PrefOrigin { origins[index] }

    var body: some View {
        let winner = origin.id == state.controlOrigin(for: def)?.id
        let color = state.color(of: origin.profile)
        Button { editing = true } label: {
            HStack(spacing: 4) {
                if state.simpleMode {
                    // One setup: "Saved" when this Mac has it, "Saved: Left" when this Mac has something else.
                    if state.liveValue(def) == origin.value {
                        Image(systemName: "checkmark")
                        Text("Saved")
                    } else {
                        Text("Saved: " + state.formatted(def, origin.value))
                            .lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: 130, alignment: .leading)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                } else {
                    ProfileMark(name: origin.profile, showName: showName)
                    Text(state.formatted(def, origin.value))
                    .lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: 110, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(pillColor(color).opacity(winner ? 0.22 : 0.10), in: .capsule)
            .foregroundStyle(pillColor(color).opacity(origin.active ? (winner ? 1 : 0.6) : 0.45))
        }
        .buttonStyle(.plain)
        .help(helpText(winner: winner))
        .popover(isPresented: $editing, arrowEdge: .bottom) { editor }
    }

    /// Orange when this Mac does not have the value that wins here (it changes on the next Apply).
    private func pillColor(_ color: Color) -> Color {
        let winner = origin.id == state.controlOrigin(for: def)?.id
        if winner && state.liveValue(def) != origin.value { return .orange }
        return state.simpleMode ? .green : color
    }

    private func helpText(winner: Bool) -> String {
        var text = "\(state.title(of: origin.profile)): \(state.formatted(def, origin.value)) – click to change or remove"
        if !origin.active { text += " (not on this Mac)" }
        else if !winner, let top = state.controlOrigin(for: def) { text += " (overridden by \(state.title(of: top.profile)))" }
        return text
    }

    /// The saved value next to this Mac's and the macOS default, each said once.
    private var editor: some View {
        let current = state.profiles[origin.profile]?.preferences[def.id] ?? origin.value
        let live = state.liveValue(def)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                if !state.simpleMode { ProfileChip(name: origin.profile, showName: true) }
                Text(def.title).font(.headline)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text(state.simpleMode ? "Saved" : "In \(state.label(of: origin.profile))").foregroundStyle(.secondary)
                    PrefValueControl(def: def, value: current) { state.set(def, to: $0, in: origin.profile) }
                        .controlSize(.small)
                }
                GridRow {
                    Text("This Mac").foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        PrefValueControl(def: def, value: live) { state.applyLive(def, $0) }
                            .controlSize(.small)
                        if let live, live != current {
                            Button("Save This") { state.set(def, to: live, in: origin.profile) }
                                .controlSize(.small)
                                .help("Save this Mac's value instead")
                        }
                    }
                }
                if def.osDefault != nil {
                    GridRow {
                        Text("macOS default").foregroundStyle(.secondary)
                        Text(state.defaultText(def)).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Button("Remove", role: .destructive) {
                    state.remove(def, from: origin.profile)
                    editing = false
                }
                .help(state.simpleMode ? "Stop saving this setting. This Mac keeps its value." : "Take it out of \(state.title(of: origin.profile)). This Mac keeps its value.")
                Spacer()
                Button("Done") { editing = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}

/// Shows the macOS default; clicking it takes the setting out of every profile (after asking).
struct DefaultPill: View {
    @EnvironmentObject var state: AppState
    let def: PreferenceDef
    let origins: [PrefOrigin]
    @State private var asking = false

    var body: some View {
        if def.osDefault != nil {
            Button { asking = true } label: {
                HStack(spacing: 3) {
                    Image(systemName: "apple.logo")
                    Text(state.defaultText(def)).lineLimit(1)
                }
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.secondary.opacity(0.15), in: .capsule)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("macOS default: \(state.defaultText(def)) – click to reset this Mac or the profiles")
            .popover(isPresented: $asking, arrowEdge: .bottom) { confirm }
        }
    }

    private var confirm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Reset “\(def.title)” to the macOS default?").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                GridRow { Text("This Mac").foregroundStyle(.secondary); Text(state.formatted(def, state.liveValue(def))).bold() }
                GridRow { Text("Default").foregroundStyle(.secondary); Text(state.defaultText(def)).bold() }
                if !origins.isEmpty {
                    GridRow {
                        Text("Profiles").foregroundStyle(.secondary)
                        Text(origins.map { "\(state.title(of: $0.profile)): \(state.formatted(def, $0.value))" }.joined(separator: ", ")).bold()
                    }
                }
            }
            HStack {
                Button("Cancel") { asking = false }
                Spacer()
                if !origins.isEmpty {
                    Button("Remove from profiles") { state.reset(def); asking = false }
                }
                if let value = def.osDefault {
                    Button("Set this Mac to default") {
                        state.applyLive(def, value)
                        if !origins.isEmpty { state.reset(def) }
                        asking = false
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}

// MARK: - Menu bar apps

/// "Allow in the Menu Bar": this Mac's list with a switch per app and what is saved, laid out like the settings above it.
/// Without Full Disk Access only the saved side, with apps added by name.
struct MenuBarAppsSection: View {
    @EnvironmentObject var state: AppState
    let filter: PreferencesView.Filter
    let profile: String?
    @State private var newName = ""
    @State private var newVisibility = MenuBarVisibility.hidden

    private struct Row: Identifiable {
        let name: String
        let item: MenuBarItem?
        var id: String { name.lowercased() }
    }

    private var readable: Bool { state.menuBar?.items != nil }

    /// This Mac's apps and the saved ones it does not list.
    private var rows: [Row] {
        var out = (state.menuBar?.items ?? []).filter { $0.path != nil }.map { Row(name: $0.name, item: $0) }
        var seen = Set(out.map(\.id))
        for name in state.allProfilesOrdered.flatMap({ state.profiles[$0]?.menuBarApps.keys.sorted() ?? [] }) {
            if seen.insert(name.lowercased()).inserted { out.append(Row(name: name, item: nil)) }
        }
        return out.filter(visible).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func visible(_ row: Row) -> Bool {
        let origins = state.menuBarOrigins(of: row.name)
        if let profile { return origins.contains { $0.profile == profile } }
        switch filter {
        case .all: return true
        case .planned: return !origins.isEmpty
        // Allowed is what macOS starts with.
        case .open: return origins.isEmpty && row.item?.visibility == .hidden
        }
    }

    var body: some View {
        let rows = rows
        if !rows.isEmpty || filter == .all {
            Section {
                if !readable, state.menuBar != nil { note }
                ForEach(rows) { row in rowView(row) }
                if !readable, filter == .all, profile == nil { addRow }
            } header: {
                HStack(spacing: 12) {
                    Text(MenuBarSettings.title)
                    Spacer()
                    Group {
                        if readable { Text("This Mac") }
                        Text("Saved").frame(width: PreferenceRow.savedColumn, alignment: .leading)
                    }
                    .foregroundStyle(.tertiary)
                }
            } footer: {
                Text(readable ? "Control Center restarts for a moment when you switch one. Some apps show their icon only after they are reopened."
                              : "Apps not listed here are left as they are.")
            }
        }
    }

    /// Why this Mac's side is missing, and the way to it.
    private var note: some View {
        HStack(spacing: 10) {
            Label {
                Text(state.menuBar == .noAccess
                     ? "With Full Disk Access, Ignition shows and sets this list. Without it, Apply lists what to switch. After an update it may have to be added again."
                     : "This version of macOS keeps the list in a way Ignition does not know yet. Apply lists what to switch.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: state.menuBar == .noAccess ? "lock" : "hand.point.up.left")
            }
            .foregroundStyle(.secondary)
            Spacer()
            if state.menuBar == .noAccess {
                Button("Allow…") { open(MenuBarSettings.fullDiskURL) }.buttonStyle(.glass)
                    .help("Switch on Ignition under Full Disk Access, then reopen it. If it is on already (after an update), remove it from that list with − and add it again.")
            }
            Button("Open System Settings") { open(MenuBarSettings.settingsURL) }.buttonStyle(.glass)
        }
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    private func rowView(_ row: Row) -> some View {
        HStack(spacing: 12) {
            let path = row.item?.path ?? Setup.appPath(named: row.name)
            if let path { AppIcon(path: path, size: 22) } else { MissingAppIcon(name: row.name, size: 22) }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name)
                if path == nil {
                    Text("Not installed on this Mac").font(.caption).foregroundStyle(.secondary)
                } else if readable, row.item == nil {
                    Text("macOS lists it once it has shown its icon").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            if let item = row.item {
                Toggle("", isOn: Binding(get: { item.visibility == .allowed },
                                         set: { state.applyMenuBarLive(item, $0 ? .allowed : .hidden) }))
                    .labelsHidden().toggleStyle(.switch)
                    .help("Show \(row.name) in the menu bar of this Mac")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { savedCell(row, names: true) }
                ChipFlowLayout(spacing: 4) { savedCell(row, names: false) }
            }
            .frame(width: PreferenceRow.savedColumn, alignment: .leading)
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func savedCell(_ row: Row, names: Bool) -> some View {
        let origins = state.menuBarOrigins(of: row.name)
        // The last profile of this Mac that has it decides.
        let winner = origins.last { state.layers.contains($0.profile) }?.profile
        ForEach(origins, id: \.profile) { origin in
            pill(row, origin.visibility, profile: origin.profile, wins: origin.profile == winner, names: names)
        }
        if let item = row.item, origins.isEmpty || (!state.simpleMode && origins.count < state.profileNames.count) {
            saveButton(item, labelled: origins.isEmpty)
        }
    }

    private func pill(_ row: Row, _ visibility: MenuBarVisibility, profile: String, wins: Bool, names: Bool) -> some View {
        let differs = wins && row.item.map { $0.visibility != visibility } == true
        let color: Color = state.simpleMode ? .green : state.color(of: profile)
        return Menu {
            Picker("", selection: Binding(get: { visibility }, set: { state.setMenuBar(row.name, $0, in: profile) })) {
                ForEach(MenuBarVisibility.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.inline).labelsHidden()
            Divider()
            Button("Remove", systemImage: "minus.circle") { state.setMenuBar(row.name, nil, in: profile) }
        } label: {
            HStack(spacing: 4) {
                if state.simpleMode {
                    if !differs, row.item != nil { Image(systemName: "checkmark"); Text("Saved") }
                    else { Text("Saved: \(visibility.label)") }
                } else {
                    ProfileMark(name: profile, showName: names)
                    Text(visibility.label)
                }
            }
            .font(.caption2.weight(.semibold)).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(wins ? 0.22 : 0.10), in: .capsule)
            .foregroundStyle(color.opacity(wins ? 1 : 0.6))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("\(state.title(of: profile)): \(visibility.label) – click to change or remove")
    }

    /// Saves what this Mac has: orange when the app is hidden here and not saved, faint when it is as macOS starts.
    @ViewBuilder
    private func saveButton(_ item: MenuBarItem, labelled: Bool) -> some View {
        let tint: Color = labelled && item.visibility == .hidden ? .orange : .secondary
        let label = HStack(spacing: 3) {
            Image(systemName: "plus").font(.system(size: 9, weight: .bold))
            if labelled { Text(state.simpleMode ? "Save" : "Add").font(.caption2.weight(.semibold)) }
        }
        .padding(.horizontal, labelled ? 9 : 8).padding(.vertical, 3)
        .background(tint.opacity(0.15), in: .capsule)
        .overlay(Capsule().strokeBorder(tint.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        .foregroundStyle(tint)
        Group {
            if state.simpleMode {
                Button { state.saveMenuBar([item], in: state.mainProfile) } label: { label }.buttonStyle(.plain)
            } else {
                Menu {
                    Section("Save \(item.visibility.label) to") {
                        ForEach(state.profileNames, id: \.self) { name in
                            Button { state.setMenuBar(item.name, item.visibility, in: name) } label: {
                                Label(state.title(of: name), systemImage: state.symbol(of: name))
                            }
                        }
                    }
                } label: { label }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            }
        }
        .fixedSize()
        .opacity(labelled && item.visibility == .allowed ? 0.45 : 1)
        .help("Save that \(item.name) is \(item.visibility.label.lowercased()) (this Mac now)")
    }

    // MARK: By name, while this Mac's list cannot be read

    /// Added to the most specific profile on this Mac.
    private var target: String { state.layers.last ?? state.device.editingProfile }

    private var addRow: some View {
        HStack(spacing: 8) {
            TextField("App name", text: $newName).onSubmit(add)
            Button("Choose…", action: chooseApp).buttonStyle(.glass)
            Picker("", selection: $newVisibility) {
                ForEach(MenuBarVisibility.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 170)
            AddButton(help: "Add the app", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        state.setMenuBar(name, newVisibility, in: target)
        newName = ""
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            newName = url.deletingPathExtension().lastPathComponent
        }
    }
}

// MARK: - All settings in one list

/// Every settings category on one page, one clearly marked block per category. Opened from the Overview to look
/// over what is not saved yet; it is not in the sidebar, where each category has its own page.
struct AllSettingsView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var memory: SettingsMemory
    /// The same choice as on the category pages (this page starts on "No profile" until one was made).
    private var filter: PreferencesView.Filter {
        get { memory.filter ?? .open }
        nonmutating set { memory.filter = newValue }
    }
    /// On the "In a profile" tab: one profile's settings (nil: any).
    private var profile: String? {
        get { memory.profileFilter.flatMap { state.profileNames.contains($0) ? $0 : nil } }
        nonmutating set { memory.profileFilter = newValue }
    }

    private var categories: [PrefCategory] { PrefCategory.allCases.filter { !PreferenceCatalog.defs(in: $0).isEmpty } }

    private func visible(_ def: PreferenceDef) -> Bool {
        switch filter {
        case .all: return true
        case .planned:
            guard let profile else { return state.isPlanned(def) }
            return state.profiles[profile]?.preferences[def.id] != nil
        case .open: return !state.isPlanned(def) && state.isChangedHere(def)
        }
    }

    /// One block per category part that still has rows to show, flat, each with its own identity.
    private struct Block: Identifiable {
        let id: String
        let category: PrefCategory
        let first: Bool
        let name: String
        let rows: [PreferenceDef]
    }

    private var blocks: [Block] {
        categories.flatMap { c -> [Block] in
            let parts = PreferenceCatalog.sections(in: c).map { (name: $0.name, rows: $0.defs.filter(visible)) }.filter { !$0.rows.isEmpty }
            return parts.enumerated().map { i, part in
                Block(id: "\(c.title)/\(part.name)", category: c, first: i == 0, name: part.name, rows: part.rows)
            }
        }
    }

    var body: some View {
        let shown = blocks
        Form {
            ForEach(shown) { block in
                Section {
                    ForEach(block.rows) { def in PreferenceRow(def: def) }
                } header: {
                    VStack(alignment: .leading, spacing: 10) {
                        // The category, big, once; then the part of it these rows belong to (Dock, Hot Corners…).
                        if block.first {
                            Label(block.category.title, systemImage: block.category.symbol)
                                .font(.title2.weight(.semibold)).foregroundStyle(.primary)
                                .padding(.top, 18)
                        }
                        HStack(spacing: 12) {
                            Text(block.name)
                            Spacer()
                            Group {
                                Text("This Mac")
                                Text("Saved").frame(width: PreferenceRow.savedColumn, alignment: .leading)
                            }
                            .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .profileFilterBar(visible: filter == .planned, selection: Binding(get: { profile }, set: { profile = $0 }), count: { name in
            PreferenceCatalog.all.filter { def in
                name.map { state.profiles[$0]?.preferences[def.id] != nil } ?? state.isPlanned(def)
            }.count
        })
        .overlay {
            if shown.isEmpty {
                ContentUnavailableView(filter == .open ? "Everything is saved" : "Nothing to show",
                                       systemImage: "checkmark.circle")
            }
        }
        .navigationTitle("All Settings")
        .toolbar { PageToolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: Binding(get: { filter }, set: { filter = $0; profile = nil })) {
                    ForEach(PreferencesView.Filter.allCases) { Text($0.title(simple: state.simpleMode)).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            ToolbarItem(placement: .primaryAction) { saveAllButton(shown.flatMap(\.rows)) }
        } }
        .onAppear { state.refreshLive() }
    }

    @ViewBuilder
    private func saveAllButton(_ defs: [PreferenceDef]) -> some View {
        let rows = defs.filter { !state.isPlanned($0) && state.isChangedHere($0) }
            .compactMap { def in state.liveValue(def).map { (def, $0) } }
        if !rows.isEmpty {
            if state.simpleMode {
                Button { state.set(rows, in: state.mainProfile) } label: {
                    Label("Save All (\(rows.count))", systemImage: "tray.and.arrow.down")
                }
                .labelStyle(.titleAndIcon)
            } else {
                Menu {
                    ForEach(state.profileNames, id: \.self) { name in
                        Button(state.label(of: name)) { state.set(rows, in: name) }
                    }
                } label: { Label("Add All (\(rows.count))", systemImage: "tray.and.arrow.down") }
                .labelStyle(.titleAndIcon)
            }
        }
    }
}
