import XCTest
@testable import IgnitionCore

final class WallpaperTests: XCTestCase {
    /// The script the agent runs compiles (it is only compiled here, never run: that would change the wallpaper).
    func testScriptCompiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wall-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let js = dir.appendingPathComponent("w.js")
        try Wallpaper.scriptText("/Users/someone/My \"Pictures\"/clown fish.jpg").write(to: js, atomically: true, encoding: .utf8)
        let compiled = Shell.run("/usr/bin/osacompile", ["-l", "JavaScript", "-o", dir.appendingPathComponent("w.scpt").path, js.path])
        XCTAssertTrue(compiled.ok, compiled.combined)
    }

    func testAgentWatchesTheDisplays() {
        let plist = Wallpaper.agentText(script: "/Users/someone/.ignition/wallpaper.js",
                                        watching: ["/Library/Preferences/com.apple.windowserver.displays.plist",
                                                   "/Users/someone/Library/Preferences/ByHost/com.apple.windowserver.displays.ABC.plist"])
        XCTAssertTrue(plist.contains("<key>WatchPaths</key>"))
        XCTAssertTrue(plist.contains("<string>/Library/Preferences/com.apple.windowserver.displays.plist</string>"))
        XCTAssertTrue(plist.contains("ByHost/com.apple.windowserver.displays.ABC.plist"))
        XCTAssertTrue(plist.contains("<key>RunAtLoad</key><true/>"))
        let data = plist.data(using: .utf8)!
        XCTAssertNoThrow(try PropertyListSerialization.propertyList(from: data, format: nil))
    }
}
