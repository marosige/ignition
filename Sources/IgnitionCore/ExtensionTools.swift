import Foundation

/// An app that takes extensions or plugins and has a command line to manage them.
public struct ExtensionTool: Identifiable, Hashable {
    public enum Kind: Hashable {
        /// VS Code and its relatives: `<cli> --install-extension id`, `--list-extensions`.
        case vscodeFamily(cli: String)
        /// JetBrains IDEs: `<app>/Contents/MacOS/<launcher> installPlugins id`. Their command line cannot list or remove
        /// plugins; what is installed is read from the IDE's plugins folder (see `pluginsFolder`).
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

    /// Every tool can say what is installed: the VS Code family through its command line, JetBrains IDEs from their
    /// plugins folder.
    public var canListInstalled: Bool { true }

    /// Only the VS Code family can remove an extension (JetBrains IDEs: inside the IDE).
    public var canUninstall: Bool {
        if case .vscodeFamily = kind { return true } else { return false }
    }

    /// Where a JetBrains IDE keeps the plugins you installed: `~/Library/Application Support/<vendor>/<data folder>/plugins`,
    /// the folder named in the app's product-info.json (Android Studio: Google/AndroidStudio2026.1.2). Folders of older
    /// versions stay behind after an update, so the app says which one is in use.
    public var pluginsFolder: String? {
        guard case .jetbrains = kind, let app = appPath,
              let data = FileManager.default.contents(atPath: app + "/Contents/Resources/product-info.json"),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vendor = info["productVendor"] as? String, let folder = info["dataDirectoryName"] as? String,
              !vendor.isEmpty, !folder.isEmpty else { return nil }
        return AppPaths.home + "/Library/Application Support/\(vendor)/\(folder)/plugins"
    }

    /// The app, if it is on this Mac: in /Applications, or in ~/Applications (where JetBrains Toolbox puts the IDEs).
    public var appPath: String? {
        let home = AppPaths.home + "/Applications/"
        let places = appPaths + appPaths.map { home + ($0 as NSString).lastPathComponent }
        return places.first { FileManager.default.fileExists(atPath: $0) }
    }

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
        listInstalledWithNames().map { Set($0.keys) }
    }

    /// Installed extensions: id (lowercased) to the name to show (the id itself where the tool has no other).
    public func listInstalledWithNames() -> [String: String]? {
        switch kind {
        case .vscodeFamily:
            guard let command else { return [:] }
            let ids = Shell.run(command, ["--list-extensions"]).out.lowercased()
                .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return Dictionary(ids.map { ($0, $0) }, uniquingKeysWith: { a, _ in a })
        case .jetbrains:
            guard appPath != nil else { return nil }
            guard let folder = pluginsFolder else { return [:] }
            return JetBrainsPlugins.installed(in: folder)
        }
    }

    public func install(_ extensionID: String, log: ((String) -> Void)? = nil) -> ShellResult {
        guard let command else { return ShellResult(status: 127, out: "", err: "\(title) command line not found.") }
        switch kind {
        case .vscodeFamily: return Shell.run(command, ["--install-extension", extensionID], onLine: log)
        case .jetbrains: return Shell.run(command, ["installPlugins", extensionID], onLine: log)
        }
    }

    /// Only the VS Code family can uninstall from the command line (see `canUninstall`).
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

/// The plugins installed in a JetBrains IDE, read from its plugins folder: each plugin is a folder (or a single jar)
/// whose jar holds META-INF/plugin.xml with the plugin's id and name.
enum JetBrainsPlugins {
    /// Plugins the IDE installs for itself, not ones you chose.
    static let own: Set<String> = ["com.intellij.marketplace"]

    private static let lock = NSLock()
    /// What was read from each jar, kept while the jar does not change (the lists are read often).
    nonisolated(unsafe) private static var cache: [String: (date: Date, plugin: (id: String, name: String)?)] = [:]

    /// id (lowercased) to name.
    static func installed(in folder: String) -> [String: String] {
        let fm = FileManager.default
        var out: [String: String] = [:]
        for entry in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where !entry.hasPrefix(".") {
            let path = folder + "/" + entry
            let jars: [String]
            if entry.hasSuffix(".jar") {
                jars = [path]
            } else {
                let lib = path + "/lib"
                let all = ((try? fm.contentsOfDirectory(atPath: lib)) ?? []).filter { $0.hasSuffix(".jar") && !$0.contains("searchableOptions") }
                // The plugin's own jar is usually named after its folder: try that first.
                jars = (all.filter { $0.hasPrefix(entry) } + all.filter { !$0.hasPrefix(entry) }).map { lib + "/" + $0 }
            }
            for jar in jars {
                guard let plugin = plugin(inJar: jar) else { continue }
                if !own.contains(plugin.id) { out[plugin.id.lowercased()] = plugin.name }
                break
            }
        }
        return out
    }

    private static func plugin(inJar jar: String) -> (id: String, name: String)? {
        let date = (try? FileManager.default.attributesOfItem(atPath: jar))?[.modificationDate] as? Date ?? .distantPast
        lock.lock()
        if let hit = cache[jar], hit.date == date { lock.unlock(); return hit.plugin }
        lock.unlock()
        let xml = Shell.run("/usr/bin/unzip", ["-p", jar, "META-INF/plugin.xml"])
        let found = xml.ok ? PluginXML.read(xml.out) : nil
        lock.lock(); cache[jar] = (date, found); lock.unlock()
        return found
    }
}

/// Reads the id and name of a plugin.xml: the `id` and `name` right under `idea-plugin` (descriptions and change notes
/// further down may hold anything). A plugin without an id is known by its name.
private final class PluginXML: NSObject, XMLParserDelegate {
    private var depth = 0
    private var current: String?
    private var text = ""
    private var id: String?
    private var name: String?

    static func read(_ xml: String) -> (id: String, name: String)? {
        guard let data = xml.data(using: .utf8), !data.isEmpty else { return nil }
        let reader = PluginXML()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        let id = (reader.id ?? reader.name)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id, !id.isEmpty else { return nil }
        let name = reader.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (id, (name?.isEmpty ?? true) ? id : name!)
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        depth += 1
        if depth == 2, element == "id" || element == "name" { current = element; text = "" }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if current != nil { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        if depth == 2, let field = current, field == element {
            if field == "id", id == nil { id = text }
            if field == "name", name == nil { name = text }
            current = nil
            if id != nil, name != nil { parser.abortParsing() }
        }
        depth -= 1
    }
}
