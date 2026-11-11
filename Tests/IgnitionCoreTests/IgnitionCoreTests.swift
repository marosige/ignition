import XCTest
@testable import IgnitionCore

final class IgnitionCoreTests: XCTestCase {
    func testCatalogIDsAreUnique() {
        let ids = PreferenceCatalog.all.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func testMergeLaterProfileWins() {
        var base = Profile()
        base.preferences["dock.tilesize"] = .int(32)
        base.packages.casks = [PackageEntry(name: "fork")]
        var work = Profile()
        work.preferences["dock.tilesize"] = .int(48)
        work.packages.casks = [PackageEntry(name: "fork"), PackageEntry(name: "figma")]
        let merged = Profile.merged([base, work])
        XCTAssertEqual(merged.preferences["dock.tilesize"], .int(48))
        XCTAssertEqual(merged.packages.casks.map(\.name), ["fork", "figma"])
    }

    func testRepositoryNormalization() {
        XCTAssertEqual(GitSync.normalize("marosige/private"), "https://github.com/marosige/private.git")
        XCTAssertEqual(GitSync.normalize("https://github.com/a/b"), "https://github.com/a/b.git")
    }

    func testSeedProfilesDecodeAndReferenceKnownPreferences() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("seed/ignition/profiles")
        for name in ["base", "personal", "work"] {
            let data = try Data(contentsOf: root.appendingPathComponent("\(name)/profile.json"))
            let profile = try ConfigStore.profile(from: data)
            for id in profile.preferences.keys {
                XCTAssertNotNil(PreferenceCatalog.byID[id], "\(name): unknown preference \(id)")
            }
            // Saving what was read must not change the file: this is the exact on-disk format.
            let written = try ConfigStore.encoder.encode(profile)
            XCTAssertEqual(try ConfigStore.profile(from: written), profile, "\(name) does not survive a round trip")
        }
    }

    func testProfileRoundTripKeepsEverything() throws {
        var p = Profile()
        p.preferences = ["dock.tilesize": .int(32), "trackpad.speed": .double(1.5), "finder.pathbar": .bool(true), "shell.default": .string("fish")]
        p.dock = [DockItem(kind: .app, path: "/Applications/Safari.app"), DockItem(kind: .spacer), DockItem(kind: .folder, path: "~/Downloads")]
        p.finderSidebar = [SidebarItem(name: "Home", path: "~")]
        p.directories = [DirectorySpec(path: "~/workspace", comment: "repos")]
        p.packages.casks = [PackageEntry(name: "fork", comment: "git client")]
        p.packages.mas = [MasEntry(id: 1, name: "Magnet")]
        p.startup.apps = ["Magnet"]
        p.copyFiles = ["Library/Keyboard Layouts/en_hu.keylayout"]
        p.menuBarApps = ["Amphetamine": .hidden]
        p.extends = "base"
        p.color = "blue"
        p.icon = "house"
        let data = try ConfigStore.encoder.encode(p)
        XCTAssertEqual(try ConfigStore.profile(from: data), p)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["schema"] as? Int, Profile.schemaVersion)
    }

    func testProfileFromNewerIgnitionIsRefused() {
        let data = Data(#"{"schema": 99, "preferences": {}}"#.utf8)
        XCTAssertThrowsError(try ConfigStore.profile(from: data))
    }

    func testMissingKeysFallBackToEmpty() throws {
        let profile = try ConfigStore.profile(from: Data("{}".utf8))
        XCTAssertEqual(profile, Profile())
        XCTAssertNil(profile.dock)
    }

    func testMergeKeepsDockOfTheLastProfileThatHasOne() {
        var base = Profile(), work = Profile(), personal = Profile()
        base.dock = [DockItem(kind: .app, path: "/Applications/A.app")]
        work.dock = [DockItem(kind: .app, path: "/Applications/B.app")]
        XCTAssertEqual(Profile.merged([base, work, personal]).dock?.map(\.path), ["/Applications/B.app"])
        XCTAssertEqual(Profile.merged([base, personal]).dock?.map(\.path), ["/Applications/A.app"])
    }

    func testCollapseTilde() {
        let home = NSHomeDirectory()
        XCTAssertEqual(collapseTilde(home), "~")
        XCTAssertEqual(collapseTilde(home + "/Documents"), "~/Documents")
        XCTAssertEqual(collapseTilde(home + "x/Documents"), home + "x/Documents")
        XCTAssertEqual(collapseTilde("/Applications"), "/Applications")
    }

    func testBrewfileGeneration() {
        var p = Packages()
        p.casks = [PackageEntry(name: "fork", comment: "git client")]
        p.mas = [MasEntry(id: 1, name: "Magnet")]
        let text = Brew.brewfile(for: p)
        XCTAssertTrue(text.contains("cask \"fork\" # git client"))
        XCTAssertTrue(text.contains("mas \"Magnet\", id: 1"))
    }

    func testConfigFolderIsNormalized() {
        XCTAssertEqual(AppPaths.normalizeFolder("/ignition/"), "ignition")
        XCTAssertEqual(AppPaths.normalizeFolder("../x/./y"), "x/y")
        XCTAssertEqual(AppPaths.normalizeFolder(""), "ignition")
    }

    func testCommitMessageUsesCustomFolder() {
        let sync = GitSync(repository: "a/b", token: "t", deviceName: "Mac mini", configFolder: "me/mac")
        let msg = sync.commitMessage(for: ["me/mac/profiles/base/profile.json", "me/mac/profiles/work/dotfiles/.zshrc"])
        XCTAssertTrue(msg.hasPrefix("[Mac mini] Update base (settings), work (dotfiles)"))
    }
}
