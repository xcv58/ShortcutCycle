import Foundation
import XCTest
@testable import ShortcutCycle

final class ScreenshotIsolationTests: XCTestCase {
    func testIncompleteCaptureRequestsStayInNormalAppMode() {
        let menu = ["--screenshot-scene", "menu-popover"]
        XCTAssertNil(ScreenshotArguments.parse(menu))
        XCTAssertNil(ScreenshotArguments.parse(menu + ["--screenshot-output"]))
        XCTAssertNil(ScreenshotArguments.parse(menu + ["--screenshot-output", "  "]))
        XCTAssertNil(ScreenshotArguments.parse(menu + ["--screenshot-output", "--screenshot-theme", "dark"]))
        XCTAssertNil(ScreenshotArguments.parse(["--screenshot-scene", "unknown", "--screenshot-output", "out.png"]))
    }

    func testValidMenuCapturesSupportBothRenderStyles() throws {
        let menu = ["--screenshot-scene", "menu-popover", "--screenshot-output", "out.png"]
        let synthetic = try XCTUnwrap(ScreenshotArguments.parse(menu))
        XCTAssertEqual(synthetic.scene, .menuPopover)
        XCTAssertFalse(synthetic.prefersLiveWindowCapture)

        let live = try XCTUnwrap(ScreenshotArguments.parse(menu + ["--screenshot-window-info", "info.json"]))
        XCTAssertEqual(live.scene, .menuPopover)
        XCTAssertTrue(live.prefersLiveWindowCapture)
    }

    func testFixtureBackupsUseUniqueTemporaryRootsInsteadOfUserApplicationSupport() throws {
        let first = ScreenshotFileManager()
        let second = ScreenshotFileManager()
        let firstRoot = try XCTUnwrap(first.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        let secondRoot = try XCTUnwrap(second.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        let userRoot = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)

        XCTAssertNotEqual(firstRoot, secondRoot)
        XCTAssertNotEqual(firstRoot, userRoot)
        XCTAssertEqual(firstRoot.deletingLastPathComponent().standardizedFileURL,
                       FileManager.default.temporaryDirectory.standardizedFileURL)
        XCTAssertEqual(first.urls(for: .documentDirectory, in: .userDomainMask),
                       FileManager.default.urls(for: .documentDirectory, in: .userDomainMask))
    }
}
