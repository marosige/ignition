import XCTest
@testable import IgnitionCore

/// The layout macOS 26 uses for "Allow in the Menu Bar" (see `MenuBarStore`).
final class MenuBarStoreTests: XCTestCase {
    private func location(_ id: String) -> [String: Any] { ["bundle": ["_0": id]] }

    private func entry(_ id: String, allowed: Any, items: [String] = []) -> [Any] {
        [location(id), ["isAllowed": allowed, "location": location(id), "menuItemLocations": items.map(location)] as [String: Any]]
    }

    private func file(_ list: [Any], extra: [String: Any] = ["Other": 7, "Flag": true, "Blob": Data([1, 2, 3])]) throws -> Data {
        var outer = extra
        outer["trackedApplications"] = try PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
        return try PropertyListSerialization.data(fromPropertyList: outer, format: .binary, options: 0)
    }

    private func sample() throws -> Data {
        // The last pair is another kind of location: kept, never touched.
        try file(entry("com.a", allowed: true, items: ["com.a"]) + entry("com.b", allowed: false, items: ["com.b", "com.a"])
                 + [["executable": ["_0": "/usr/bin/x"]] as [String: Any], ["isAllowed": true] as [String: Any]])
    }

    func testParseReadsBundles() throws {
        XCTAssertEqual(try MenuBarStore.parse(sample()), ["com.a": true, "com.b": false])
    }

    func testUpdatingChangesOnlyIsAllowed() throws {
        let before = try sample()
        let after = try MenuBarStore.updating(before, ["com.a": false, "com.b": true, "com.unknown": false])
        XCTAssertEqual(try MenuBarStore.parse(after), ["com.a": false, "com.b": true])
        // Switched back, it is the same file again: nothing else was touched.
        let back = try MenuBarStore.updating(after, ["com.a": true, "com.b": false])
        func content(_ data: Data) throws -> NSDictionary {
            var outer = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
            outer["trackedApplications"] = try PropertyListSerialization.propertyList(from: outer["trackedApplications"] as! Data, format: nil)
            return NSDictionary(dictionary: outer)
        }
        XCTAssertTrue(try content(back).isEqual(content(before)))
        XCTAssertFalse(try content(after).isEqual(content(before)))
    }

    func testOtherLayoutsAreRefused() throws {
        let bad: [Data] = try [
            Data("not a plist".utf8),
            PropertyListSerialization.data(fromPropertyList: ["Other": 1], format: .binary, options: 0),      // no list
            file([]),                                                                                         // empty
            file([location("com.a")]),                                                                        // a key without a value
            file([location("com.a"), ["isAllowed": 1] as [String: Any]]),                                     // a number, not a yes/no
            file([location("com.a"), ["isAllowed": true, "location": location("com.b")] as [String: Any]]),   // pairs out of step
            file(["com.a", true]),                                                                            // plain pairs
        ]
        for data in bad {
            XCTAssertThrowsError(try MenuBarStore.parse(data))
            XCTAssertThrowsError(try MenuBarStore.updating(data, ["com.a": false]))
        }
    }

    func testMatchPrefersTheBundleID() {
        let items = [MenuBarItem(bundleID: "com.x", name: "Other", path: nil, visibility: .allowed),
                     MenuBarItem(bundleID: "com.y", name: "Magnet", path: nil, visibility: .hidden)]
        XCTAssertEqual(MenuBarStore.match("magnet", in: items, bundleID: nil)?.bundleID, "com.y")
        XCTAssertEqual(MenuBarStore.match("Magnet", in: items, bundleID: "com.x")?.bundleID, "com.x")
        XCTAssertNil(MenuBarStore.match("Nope", in: items, bundleID: nil))
    }
}
