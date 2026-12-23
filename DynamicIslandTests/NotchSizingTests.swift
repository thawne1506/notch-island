/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import XCTest
@testable import NotchIsland

final class NotchSizingTests: XCTestCase {
    private let base = CGSize(width: 640, height: 200)

    func testBaselineHeaderLeavesHomeHeightUnchanged() {
        let size = headerAdjustedNotchSize(
            from: base,
            isHomeTabActive: true,
            closedNotchHeight: openNotchHeaderBaselineHeight,
            isMinimalistic: false
        )
        XCTAssertEqual(size, base)
    }

    func testTallerHeaderGrowsHomeByTheDifference() {
        let size = headerAdjustedNotchSize(
            from: base,
            isHomeTabActive: true,
            closedNotchHeight: openNotchHeaderBaselineHeight + 9,
            isMinimalistic: false
        )
        XCTAssertEqual(size, CGSize(width: 640, height: 209))
    }

    func testShorterHeaderDoesNotShrinkHome() {
        let size = headerAdjustedNotchSize(
            from: base,
            isHomeTabActive: true,
            closedNotchHeight: 24,
            isMinimalistic: false
        )
        XCTAssertEqual(size, base)
    }

    func testOtherTabsAndMinimalisticAreNotAdjusted() {
        XCTAssertEqual(
            headerAdjustedNotchSize(from: base, isHomeTabActive: false, closedNotchHeight: 44, isMinimalistic: false),
            base
        )
        XCTAssertEqual(
            headerAdjustedNotchSize(from: base, isHomeTabActive: true, closedNotchHeight: 44, isMinimalistic: true),
            base
        )
    }

    private func timerTabHeight(active: Bool = false, presets: Bool, count: Int = 3, ruler: Bool = false) -> CGFloat {
        TimerTabLayout.tabHeight(
            baseHeight: base.height,
            closedNotchHeight: 32,
            isTimerActive: active,
            showsPresets: presets,
            presetCount: count,
            usesRuler: ruler
        )
    }

    func testTimerTabWithoutPresetsKeepsTheStandardHeight() {
        XCTAssertEqual(timerTabHeight(presets: false), base.height)
    }

    func testTimerTabGrowsOnlyAsFarAsItsPresetsNeed() {
        // Header 32 + chrome 36 + three 48pt rows; it used to ask for 250.
        XCTAssertEqual(timerTabHeight(presets: true, count: 3), 212)
        // One preset still leaves room for the stacked composer beside it.
        XCTAssertEqual(timerTabHeight(presets: true, count: 1), 32 + 36 + TimerTabLayout.stackedComposerHeight)
        XCTAssertEqual(timerTabHeight(presets: false, ruler: true), 32 + 36 + TimerTabLayout.stackedComposerHeight)
    }

    func testTimerTabCapsThePresetListAndDropsItWhileATimerRuns() {
        XCTAssertEqual(timerTabHeight(presets: true, count: 12), 32 + 36 + 3.5 * 48)
        XCTAssertEqual(timerTabHeight(active: true, presets: true, count: 12), base.height)
    }

    // MARK: - Every Mac

    /// Point widths of the built-in displays at their default scaling, and the
    /// smallest ("Larger Text") one each offers.
    private let macScreenWidths: [(name: String, defaultWidth: CGFloat, smallestWidth: CGFloat)] = [
        ("MacBook Air 13\"", 1470, 1024),
        ("MacBook Air 15\"", 1710, 1280),
        ("MacBook Pro 14\"", 1512, 1147),
        ("MacBook Pro 16\"", 1728, 1312)
    ]

    /// `maxAllowedNotchWidth` for a screen this wide.
    private func maxNotchWidth(onScreenWidth width: CGFloat) -> CGFloat { max(width - 60, 400) }

    func testControlRowWidthCountsTheWiderPlayButton() {
        XCTAssertEqual(SideLyricsLayout.controlRowWidth(buttonCount: 5), 176)
        XCTAssertEqual(SideLyricsLayout.controlRowWidth(buttonCount: 8), 278)
        XCTAssertEqual(SideLyricsLayout.controlRowWidth(buttonCount: 0), 0)
    }

    func testPlayerGrowsWithTheControlRowButNeverBelowTheFiveButtonWidth() {
        XCTAssertEqual(SideLyricsLayout.minimumPlayerWidth(buttonCount: 3), 380)
        XCTAssertEqual(SideLyricsLayout.minimumPlayerWidth(buttonCount: 5), 380)
        // The default row (8 buttons) needs 102pt more than five did.
        XCTAssertEqual(SideLyricsLayout.minimumPlayerWidth(buttonCount: 8), 482)
    }

    /// The default Home (8 controls beside a 320pt lyrics panel) fits on every
    /// Mac, at its default scaling and at its smallest.
    func testDefaultHomeWithLyricsFitsEveryMac() {
        let required = SideLyricsLayout.minimumPlayerWidth(buttonCount: MusicControlButton.defaultLayout.count)
            + 320 + SideLyricsLayout.hStackSpacing + SideLyricsLayout.combinedInset
            + SideLyricsLayout.pageIconColumnWidth + SideLyricsLayout.breathingRoom
        XCTAssertEqual(required, 913)
        for mac in macScreenWidths {
            XCTAssertLessThanOrEqual(required, maxNotchWidth(onScreenWidth: mac.smallestWidth), mac.name)
        }
    }

    func testHeaderWidthCoversButtonsBatteryAndTheNotch() {
        XCTAssertEqual(headerRequiredNotchWidth(trailingButtonCount: 0, showsBattery: false, closedNotchWidth: 200), 0)
        // 7 buttons and the battery, as on the 13" Air the layout broke on:
        // 7 × 30 + 64 + 7 gaps × 4 + 22 = 324 a side, around a 200pt notch.
        XCTAssertEqual(headerRequiredNotchWidth(trailingButtonCount: 7, showsBattery: true, closedNotchWidth: 200), 848)
        // The notch counts for at most 300pt, as the header draws it.
        XCTAssertEqual(
            headerRequiredNotchWidth(trailingButtonCount: 1, showsBattery: false, closedNotchWidth: 900),
            300 + (30 + 22) * 2
        )
    }

    func testABusyHeaderFitsEveryMacAtItsDefaultScaling() {
        let required = headerRequiredNotchWidth(trailingButtonCount: 7, showsBattery: true, closedNotchWidth: 200)
        for mac in macScreenWidths {
            XCTAssertLessThanOrEqual(required, maxNotchWidth(onScreenWidth: mac.defaultWidth), mac.name)
        }
    }

    // MARK: Tab row spacing

    func testTabRowKeepsFullSpacingWhenThereIsRoom() {
        XCTAssertEqual(TabRowLayout.spacing(available: 400, iconsWidth: 6 * 18, count: 6, preferred: 24, minimum: 12), 24)
    }

    func testTabRowClosesUpOnANarrowNotch() {
        // 6 icons of 18pt in 190pt leave 16pt per gap.
        XCTAssertEqual(TabRowLayout.spacing(available: 190, iconsWidth: 6 * 18, count: 6, preferred: 24, minimum: 12), 16)
    }

    func testTabRowNeverGoesBelowTheMinimum() {
        XCTAssertEqual(TabRowLayout.spacing(available: 100, iconsWidth: 7 * 18, count: 7, preferred: 24, minimum: 12), 12)
    }

    func testTabRowWithOneTabOrUnknownWidthUsesThePreferredSpacing() {
        XCTAssertEqual(TabRowLayout.spacing(available: 10, iconsWidth: 18, count: 1, preferred: 24, minimum: 12), 24)
        XCTAssertEqual(TabRowLayout.spacing(available: nil, iconsWidth: 90, count: 5, preferred: 24, minimum: 12), 24)
        XCTAssertEqual(TabRowLayout.spacing(available: .infinity, iconsWidth: 90, count: 5, preferred: 24, minimum: 12), 24)
    }
}
