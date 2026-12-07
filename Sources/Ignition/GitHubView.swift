import SwiftUI
import IgnitionCore

/// Tools and apps that come straight from a GitHub repository (neither Homebrew nor the App Store has them).
struct GitHubView: View {
    @EnvironmentObject var store: BrewStore
    @EnvironmentObject var state: AppState
    /// nil: This Mac (what is installed); a name: what that profile lists.
    @State private var scope: String?
    @State private var input = ""
    @State private var looking = false
    @State private var working: Set<String> = []
    /// What the last install or update of a tool said.
    @State private var notes: [String: String] = [:]
    @State private var receipts: [String: GitHubInstaller.Receipt] = [:]
    @State private var installed: Set<String> = []

    /// On This Mac the saved tools that are installed or wanted here; on a profile, what it lists.
    private func tools(in scope: String?) -> [GitHubTool] {
        let names = scope.map { [$0] } ?? state.layers + state.profileNames.filter { !state.layers.contains($0) }
        var byName: [String: GitHubTool] = [:]
        for name in names {
            for tool in state.profiles[name]?.packages.github ?? [] where byName[tool.name] == nil {
                if scope != nil || state.layers.contains(name) || installed.contains(tool.name) { byName[tool.name] = tool }
            }
        }
        return byName.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let shown = tools(in: scope)
        Form {
            Section {
                InfoBox("For what Homebrew and the App Store do not have. Only public repositories; add only ones you trust. Install what a tool depends on with Homebrew.")
                addRow
                ForEach(shown) { row($0) }
                if shown.isEmpty {
                    Text(scope == nil ? "Nothing from GitHub yet." : "Nothing saved yet.").foregroundStyle(.secondary)
                }
            } header: {
                Label("GitHub · \(shown.count)", systemImage: "chevron.left.slash.chevron.right")
            }
        }
        .formStyle(.grouped)
        .thisMacBar(selection: $scope, count: { tools(in: $0).count })
        .onAppear { if let name = scope, state.profiles[name] == nil { scope = nil } }
        .navigationTitle("From GitHub")
        .task(id: state.planFingerprint) { look() }
        .onChange(of: store.githubRemovals) { look() }
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { look() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .help("Check again what is installed on this Mac")
            }
        } }
    }

    private func look() {
        let installer = GitHubInstaller.standard
        receipts = installer.receipts()
        let all = state.profiles.values.flatMap(\.packages.github)
        installed = Set(all.filter { installer.installedPath($0) != nil }.map(\.name))
    }

    private var addRow: some View {
        let clean = input.trimmingCharacters(in: .whitespaces)
        return HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill").foregroundStyle(.secondary)
            LeftTextField(text: $input, prompt: "owner/repository, or the link of a file in it", onSubmit: {
                if let target = scope ?? state.layers.last ?? state.profileNames.first { add(clean, to: target) }
            })
            .frame(height: 20)
            if looking {
                ProgressView().controlSize(.small)
            } else if let scope {
                Button("Add") { add(clean, to: scope) }
                    .buttonStyle(.glass).fixedSize()
                    .disabled(clean.isEmpty)
            } else if state.simpleMode {
                Button("Save") { add(clean, to: state.mainProfile) }
                    .buttonStyle(.glass).fixedSize()
                    .disabled(clean.isEmpty)
            } else {
                Menu("Add to…") {
                    ForEach(state.profileNames, id: \.self) { name in
                        Button { add(clean, to: name) } label: {
                            Label(state.label(of: name), systemImage: state.symbol(of: name))
                        }
                    }
                }
                .menuStyle(.button).buttonStyle(.glass).fixedSize()
                .disabled(clean.isEmpty)
            }
        }
    }

    /// Looks the repository up before saving it, so a typo or a repository with nothing to install is told at once.
    private func add(_ text: String, to profile: String) {
        guard !text.isEmpty, !looking else { return }
        guard let parsed = GitHubTool.parse(text) else {
            state.errorMessage = "Type owner/repository, or paste a github.com link."
            return
        }
        looking = true
        Task {
            let found = await Task.detached { Result { try GitHubInstaller.standard.resolve(parsed) } }.value
            looking = false
            switch found {
            case .success(let tool):
                if let other = state.profiles.values.flatMap(\.packages.github).first(where: { $0.name == tool.name && $0.repo != tool.repo }) {
                    state.errorMessage = "\(tool.name) is already saved from \(other.repo). Remove that one first."
                    return
                }
                store.add(.github(tool), to: profile, state: state)
                input = ""
                look()
            case .failure(let error):
                state.errorMessage = error.localizedDescription
            }
        }
    }

    private func row(_ tool: GitHubTool) -> some View {
        let ref = PackageRef.github(tool)
        let here = installed.contains(tool.name)
        let detail = [tool.repo, tool.file ?? "latest release", receipts[tool.name]?.version, notes[tool.name]]
            .compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 10) {
            Image(systemName: "terminal.fill").frame(width: 22).foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 1) {
                Text(tool.name)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            PackagePills(ref: ref)
            if let page = tool.homepage {
                Link(destination: page) { Image(systemName: "safari") }.help("Open on GitHub")
            }
            if working.contains(tool.name) {
                ProgressView().controlSize(.small).frame(width: 52)
            } else {
                HStack(spacing: 8) {
                    Button { install(tool) } label: { Image(systemName: here ? "arrow.triangle.2.circlepath" : "arrow.down.to.line") }
                        .buttonStyle(.borderless)
                        .help(here ? "Get the newest version" : "Install")
                    if here { UninstallButton(ref: ref, assumeInstalled: true) } else { Color.clear.frame(width: 16, height: 1) }
                }
                .frame(width: 52, alignment: .leading)
            }
        }
        .padding(.vertical, 2)
    }

    private func install(_ tool: GitHubTool) {
        working.insert(tool.name)
        Task {
            let result = await Task.detached { Result { try GitHubInstaller.standard.install(tool) } }.value
            switch result {
            case .success(.installed): notes[tool.name] = "installed just now"
            case .success(.upToDate): notes[tool.name] = "up to date"
            case .failure(let error): state.errorMessage = "Could not install \(tool.name).\n\n" + error.localizedDescription
            }
            look()
            working.remove(tool.name)
        }
    }
}
