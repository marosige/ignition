import Foundation

/// An app that takes extensions or plugins and has a command line to manage them.
public struct ExtensionTool: Identifiable, Hashable {
    public enum Kind: Hashable {
        /// VS Code and its relatives: `<cli> --install-extension id`, `--list-extensions`.
        case vscodeFamily(cli: String)
        /// JetBrains IDEs: `<app>/Contents/MacOS/<launcher> installPlugins id`. They cannot list what is installed.
        case jetbrains(launcher: String)
    }

    public let id: String
    public let title: String
    public let symbol: String
    public let kind: Kind
    /// Where the app usually lives.
    public let appPaths: [String]
    /// Homebrew casks that install it (a profile listing one means the tool is wanted).
    public let casks: [String]
    /// What the id looks like, for the add field.
    public let idHint: String

    public static let all: [ExtensionTool] = [
        ExtensionTool(id: "vscode", title: "VS Code", symbol: "chevron.left.forwardslash.chevron.right",
                      kind: .vscodeFamily(cli: "code"), appPaths: ["/Applications/Visual Studio Code.app"],
                      casks: ["visual-studio-code"], idHint: "publisher.extension-id"),
        ExtensionTool(id: "cursor", title: "Cursor", symbol: "cursorarrow.rays",
                      kind: .vscodeFamily(cli: "cursor"), appPaths: ["/Applications/Cursor.app"],
                      casks: ["cursor"], idHint: "publisher.extension-id"),
        ExtensionTool(id: "vscodium", title: "VSCodium", symbol: "chevron.left.forwardslash.chevron.right",
                      kind: .vscodeFamily(cli: "codium"), appPaths: ["/Applications/VSCodium.app"],
                      casks: ["vscodium"], idHint: "publisher.extension-id"),
        ExtensionTool(id: "idea", title: "IntelliJ IDEA", symbol: "hammer",
                      kind: .jetbrains(launcher: "idea"),
                      appPaths: ["/Applications/IntelliJ IDEA.app", "/Applications/IntelliJ IDEA CE.app",
                                 "/Applications/IntelliJ IDEA Ultimate.app", "/Applications/IntelliJ IDEA Community Edition.app"],
                      casks: ["intellij-idea", "intellij-idea-ce"], idHint: "plugin id, e.g. org.jetbrains.kotlin"),
        ExtensionTool(id: "androidstudio", title: "Android Studio", symbol: "smartphone",
                      kind: .jetbrains(launcher: "studio"), appPaths: ["/Applications/Android Studio.app"],
                      casks: ["android-studio"], idHint: "plugin id, e.g. org.jetbrains.kotlin"),
    ]

    public static func tool(_ id: String) -> ExtensionTool? { all.first { $0.id == id } }

    public var canListInstalled: Bool {
        if case .vscodeFamily = kind { return true } else { return false }
    }

    /// The app, if it is on this Mac.
    public var appPath: String? { appPaths.first { FileManager.default.fileExists(atPath: $0) } }

    /// The command that manages extensions (nil when the app or its command line is missing).
    public var command: String? {
        switch kind {
        case .vscodeFamily(let cli):
            return Shell.which(cli) ? cli : nil
        case .jetbrains(let launcher):
            guard let app = appPath else { return nil }
            let path = app + "/Contents/MacOS/" + launcher
            return FileManager.default.isExecutableFile(atPath: path) ? path : nil
        }
    }

    public var isInstalled: Bool { appPath != nil || command != nil }

    /// Installed extension ids, lowercased (nil when this tool cannot say).
    public func listInstalled() -> Set<String>? {
        guard case .vscodeFamily = kind, let command else { return canListInstalled ? [] : nil }
        return Set(Shell.run(command, ["--list-extensions"]).out.lowercased()
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    public func install(_ extensionID: String, log: ((String) -> Void)? = nil) -> ShellResult {
        guard let command else { return ShellResult(status: 127, out: "", err: "\(title) command line not found.") }
        switch kind {
        case .vscodeFamily: return Shell.run(command, ["--install-extension", extensionID], onLine: log)
        case .jetbrains: return Shell.run(command, ["installPlugins", extensionID], onLine: log)
        }
    }

    /// Only the VS Code family can uninstall from the command line.
    public func uninstall(_ extensionID: String) -> ShellResult? {
        guard case .vscodeFamily = kind, let command else { return nil }
        return Shell.run(command, ["--uninstall-extension", extensionID])
    }
}

extension Packages {
    /// The extension ids a profile lists for a tool.
    public func extensionList(for tool: ExtensionTool) -> [PackageEntry] {
        tool.id == "vscode" ? vscode : (extensions[tool.id] ?? [])
    }

    public mutating func setExtensionList(_ list: [PackageEntry], for tool: ExtensionTool) {
        if tool.id == "vscode" { vscode = list } else { extensions[tool.id] = list.isEmpty ? nil : list }
    }
}
