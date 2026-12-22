import Defaults
import XCTest
@testable import NotchIsland

/// Saved tab orders from before 3.1.6 used ids that carried the tab's label.
final class NotchTabOrderMigrationTests: XCTestCase {
    func testDropsLabelsFromBuiltInTabIDs() {
        let old = ["system-home-Home", "system-llmUsage-Usage", "system-notes-Notes", "system-terminal-Terminal"]
        XCTAssertEqual(
            Defaults.Keys.notchTabOrderWithoutLabels(old),
            ["system-home", "system-llmUsage", "system-notes", "system-terminal"]
        )
    }

    func testKeepsExtensionTabsAndCurrentIDs() {
        let order = ["extension-com.example.tab", "system-home", "system-shelf"]
        XCTAssertEqual(Defaults.Keys.notchTabOrderWithoutLabels(order), order)
    }

    func testKeepsTheFirstPlaceOfATabSavedUnderBothLabels() {
        // The notes tab was saved once as "Notes" and once as "Clipboard".
        let old = ["system-notes-Clipboard", "system-home-Home", "system-notes-Notes"]
        XCTAssertEqual(Defaults.Keys.notchTabOrderWithoutLabels(old), ["system-notes", "system-home"])
    }

    func testRunningTwiceChangesNothing() {
        let once = Defaults.Keys.notchTabOrderWithoutLabels(["system-timer-Timer", "system-stats-Stats"])
        XCTAssertEqual(Defaults.Keys.notchTabOrderWithoutLabels(once), once)
    }
}
