import XCTest
@testable import NotchIsland

final class MessagesManagerTests: XCTestCase {

    // MARK: Unread count from the page title

    func testReadsTheCountAtTheStartOfTheTitle() {
        XCTAssertEqual(MessagesManager.unreadCount(fromTitle: "(3) Messenger | Facebook", previous: 0), 3)
        XCTAssertEqual(MessagesManager.unreadCount(fromTitle: "(12) Facebook", previous: 0), 12)
    }

    func testReadsACountWithAPlus() {
        XCTAssertEqual(MessagesManager.unreadCount(fromTitle: "(99+) Messenger", previous: 0), 99)
    }

    func testATitleWithoutACountMeansNothingIsUnread() {
        XCTAssertEqual(MessagesManager.unreadCount(fromTitle: "Messenger | Facebook", previous: 4), 0)
        XCTAssertEqual(MessagesManager.unreadCount(fromTitle: "Facebook", previous: 4), 0)
    }

    func testAFlashingNoticeKeepsTheCount() {
        XCTAssertEqual(MessagesManager.unreadCount(fromTitle: "Test Subject 1 messaged you", previous: 2), 2)
    }

    func testAnEmptyTitleKeepsTheCount() {
        XCTAssertEqual(MessagesManager.unreadCount(fromTitle: nil, previous: 2), 2)
        XCTAssertEqual(MessagesManager.unreadCount(fromTitle: "  ", previous: 2), 2)
    }

    // MARK: Pages

    private func kind(_ string: String) -> MessagesManager.PageKind {
        MessagesManager.pageKind(of: URL(string: string)!)
    }

    func testTellsFacebookPagesApart() {
        XCTAssertEqual(kind("https://www.facebook.com/messages"), .messages)
        XCTAssertEqual(kind("https://www.facebook.com/messages/t/123456"), .messages)
        XCTAssertEqual(kind("https://www.facebook.com/messages/e2ee/t/123456"), .messages)
        XCTAssertEqual(kind("https://www.facebook.com/login/?next=%2Fmessages"), .signIn)
        XCTAssertEqual(kind("https://www.facebook.com/checkpoint/1501092823525282/"), .attention)
        XCTAssertEqual(kind("https://www.facebook.com/two_step_verification/authentication/"), .attention)
        XCTAssertEqual(kind("https://www.fbsbx.com/captcha/recaptcha/iframe/"), .attention)
        XCTAssertEqual(kind("https://www.facebook.com/"), .elsewhere)
        XCTAssertEqual(kind("https://example.com/messages"), .elsewhere)
    }

    func testOnlyFacebookOpensInThePage() {
        XCTAssertTrue(MessagesManager.mayOpenInPage(URL(string: "https://www.facebook.com/login")!))
        XCTAssertTrue(MessagesManager.mayOpenInPage(URL(string: "https://m.facebook.com/")!))
        XCTAssertTrue(MessagesManager.mayOpenInPage(URL(string: "https://www.fbsbx.com/x")!))
        XCTAssertTrue(MessagesManager.mayOpenInPage(URL(string: "about:blank")!))
        XCTAssertFalse(MessagesManager.mayOpenInPage(URL(string: "https://notfacebook.com/")!))
        XCTAssertFalse(MessagesManager.mayOpenInPage(URL(string: "http://www.facebook.com/")!))
        XCTAssertFalse(MessagesManager.mayOpenInPage(URL(string: "https://example.com/")!))
    }
}
