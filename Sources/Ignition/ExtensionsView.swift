import SwiftUI
import AppKit
import IgnitionCore

extension BrewStore {
    /// Only tools that are on this Mac or that a profile asks for get a section.
    func relevantTools(state: AppState) -> [ExtensionTool] {
        ExtensionTool.all.filter { tool in
            if tool.id == "vscode" && vscodeAvailable { return true }
            if toolsInstalled.contains(tool.id) { return true }
            return state.profiles.values.contains { profile in
                !profile.packages.extensionList(for: tool).isEmpty
                    || profile.packages.casks.contains { tool.casks.contains($0.name) }
            }
        }
    }
}

/// Extensions and plugins of the tools you use, one section per tool.
struct ExtensionsView: View {
    @EnvironmentObject var store: BrewStore
    @EnvironmentObject var state: AppState
    @State private var newIDs: [String: String] = [:]
    @State private var installing: Set<String> = []
    @State private var done: Set<String> = []
    @State private var selectedID = "vscode"
    /// nil: This Mac (what is installed); a name: what that profile lists.
    @State private var scope: String?

    /// What the list shows for a tool: on This Mac what is installed (for tools that cannot say, what the profiles
    /// on this Mac list); on a profile, what it lists.
    private func names(_ tool: ExtensionTool, in scope: String?) -> [String] {
        if let scope {
            let list = state.profiles[scope]?.packages.extensionList(for: tool) ?? []
            return list.map(\.name).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        if tool.canListInstalled {
            // The tools report lowercased ids; a profile's own spelling wins, so the row matches what it saved.
            let installed = tool.id == "vscode" ? store.vscodeInstalled : (store.pluginsInstalled[tool.id] ?? [])
            var byKey: [String: String] = [:]
            for id in installed where !id.isEmpty { byKey[id.lowercased()] = id }
            for profile in state.profiles.values {
                for entry in profile.packages.extensionList(for: tool) where byKey[entry.name.lowercased()] != nil {
                    byKey[entry.name.lowercased()] = entry.name
                }
            }
            return byKey.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        var byKey: [String: String] = [:]
        for name in state.layers {
            for entry in state.profiles[name]?.packages.extensionList(for: tool) ?? [] { byKey[entry.name.lowercased()] = entry.name }
        }
        return byKey.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// The tool whose extensions are shown: the chosen one, else the first there is.
    private func current(_ tools: [ExtensionTool]) -> ExtensionTool? {
        tools.first { $0.id == selectedID } ?? tools.first
    }

    /// Installed extensions of the tool that no profile lists yet.
    private func unsaved(_ tool: ExtensionTool) -> [PackageRef] {
        guard tool.canListInstalled else { return [] }
        return names(tool, in: nil).map { ref(tool, $0) }
            .filter { store.isInstalled($0) && !store.isInAnyProfile($0, state: state) }
    }

    var body: some View {
        let tools = store.relevantTools(state: state)
        let shown = current(tools)
        Form {
            if tools.isEmpty {
                Section {
                    Text("No editor with extensions found. Install VS Code, Cursor, IntelliJ IDEA or Android Studio to see its extensions here.")
                        .foregroundStyle(.secondary)
                }
            }
            if let shown { section(shown) }
        }
        .formStyle(.grouped)
        .thisMacBar(selection: $scope, count: { name in shown.map { names($0, in: name).count } ?? 0 })
        .onAppear { if let name = scope, state.profiles[name] == nil { scope = nil } }
        .navigationTitle("Extensions")
        .task { await store.refreshIfStale() }
        .toolbar { PageToolbar {
            if tools.count > 1 {
                ToolbarItem(placement: .principal) {
                    Picker("Tool", selection: Binding(get: { shown?.id ?? selectedID }, set: { selectedID = $0 })) {
                        ForEach(tools) { Text($0.title).tag($0.id) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            if scope == nil, let shown, !unsaved(shown).isEmpty {
                ToolbarItem(placement: .primaryAction) { saveAllButton(unsaved(shown).map { $0 }) }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await store.refreshEverything() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .help("Check again what is installed on this Mac")
            }
        } }
    }

    @ViewBuilder
    private func saveAllButton(_ refs: [PackageRef]) -> some View {
        if state.simpleMode {
            Button { Task { await store.saveAll(refs, to: state.mainProfile, state: state) } } label: {
                Label("Save All (\(refs.count))", systemImage: "tray.and.arrow.down")
            }
            .labelStyle(.titleAndIcon)
            .help("Save the extensions that are installed but not saved yet")
        } else {
            Menu {
                ForEach(state.profileNames, id: \.self) { name in
                    Button(state.label(of: name)) { Task { await store.saveAll(refs, to: name, state: state) } }
                }
            } label: {
                Label("Add All (\(refs.count))", systemImage: "tray.and.arrow.down")
            }
            .labelStyle(.titleAndIcon)
            .help("Add the installed extensions that no profile has to a profile")
        }
    }

    // MARK: Sections

    @ViewBuilder
    private func section(_ tool: ExtensionTool) -> some View {
        let names = names(tool, in: scope)
        let present = store.toolsInstalled.contains(tool.id) || (tool.id == "vscode" && store.vscodeAvailable)
        Section {
            // What to know about this tool comes first, under its title.
            if !present {
                InfoBox("\(tool.title) is not installed on this Mac. Apply installs its extensions once it is.")
            } else if !tool.canUninstall {
                InfoBox("This Mac lists the plugins installed in \(tool.title). Ignition installs the ones a profile lists; remove a plugin in \(tool.title) itself.")
            }
            addRow(tool)
            ForEach(names, id: \.self) { name in row(tool, name, toolPresent: present) }
            if names.isEmpty {
                Text(scope == nil ? "Nothing installed yet." : "No extensions saved yet.").foregroundStyle(.secondary)
            }
        } header: {
            Label("\(tool.title) · \(names.count)", systemImage: tool.symbol)
        }
    }

    private func addRow(_ tool: ExtensionTool) -> some View {
        let binding = Binding(get: { newIDs[tool.id] ?? "" }, set: { newIDs[tool.id] = $0 })
        let clean = (newIDs[tool.id] ?? "").trimmingCharacters(in: .whitespaces)
        return HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill").foregroundStyle(.secondary)
            LeftTextField(text: binding, prompt: tool.idHint, onSubmit: {
                if let target = scope ?? state.layers.last ?? state.profileNames.first { add(tool, clean, to: target) }
            })
            .frame(height: 20)
            if let scope {
                Button("Add") { add(tool, clean, to: scope) }
                    .buttonStyle(.glass).fixedSize()
                    .disabled(clean.isEmpty)
            } else if state.simpleMode {
                Button("Save") { add(tool, clean, to: state.mainProfile) }
                    .buttonStyle(.glass).fixedSize()
                    .disabled(clean.isEmpty)
            } else {
                Menu("Add to…") {
                    ForEach(state.profileNames, id: \.self) { name in
                        Button { add(tool, clean, to: name) } label: {
                            Label(state.label(of: name), systemImage: state.symbol(of: name))
                        }
                    }
                }
                .menuStyle(.button).buttonStyle(.glass).fixedSize()
                .disabled(clean.isEmpty)
            }
        }
    }

    private func ref(_ tool: ExtensionTool, _ name: String) -> PackageRef {
        tool.id == "vscode" ? .vscode(name) : .plugin(tool.id, name)
    }

    private func add(_ tool: ExtensionTool, _ id: String, to profile: String) {
        guard !id.isEmpty else { return }
        store.add(ref(tool, id), to: profile, state: state)
        newIDs[tool.id] = ""
    }

    private func row(_ tool: ExtensionTool, _ name: String, toolPresent: Bool) -> some View {
        let r = ref(tool, name)
        let key = tool.id + ":" + name
        let installed = store.isInstalled(r) || done.contains(key)
        // JetBrains plugins have a name besides their id ("Mercurial" for hg4idea): the name, with the id under it.
        let title = store.pluginTitles[tool.id]?[name.lowercased()].flatMap { $0.lowercased() == name.lowercased() ? nil : $0 }
        return HStack(spacing: 10) {
            Image(systemName: tool.symbol).frame(width: 22).foregroundStyle(.blue)
            if let title {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(name).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            } else {
                Text(name)
            }
            Spacer()
            PackagePills(ref: r)
            // One fixed column at the end: uninstall for what is installed, install for what is missing.
            Group {
                if installing.contains(key) {
                    ProgressView().controlSize(.small)
                } else if installed {
                    if tool.canUninstall { UninstallButton(ref: r, assumeInstalled: true) } else { Color.clear }
                } else {
                    Button {
                        installing.insert(key)
                        Task {
                            let result = await Task.detached { tool.install(name) }.value
                            if result.ok { done.insert(key) }
                            else { state.errorMessage = "Could not install \(name) in \(tool.title).\n\n" + String(result.combined.suffix(500)) }
                            await store.refreshEverything()
                            installing.remove(key)
                        }
                    } label: { Image(systemName: "arrow.down.to.line") }
                    .buttonStyle(.borderless)
                    .help("Install in \(tool.title)")
                    .disabled(!toolPresent)
                }
            }
            .frame(width: 24)
        }
        .padding(.vertical, 2)
    }
}
