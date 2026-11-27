import XCTest
@testable import IgnitionCore

final class JetBrainsPluginsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("plugins-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Writes a jar (a zip) holding META-INF/plugin.xml.
    private func jar(_ path: URL, xml: String) throws {
        let work = folder.appendingPathComponent("work-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        try xml.write(to: work.appendingPathComponent("META-INF/plugin.xml"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "-r", path.path, "META-INF"]
        zip.currentDirectoryURL = work
        try zip.run()
        zip.waitUntilExit()
        try FileManager.default.removeItem(at: work)
    }

    func testReadsIdAndNameUnderIdeaPlugin() throws {
        // The id comes after a long change log whose text mentions other ids and names.
        let notes = String(repeating: "<li>fixed &lt;id&gt; handling</li>", count: 300)
        try jar(folder.appendingPathComponent("pokemon-progress/lib/pokemon-progress-2.2.1.jar"), xml: """
            <idea-plugin>
              <change-notes><![CDATA[<ul>\(notes)<id>not.this</id></ul>]]></change-notes>
              <id>com.kagof.pokeprogress</id>
              <name>Pokemon Progress</name>
              <depends>com.intellij.modules.platform</depends>
            </idea-plugin>
            """)
        // Its searchable options jar has no plugin.xml worth reading and is skipped.
        try jar(folder.appendingPathComponent("pokemon-progress/lib/pokemon-progress-2.2.1-searchableOptions.jar"),
                xml: "<idea-plugin><id>wrong</id></idea-plugin>")
        // A plugin that is a single jar, without an id: known by its name.
        try jar(folder.appendingPathComponent("SingleJar.jar"), xml: "<idea-plugin><name>Single Jar</name></idea-plugin>")
        // The IDE's own licensing plugin is not one you chose.
        try jar(folder.appendingPathComponent("marketplace/lib/marketplace.jar"),
                xml: "<idea-plugin><id>com.intellij.marketplace</id><name>JetBrains Marketplace Licensing</name></idea-plugin>")

        let found = JetBrainsPlugins.installed(in: folder.path)
        XCTAssertEqual(found, ["com.kagof.pokeprogress": "Pokemon Progress", "single jar": "Single Jar"])
    }

    func testEmptyOrMissingFolder() {
        XCTAssertEqual(JetBrainsPlugins.installed(in: folder.path), [:])
        XCTAssertEqual(JetBrainsPlugins.installed(in: folder.path + "/missing"), [:])
    }
}

final class JetBrainsToolTests: XCTestCase {
    func testIntelliJUsesItsPluginsFolder() throws {
        let tool = try XCTUnwrap(ExtensionTool.tool("idea"))
        XCTAssertTrue(tool.canListInstalled)
        XCTAssertFalse(tool.canUninstall)
        if case .jetbrains(let launcher) = tool.kind { XCTAssertEqual(launcher, "idea") } else { XCTFail("not a JetBrains IDE") }
    }
}

final class DotfileExcludeTests: XCTestCase {
    func testExcludeKeepsTheFileOrMovesTheLink() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("dots-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a/.zshrc"), b = root.appendingPathComponent("b/.zshrc")
        let home = root.appendingPathComponent("home/.zshrc")
        for url in [a, b, home] { try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
        try "from a".write(to: a, atomically: true, encoding: .utf8)
        try "from b".write(to: b, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: home, withDestinationURL: a)

        // Another profile has it: the link moves there.
        let entryA = DotfileEntry(relativePath: ".zshrc", profile: "a", source: a, destination: home, copy: false, state: .linked)
        try Dotfiles.exclude(entryA, fallback: b)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: home.path), b.path)
        XCTAssertFalse(fm.fileExists(atPath: a.path))

        // The last one: the file stays, as a real file.
        let entryB = DotfileEntry(relativePath: ".zshrc", profile: "b", source: b, destination: home, copy: false, state: .linked)
        try Dotfiles.exclude(entryB, fallback: nil)
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: home.path))
        XCTAssertEqual(try String(contentsOf: home, encoding: .utf8), "from b")
        XCTAssertFalse(fm.fileExists(atPath: b.path))
    }
}
