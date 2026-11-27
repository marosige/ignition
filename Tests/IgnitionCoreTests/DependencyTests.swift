import XCTest
@testable import IgnitionCore

final class DependencyTests: XCTestCase {
    func testMissingHomebrewIsRecognized() {
        XCTAssertEqual(Dependency.missing(in: "Homebrew could not take over Google Chrome.\n\nenv: brew: No such file or directory"), .homebrew)
        XCTAssertEqual(Dependency.missing(in: "zsh: command not found: brew"), .homebrew)
    }

    func testMissingDeveloperToolsAreRecognized() {
        XCTAssertEqual(Dependency.missing(in: "xcode-select: note: No developer tools were found, requesting install."), .developerTools)
        XCTAssertEqual(Dependency.missing(in: "xcrun: error: invalid active developer path (/Library/Developer/CommandLineTools), missing xcrun at: /Library/Developer/CommandLineTools/usr/bin/xcrun"), .developerTools)
        XCTAssertEqual(Dependency.missing(in: "env: git: No such file or directory"), .developerTools)
    }

    func testOtherErrorsAndOurOwnExplanationsAreLeftAlone() {
        XCTAssertNil(Dependency.missing(in: "Error: Cask 'google-chrome' is unavailable"))
        XCTAssertNil(Dependency.missing(in: "fatal: Authentication failed for 'https://github.com/a/b.git/'"))
        // The explanations shown instead must not match again (the error message is rewritten once).
        for dependency in [Dependency.developerTools, .homebrew] {
            XCTAssertNil(Dependency.missing(in: "\(dependency.title) must be installed first. Open the Overview and click Install, wait until it finishes, then try again."))
            XCTAssertNil(Dependency.missing(in: "\(dependency.title) must be installed first, and Ignition is installing it now. Wait a moment (the Overview shows how far it is), then try again."))
        }
        XCTAssertNil(Dependency.missing(in: DeveloperTools.waitMessage))
    }
}
