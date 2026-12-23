import XCTest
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
