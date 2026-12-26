import XCTest
@testable import FoliocaskCore

final class FeatureM1Tests: XCTestCase {
    func testMacHelpTopicsAreAlphabeticalAndCompliant() {
        let titles = HelpTopic.standardMacTopics.map(\.title)
        XCTAssertEqual(titles, titles.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        XCTAssertFalse(titles.contains("About"))
        XCTAssertFalse(titles.contains("Insert Search Operator"))
        XCTAssertFalse(titles.contains("Search Operator & Command Reference"))

        let filtered = HelpTopic.filter("127.0.0.1")
        XCTAssertFalse(filtered.isEmpty)
    }

    func testShortcutsAreUnassignedByDefaultAndEditable() {
        var map = ShortcutMapping()
        for action in ShortcutAction.allCases {
            XCTAssertNil(map.binding(for: action))
        }
        map.setBinding("Cmd+Shift+F", for: .focusSearch)
        XCTAssertEqual(map.binding(for: .focusSearch), "Cmd+Shift+F")
        map.setBinding("   ", for: .focusSearch)
        XCTAssertNil(map.binding(for: .focusSearch))
    }

    func testMultiMonitorWindowRestoreAndDisconnectedDisplayFallback() {
        let primary = DisplayDescriptor(
            displayID: "display-1",
            visibleFrame: RectBox(x: 0, y: 0, width: 1440, height: 900)
        )
        let external = DisplayDescriptor(
            displayID: "display-2",
            visibleFrame: RectBox(x: 1440, y: 0, width: 2560, height: 1440)
        )
        let savedOnExternal = SavedWindowLayout(
            windowID: "main",
            displayID: "display-2",
            frame: RectBox(x: 1600, y: 120, width: 1000, height: 700)
        )

        // When external monitor is connected, restore exact coordinates on display-2
        let exact = WindowFrameMath.resolveRestoredFrame(
            saved: savedOnExternal,
            activeDisplays: [primary, external]
        )
        XCTAssertEqual(exact, savedOnExternal.frame)

        // When external monitor is disconnected, safely clamp onto primary display
        let fallback = WindowFrameMath.resolveRestoredFrame(
            saved: savedOnExternal,
            activeDisplays: [primary]
        )
        XCTAssertGreaterThanOrEqual(fallback.x, primary.visibleFrame.x)
        XCTAssertLessThanOrEqual(fallback.maxX, primary.visibleFrame.maxX)
        XCTAssertEqual(fallback.width, 1000)
        XCTAssertEqual(fallback.height, 700)
    }
}
