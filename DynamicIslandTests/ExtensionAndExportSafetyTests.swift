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
