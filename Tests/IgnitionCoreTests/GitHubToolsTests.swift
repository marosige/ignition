import XCTest
@testable import IgnitionCore

final class GitHubToolsTests: XCTestCase {

    private var root: URL!
    private var files: [String: Data] = [:]

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("github-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("link"), withIntermediateDirectories: true)
        files = [:]
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var installer: GitHubInstaller {
        GitHubInstaller(
            home: root.appendingPathComponent("home"),
            receiptsFile: root.appendingPathComponent("receipts.json"),
            backups: root.appendingPathComponent("backups"),
            linkDirectory: root.appendingPathComponent("link"),
            fetch: { [files] url in
                guard let data = files[url.absoluteString] else { throw GitHubError("404 \(url.absoluteString)") }
                return data
            },
            trash: { try FileManager.default.removeItem(at: $0) })
    }

    private let raw = "https://raw.githubusercontent.com/marosige/adbutil/HEAD/adbutil.sh"
    private var adbutil: GitHubTool { GitHubTool(repo: "marosige/adbutil", file: "adbutil.sh") }
    private var command: URL { root.appendingPathComponent("home/bin/adbutil") }

    // MARK: Input

    func testParse() {
        XCTAssertEqual(GitHubTool.parse("marosige/adbutil"), GitHubTool(repo: "marosige/adbutil"))
        XCTAssertEqual(GitHubTool.parse(" https://github.com/marosige/adbutil.git ")?.repo, "marosige/adbutil")
        XCTAssertEqual(GitHubTool.parse("https://github.com/marosige/adbutil/blob/main/adbutil.sh"),
                       GitHubTool(repo: "marosige/adbutil", name: "adbutil", file: "adbutil.sh", ref: "main"))
        XCTAssertEqual(GitHubTool.parse("https://raw.githubusercontent.com/marosige/adbutil/refs/heads/main/adbutil.sh"),
                       GitHubTool(repo: "marosige/adbutil", file: "adbutil.sh", ref: "main"))
        XCTAssertNil(GitHubTool.parse("adbutil"))
        XCTAssertNil(GitHubTool.parse("https://example.com/a/b"))
        XCTAssertNil(GitHubTool.parse("owner/repo/blob/main/../x"))
    }

    func testUnsafeEntriesAreRefused() {
        XCTAssertFalse(GitHubTool(repo: "a/b", name: "../x").isValid)
        XCTAssertFalse(GitHubTool(repo: "a/b", name: ".zshrc").isValid)
        XCTAssertFalse(GitHubTool(repo: "a/..").isValid)
        XCTAssertFalse(GitHubTool(repo: "a/b", name: "x", file: "../x").isValid)
        XCTAssertThrowsError(try installer.install(GitHubTool(repo: "a/b", name: "../x")))
    }

    // MARK: Profile

    func testProfileKeepsAndMergesGitHubTools() throws {
        var base = Profile()
        base.packages.github = [adbutil]
        var work = Profile()
        work.packages.github = [GitHubTool(repo: "other/adbutil"), GitHubTool(repo: "a/b")]
        XCTAssertFalse(base.packages.isEmpty)
        let read = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(base))
        XCTAssertEqual(read.packages.github, [adbutil])
        XCTAssertEqual(Profile.merged([base, work]).packages.github.map(\.repo), ["marosige/adbutil", "a/b"])
    }

    // MARK: Release downloads

    func testPickReleaseAsset() {
        let names = ["tool-linux-arm64.tar.gz", "tool-darwin-x86_64.tar.gz", "tool-darwin-arm64.tar.gz",
                     "tool-windows.zip", "checksums.txt", "tool.dmg"]
        XCTAssertEqual(ReleaseAsset.pick(names, arch: "arm64"), "tool-darwin-arm64.tar.gz")
        XCTAssertEqual(ReleaseAsset.pick(names, arch: "x86_64"), "tool-darwin-x86_64.tar.gz")
        XCTAssertEqual(ReleaseAsset.pick(["App.zip"], arch: "arm64"), "App.zip")
        XCTAssertNil(ReleaseAsset.pick(["tool-linux", "tool.dmg", "tool-x86_64.zip"], arch: "arm64"))
    }

    // MARK: Finding the file

    func testResolveFindsTheScriptNamedLikeTheRepository() throws {
        files["https://api.github.com/repos/marosige/adbutil/releases"] = Data("[]".utf8)
        files["https://api.github.com/repos/marosige/adbutil/contents"] = Data(
            #"[{"name":"README.md","type":"file"},{"name":"adbutil.sh","type":"file"},{"name":"assets","type":"dir"}]"#.utf8)
        XCTAssertEqual(try installer.resolve(GitHubTool(repo: "marosige/adbutil")), adbutil)
    }

    // MARK: Install, update, uninstall

    func testInstallUpdateAndUninstallAScript() throws {
        files[raw] = Data("#!/usr/bin/env bash\necho 1\n".utf8)
        XCTAssertNil(installer.installedPath(adbutil))
        guard case .installed = try installer.install(adbutil) else { return XCTFail("not installed") }
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: command.path))
        XCTAssertEqual(installer.installedPath(adbutil), command.path)
        let link = root.appendingPathComponent("link/adbutil")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), command.path)
        guard case .upToDate = try installer.install(adbutil) else { return XCTFail("installed again") }

        files[raw] = Data("#!/usr/bin/env bash\necho 2\n".utf8)
        guard case .installed = try installer.install(adbutil) else { return XCTFail("not updated") }
        XCTAssertEqual(try Data(contentsOf: command), files[raw])

        try installer.uninstall(adbutil)
        XCTAssertNil(installer.installedPath(adbutil))
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))
        XCTAssertTrue(installer.receipts().isEmpty)
    }

    func testAReplacedFileIsBackedUp() throws {
        try FileManager.default.createDirectory(at: command.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: command)
        files[raw] = Data("#!/bin/sh\n".utf8)
        try installer.install(adbutil)
        let backups = root.appendingPathComponent("backups")
        let folder = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: backups.path).first)
        XCTAssertEqual(try Data(contentsOf: backups.appendingPathComponent(folder + "/adbutil")), Data("mine".utf8))
    }

    func testAPageThatIsNotAProgramIsNotInstalled() {
        files[raw] = Data("<!DOCTYPE html>".utf8)
        XCTAssertThrowsError(try installer.install(adbutil))
        XCTAssertNil(installer.installedPath(adbutil))
    }

    func testInstallFromAReleaseArchive() throws {
        let source = root.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: source.appendingPathComponent("tool"))
        let archive = root.appendingPathComponent("tool.tar.gz")
        XCTAssertTrue(Shell.run("/usr/bin/tar", ["-czf", archive.path, "-C", source.path, "tool"]).ok)
        files["https://api.github.com/repos/a/tool/releases"] = Data("""
        [{"tag_name":"v1","draft":false,"prerelease":false,
          "assets":[{"name":"tool.tar.gz","browser_download_url":"https://github.com/a/tool/releases/download/v1/tool.tar.gz"}]}]
        """.utf8)
        files["https://github.com/a/tool/releases/download/v1/tool.tar.gz"] = try Data(contentsOf: archive)
        let tool = GitHubTool(repo: "a/tool")
        XCTAssertEqual(try installer.install(tool), .installed("v1"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: root.appendingPathComponent("home/bin/tool").path))
        XCTAssertEqual(try installer.install(tool), .upToDate("v1"))
    }
}
