import SwiftUI
import AppKit
import IgnitionCore

extension BrewStore {
    /// Every extension of a tool that matters here: the ones installed (when the tool can say) plus the ones
    /// any profile lists. A profile's own spelling wins (ids are case-insensitive).
    func extensionNames(for tool: ExtensionTool, state: AppState) -> [String] {
        var byKey: [String: String] = [:]
        let installed = tool.id == "vscode" ? vscodeInstalled : (pluginsInstalled[tool.id] ?? [])
        for id in installed where !id.isEmpty { byKey[id.lowercased()] = id }
        for profile in state.profiles.values {
            for entry in profile.packages.extensionList(for: tool) { byKey[entry.name.lowercased()] = entry.name }
        }
        return byKey.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func vscodeNames(state: AppState) -> [String] {
        extensionNames(for: ExtensionTool.all[0], state: state)
    }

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

    var body: some View {
        let tools = store.relevantTools(state: state)
        Form {
            if tools.isEmpty {
                Section {
                    Text("Nothing here yet. Install VS Code, Cursor, IntelliJ IDEA or Android Studio, or put one in a profile, and its extensions show up in this list.")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(tools) { tool in section(tool) }
        }
        .formStyle(.grouped)
        .navigationTitle("Extensions")
        .task { await store.refreshEverything() }
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await store.refreshEverything() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .help("Check again what is installed on this Mac")
            }
        } }
    }

    // MARK: Sections

    @ViewBuilder
    private func section(_ tool: ExtensionTool) -> some View {
        let names = store.extensionNames(for: tool, state: state)
        let present = store.toolsInstalled.contains(tool.id) || (tool.id == "vscode" && store.vscodeAvailable)
        Section {
            addRow(tool)
            ForEach(names, id: \.self) { name in row(tool, name, toolPresent: present) }
            if names.isEmpty {
                Text("No extensions installed or listed yet.").foregroundStyle(.secondary)
            }
        } header: {
            Label("\(tool.title) · \(names.count)", systemImage: tool.symbol)
        } footer: {
            if !present {
                Text("\(tool.title) is not installed on this Mac. Its extensions are installed by Apply once it is.")
            } else if !tool.canListInstalled {
                Text("\(tool.title) cannot tell Ignition which plugins it has, so use Install on a plugin to add it (it does nothing if it is already there). Remove plugins inside the app.")
            }
        }
    }

    private func addRow(_ tool: ExtensionTool) -> some View {
        let binding = Binding(get: { newIDs[tool.id] ?? "" }, set: { newIDs[tool.id] = $0 })
        let clean = (newIDs[tool.id] ?? "").trimmingCharacters(in: .whitespaces)
        return HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill").foregroundStyle(.secondary)
            LeftTextField(text: binding, prompt: tool.idHint, onSubmit: {
                if let target = state.layers.last ?? state.profileNames.first { add(tool, clean, to: target) }
            })
            .frame(height: 20)
            if state.simpleMode {
                Button("Save") { add(tool, clean, to: state.mainProfile) }
                    .buttonStyle(.glass).fixedSize()
                    .disabled(clean.isEmpty)
            } else {
                Menu("Add to…") {
                    ForEach(state.profileNames, id: \.self) { name in
                        Button { add(tool, clean, to: name) } label: {
                            Label(state.label(of: name), systemImage: state.icon(of: name) ?? "square.stack.3d.up")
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
        let installed = tool.canListInstalled ? store.isInstalled(r) : done.contains(key)
        return HStack(spacing: 10) {
            Image(systemName: tool.symbol).frame(width: 22).foregroundStyle(.blue)
            Text(name)
            Spacer()
            PackagePills(ref: r)
            // One fixed column at the end: uninstall for what is installed, install for what is missing.
            Group {
                if installing.contains(key) {
                    ProgressView().controlSize(.small)
                } else if installed {
                    if tool.canListInstalled { UninstallButton(ref: r, assumeInstalled: true) } else { Color.clear }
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
