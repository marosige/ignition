import SwiftUI
import AppKit
import IgnitionCore

extension BrewStore {
    /// Every VS Code extension that matters here: the ones installed on this Mac plus the ones any profile lists.
    /// A profile's own spelling (ids are case-insensitive) wins over the lowercase one from `code --list-extensions`.
    func vscodeNames(state: AppState) -> [String] {
        var byKey: [String: String] = [:]
        for id in vscodeInstalled where !id.isEmpty { byKey[id.lowercased()] = id }
        for profile in state.profiles.values {
            for entry in profile.packages.vscode { byKey[entry.name.lowercased()] = entry.name }
        }
        return byKey.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// VS Code is in a profile or on this Mac: the Extensions page is worth showing.
    func vscodeRelevant(state: AppState) -> Bool {
        if vscodeAvailable { return true }
        return state.profiles.values.contains { $0.packages.casks.contains { $0.name == "visual-studio-code" } }
    }
}

/// VS Code extensions: what this Mac has, what the profiles list, and which profile asks for which.
struct VSCodeExtensionsView: View {
    @EnvironmentObject var store: BrewStore
    @EnvironmentObject var state: AppState
    @State private var newID = ""
    @State private var installing: Set<String> = []

    var body: some View {
        let names = store.vscodeNames(state: state)
        Form {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle.fill").foregroundStyle(.secondary)
                    LeftTextField(text: $newID, prompt: "publisher.extension-id",
                                  onSubmit: { addToFirstProfile() })
                        .frame(height: 20)
                    Menu("Add to…") {
                        ForEach(state.profileNames, id: \.self) { name in
                            Button { add(to: name) } label: {
                                Label(name.capitalized, systemImage: state.icon(of: name) ?? "square.stack.3d.up")
                            }
                        }
                    }
                    .menuStyle(.button).buttonStyle(.glass).fixedSize()
                    .disabled(cleanID.isEmpty)
                }
            } footer: {
                Text("Use the full id from the Marketplace, publisher first, like ms-python.python. Apply installs the extensions of the profiles on this Mac.")
            }
            Section {
                ForEach(names, id: \.self) { name in row(name) }
                if names.isEmpty {
                    Text("No extensions installed or listed yet.").foregroundStyle(.secondary)
                }
            } header: {
                Text("\(names.count) extension\(names.count == 1 ? "" : "s")")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("VS Code Extensions")
        .task { await store.refreshEverything() }
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await store.refreshEverything() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            }
        } }
    }

    private var cleanID: String { newID.trimmingCharacters(in: .whitespaces) }

    private func add(to profile: String) {
        guard !cleanID.isEmpty else { return }
        store.add(.vscode(cleanID), to: profile, state: state)
        newID = ""
    }

    private func addToFirstProfile() {
        if let target = state.layers.last ?? state.profileNames.first { add(to: target) }
    }

    private func row(_ name: String) -> some View {
        let installed = store.isInstalled(.vscode(name))
        return HStack(spacing: 10) {
            Image(systemName: "chevron.left.forwardslash.chevron.right").frame(width: 22).foregroundStyle(.blue)
            Text(name)
            Spacer()
            if installed {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Installed in VS Code")
            } else if installing.contains(name) {
                ProgressView().controlSize(.small)
            } else {
                Button("Install") {
                    installing.insert(name)
                    Task {
                        _ = await Task.detached { Shell.run("code", ["--install-extension", name]) }.value
                        await store.refreshEverything()
                        installing.remove(name)
                    }
                }
                .buttonStyle(.glass).controlSize(.small)
                .disabled(!store.vscodeAvailable)
            }
            PackagePills(ref: .vscode(name))
            if installed { UninstallButton(ref: .vscode(name), assumeInstalled: true) }
        }
        .padding(.vertical, 2)
    }
}
