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

/// Which calendars the notch shows, and moving a choice made up to 3.1.8 over.
final class CalendarSelectionStateTests: XCTestCase {
    private let all: Set<String> = ["work", "home", "gmail"]

    func testCalendarAddedLaterShows() {
        // Turned "home" off while only "work" and "home" existed.
        let state = CalendarSelectionState.all.setting(["home"], visible: false, allIDs: ["work", "home"])
        XCTAssertEqual(state, .hidden(["home"]))
        // A Google calendar arrives afterwards: it shows.
        XCTAssertEqual(state.visibleIDs(among: all), ["work", "gmail"])
    }

    func testTurningEveryCalendarOffShowsNone() {
        let state = CalendarSelectionState.all.setting(all, visible: false, allIDs: all)
        XCTAssertEqual(state, .hidden(all))
        XCTAssertTrue(state.visibleIDs(among: all).isEmpty)
    }

    func testTurningTheLastOneBackOnShowsAll() {
        let state = CalendarSelectionState.hidden(["home"]).setting(["home"], visible: true, allIDs: all)
        XCTAssertEqual(state, .all)
    }

    func testOldChoiceBecomesTheCalendarsTurnedOff() {
        let old = CalendarSelectionState.selected(["work", "gmail"])
        XCTAssertEqual(old.migrated(allIDs: all), .hidden(["home"]))
        XCTAssertEqual(CalendarSelectionState.selected(all).migrated(allIDs: all), .all)
    }

    func testOldChoiceWaitsForTheCalendarList() {
        // Without the list (no access yet) converting would show everything.
        let old = CalendarSelectionState.selected(["work"])
        XCTAssertEqual(old.migrated(allIDs: []), old)
        XCTAssertTrue(old.visibleIDs(among: []).isEmpty)
    }

    func testChangingAnOldChoiceConvertsIt() {
        let state = CalendarSelectionState.selected(["work"]).setting(["gmail"], visible: true, allIDs: all)
        XCTAssertEqual(state, .hidden(["home"]))
    }

    func testStoredValuesStillDecode() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        for state: CalendarSelectionState in [.all, .selected(["a"]), .hidden(["b"])] {
            let data = try encoder.encode(state)
            XCTAssertEqual(try decoder.decode(CalendarSelectionState.self, from: data), state)
        }
    }
}
