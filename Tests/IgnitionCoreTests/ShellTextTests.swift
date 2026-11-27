import XCTest
@testable import IgnitionCore

final class ShellTextTests: XCTestCase {
    func testTerminalTextLosesColoursAndKeepsTheLastProgressState() {
        let raw = "\u{1B}[32mInstalling firefox\u{1B}[0m\r\n10%\r50%\r100%\r\nDone\r\n"
        XCTAssertEqual(Shell.cleanTerminalText(raw), "Installing firefox\n100%\nDone\n")
    }
}
