import XCTest
import Defaults
@testable import NotchIsland

/// What may leave the Mac in a settings export, and what the extension
/// server lets in.
final class ExtensionAndExportSafetyTests: XCTestCase {
    func testSettingsExportLeavesOutGitHubAndClickUpWorkData() {
        for key in [
            "githubPRSnapshot", "githubNotificationsBaseline", "githubNotificationsSeen",
            "githubPRLoadedOnce", "githubPRUnread",
            "clickupTaskSnapshot", "clickupTaskComments", "clickupTaskChanges",
            "clickupTaskFirstSeen", "clickupTaskNewsSeen", "clickupNewsBaseline"
        ] {
            XCTAssertFalse(SettingsPorter.isPortable(key), key)
        }
    }

    func testSettingsExportKeepsGitHubAndClickUpPreferences() {
        for key in ["githubDefaultSort", "githubShowsDrafts", "clickupDefaultSort", "showGitHubHomePage"] {
            XCTAssertTrue(SettingsPorter.isPortable(key), key)
        }
    }

    func testIntegrationPagesStayOnOnlyForEarlierInstalls() {
        // A new install has written nothing yet: the pages start off.
        XCTAssertFalse(Defaults.Keys.integrationPagesStayOn(stored: [:]))
        XCTAssertFalse(Defaults.Keys.integrationPagesStayOn(stored: ["showCalendar": true]))
        // Every install since 3.1.5 ran the lyrics migration.
        XCTAssertTrue(Defaults.Keys.integrationPagesStayOn(stored: ["didMigrateLyricsOnByDefault": true]))
    }

    func testBrowserHandshakesAreTurnedAway() {
        XCTAssertFalse(ExtensionRPCServer.acceptsHandshake(headers: [(name: "Origin", value: "https://example.com")]))
        XCTAssertFalse(ExtensionRPCServer.acceptsHandshake(headers: [(name: "origin", value: "null")]))
        XCTAssertTrue(ExtensionRPCServer.acceptsHandshake(headers: [(name: "User-Agent", value: "AtollExtensionKit")]))
        XCTAssertTrue(ExtensionRPCServer.acceptsHandshake(headers: []))
    }

    func testClickUpTokenIsOnlyTakenFromClickUpFrames() {
        XCTAssertTrue(ClickUpSignIn.isClickUpOrigin(scheme: "https", host: "app.clickup.com"))
        XCTAssertTrue(ClickUpSignIn.isClickUpOrigin(scheme: "https", host: "clickup.com"))
        XCTAssertFalse(ClickUpSignIn.isClickUpOrigin(scheme: "http", host: "app.clickup.com"))
        XCTAssertFalse(ClickUpSignIn.isClickUpOrigin(scheme: "https", host: "evilclickup.com"))
        XCTAssertFalse(ClickUpSignIn.isClickUpOrigin(scheme: "https", host: "clickup.com.evil.net"))
    }

    func testShelfFileNamesCannotLeaveTheTemporaryFolder() {
        XCTAssertEqual(ExtensionRPCServer.safeShelfFileName("report.pdf"), "report.pdf")
        XCTAssertEqual(ExtensionRPCServer.safeShelfFileName("../../Library/LaunchAgents/evil.plist"), "evil.plist")
        XCTAssertEqual(ExtensionRPCServer.safeShelfFileName("/etc/hosts"), "hosts")
        XCTAssertEqual(ExtensionRPCServer.safeShelfFileName("..\\..\\x.txt"), "x.txt")
        XCTAssertNil(ExtensionRPCServer.safeShelfFileName(".."))
        XCTAssertNil(ExtensionRPCServer.safeShelfFileName("   "))
        XCTAssertNil(ExtensionRPCServer.safeShelfFileName(""))
    }
}

/// Which files in DiagnosticReports the crash tools pick up.
final class CrashReportsTests: XCTestCase {
    func testMatchesOnlyThisAppsReports() {
        XCTAssertTrue(CrashReports.isCrashReport("NotchIsland-2026-12-23-101112.ips"))
        XCTAssertTrue(CrashReports.isCrashReport("NotchIsland-2025-01-02-030405.crash"))
        XCTAssertFalse(CrashReports.isCrashReport("NotchIsland-2026-12-23-101112.diag"))
        XCTAssertFalse(CrashReports.isCrashReport("Atoll-2026-12-23-101112.ips"))
        XCTAssertFalse(CrashReports.isCrashReport("NotchIslandHelper-2026-12-23-101112.ips"))
        XCTAssertFalse(CrashReports.isCrashReport("Safari-2026-12-23-101112.ips"))
    }

    func testLatestIsTheNewest() {
        let files = [
            "NotchIsland-2026-12-20-090000.ips",
            "Safari-2026-12-24-000000.ips",
            "NotchIsland-2026-12-23-101112.ips",
            "NotchIsland-2026-12-22-235959.crash"
        ]
        XCTAssertEqual(CrashReports.latest(in: files), "NotchIsland-2026-12-23-101112.ips")
        XCTAssertNil(CrashReports.latest(in: ["Safari-2026-12-24-000000.ips"]))
    }
}

/// What the closed notch shows for unseen GitHub and ClickUp news.
final class NotchNotificationSummaryTests: XCTestCase {
    private func source(_ id: String, _ count: Int, minutesAgo: Double) -> NotchNotificationSource {
        NotchNotificationSource(id: id, imageName: id, count: count,
                                newest: Date(timeIntervalSince1970: 1_000_000 - minutesAgo * 60))
    }

    func testNothingUnseenShowsNothing() {
        XCTAssertNil(NotchNotificationSummary([]))
        XCTAssertNil(NotchNotificationSummary([source("github", 0, minutesAgo: 1)]))
    }

    func testNewestSourceComesFirstAndCountsAddUp() {
        let summary = NotchNotificationSummary([
            source("github", 2, minutesAgo: 30),
            source("clickup", 3, minutesAgo: 5),
        ])
        XCTAssertEqual(summary?.newest.id, "clickup")
        XCTAssertEqual(summary?.sources.map(\.id), ["clickup", "github"])
        XCTAssertEqual(summary?.total, 5)
        // The notch counts apps with news, not items.
        XCTAssertEqual(summary?.countText, "2")
        XCTAssertEqual(summary?.hiddenSourceCount, 0)
    }

    func testSourcesBeyondTwoAreCountedInAPlus() {
        let summary = NotchNotificationSummary([
            source("a", 1, minutesAgo: 1),
            source("b", 1, minutesAgo: 2),
            source("c", 1, minutesAgo: 3),
            source("d", 1, minutesAgo: 4),
        ])
        XCTAssertEqual(summary?.stackedIcons.map(\.id), ["a", "b"])
        XCTAssertEqual(summary?.hiddenSourceCount, 2)
    }

    func testManyItemsFromOneAppCountAsOne() {
        let summary = NotchNotificationSummary([source("github", 120, minutesAgo: 1)])
        XCTAssertEqual(summary?.countText, "1")
        XCTAssertTrue(summary?.contains(any: ["github", "clickup"]) == true)
        XCTAssertFalse(summary?.contains(any: ["messages"]) == true)
    }

    func testTheIdChangesWithTheCounts() {
        let before = NotchNotificationSummary([source("github", 1, minutesAgo: 1)])
        let after = NotchNotificationSummary([source("github", 2, minutesAgo: 1)])
        XCTAssertNotEqual(before?.id, after?.id)
    }
}
