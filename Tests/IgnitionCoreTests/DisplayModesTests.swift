import XCTest
@testable import IgnitionCore

final class DisplayModesTests: XCTestCase {
    /// A 14-inch MacBook Pro: native 3024x1964, the default looks like 1512x982.
    private let builtIn: [DisplayModeInfo] = [
        .init(width: 1024, height: 640, pixelWidth: 2048, pixelHeight: 1280),
        .init(width: 1352, height: 878, pixelWidth: 2704, pixelHeight: 1756),
        .init(width: 1512, height: 982, pixelWidth: 3024, pixelHeight: 1964),
        .init(width: 1800, height: 1169, pixelWidth: 3600, pixelHeight: 2338),
        // Not scaled: sharp at its own size, and not what More Space means.
        .init(width: 3024, height: 1964, pixelWidth: 3024, pixelHeight: 1964),
        // Not offered for the desktop.
        .init(width: 2056, height: 1329, pixelWidth: 4112, pixelHeight: 2658, usable: false),
    ]

    func testMoreSpaceIsTheLargestScaledMode() {
        let mode = DisplayModes.moreSpace(in: builtIn)
        XCTAssertEqual(mode?.width, 1800)
        XCTAssertEqual(mode?.height, 1169)
    }

    func testNoScaledModeMeansNoMoreSpace() {
        XCTAssertNil(DisplayModes.moreSpace(in: [.init(width: 1920, height: 1080, pixelWidth: 1920, pixelHeight: 1080)]))
        XCTAssertNil(DisplayModes.moreSpace(in: []))
    }

    func testRefreshRateIsKept() {
        let modes: [DisplayModeInfo] = [
            .init(width: 1800, height: 1169, pixelWidth: 3600, pixelHeight: 2338, refreshRate: 120),
            .init(width: 1800, height: 1169, pixelWidth: 3600, pixelHeight: 2338, refreshRate: 60),
            .init(width: 1512, height: 982, pixelWidth: 3024, pixelHeight: 1964, refreshRate: 60),
        ]
        XCTAssertEqual(DisplayModes.moreSpace(in: modes, refresh: 60)?.refreshRate, 60)
        XCTAssertEqual(DisplayModes.moreSpace(in: modes, refresh: 120)?.refreshRate, 120)
        // No mode at that rate: the best one at any rate.
        XCTAssertEqual(DisplayModes.moreSpace(in: modes, refresh: 30)?.refreshRate, 120)
    }

    func testIsMoreSpace() {
        XCTAssertTrue(DisplayModes.isMoreSpace(builtIn[3], among: builtIn))
        XCTAssertFalse(DisplayModes.isMoreSpace(builtIn[2], among: builtIn))
        XCTAssertFalse(DisplayModes.isMoreSpace(builtIn[4], among: builtIn))
    }

    func testAgentWatchesTheDisplays() throws {
        let plist = DisplayModes.agentText(executable: "/Applications/Ignition.app/Contents/MacOS/Ignition & Co",
                                           watching: ["/Library/Preferences/com.apple.windowserver.displays.plist"])
        XCTAssertTrue(plist.contains("<string>--more-space</string>"))
        XCTAssertTrue(plist.contains("<key>WatchPaths</key>"))
        XCTAssertTrue(plist.contains("<key>RunAtLoad</key><true/>"))
        let data = try XCTUnwrap(plist.data(using: .utf8))
        let parsed = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        XCTAssertEqual((parsed?["ProgramArguments"] as? [String])?.first, "/Applications/Ignition.app/Contents/MacOS/Ignition & Co")
    }

    func testLaunchArgument() {
        XCTAssertFalse(DisplayModes.handleLaunch(arguments: ["Ignition"]))
    }

    func testPreferenceIsInDisplays() {
        let def = PreferenceCatalog.byID["displays.more-space"]
        XCTAssertEqual(def?.category, .displays)
        XCTAssertEqual(def?.custom, .moreSpace)
    }
}
