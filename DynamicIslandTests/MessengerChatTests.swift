import XCTest
@testable import NotchIsland

final class MessengerChatTests: XCTestCase {

    func testDecodesTheReadersList() throws {
        let json = """
        [{"id":"123","name":"Test Subject 1","snippet":"You: ok","time":"17m","unread":true,
          "avatar":"https://scontent-vie1-1.xx.fbcdn.net/v/a.jpg","e2ee":true},
         {"id":"456","name":"Team","snippet":"","time":"1d","unread":false,"avatar":null,"e2ee":false}]
        """
        let chats = try XCTUnwrap(MessengerChat.list(fromJSON: json))

        XCTAssertEqual(chats.map(\.id), ["123", "456"])
        XCTAssertTrue(chats[0].unread)
        XCTAssertEqual(chats[0].avatar?.host(), "scontent-vie1-1.xx.fbcdn.net")
        XCTAssertEqual(chats[0].threadURL.absoluteString, "https://www.facebook.com/messages/e2ee/t/123/")
        XCTAssertEqual(chats[1].threadURL.absoluteString, "https://www.facebook.com/messages/t/456/")
    }

    func testDropsEntriesThatAreNotChats() throws {
        let json = """
        [{"id":"abc","name":"Not a thread id"},{"id":"1","name":""},{"name":"No id"},
         {"id":"7","name":"Kept"}]
        """
        XCTAssertEqual(try XCTUnwrap(MessengerChat.list(fromJSON: json)).map(\.id), ["7"])
    }

    func testTakesAvatarsOnlyFromFacebooksServers() throws {
        let json = """
        [{"id":"1","name":"A","avatar":"https://evil.example/a.jpg"},
         {"id":"2","name":"B","avatar":"http://scontent.xx.fbcdn.net/a.jpg"},
         {"id":"3","name":"C","avatar":"https://fbcdn.net.evil.example/a.jpg"}]
        """
        let chats = try XCTUnwrap(MessengerChat.list(fromJSON: json))
        XCTAssertEqual(chats.count, 3)
        XCTAssertTrue(chats.allSatisfy { $0.avatar == nil })
    }

    func testRejectsSomethingThatIsNotAList() {
        XCTAssertNil(MessengerChat.list(fromJSON: "{\"id\":\"1\"}"))
        XCTAssertNil(MessengerChat.list(fromJSON: "not json"))
    }

    func testDecodesTheOpenChat() throws {
        let json = """
        {"id":"26844361148511529","messages":[
          {"id":0,"text":"Coming","mine":true,"sender":"","attachment":false},
          {"id":1,"text":"","mine":false,"sender":"Test Subject 2","attachment":true}]}
        """
        let thread = try XCTUnwrap(MessengerThread.decode(fromJSON: json))
        XCTAssertEqual(thread.id, "26844361148511529")
        XCTAssertEqual(thread.messages.map(\.mine), [true, false])
        XCTAssertTrue(thread.messages[1].attachment)
    }

    func testKeepsEachMessagesPageLabel() throws {
        let json = """
        {"id":"1","messages":[
          {"id":0,"text":"Hi","mine":true,"sender":"","attachment":false,"ref":"Enter, Message sent 15:03 by You: Hi"},
          {"id":1,"text":"Yo","mine":false,"sender":"Test Subject 2","attachment":false}]}
        """
        let thread = try XCTUnwrap(MessengerThread.decode(fromJSON: json))
        XCTAssertEqual(thread.messages.map(\.ref), ["Enter, Message sent 15:03 by You: Hi", ""])
    }

    func testReadsTheMessageAReplyAnswers() throws {
        let json = """
        {"id":"1","messages":[
          {"id":0,"text":"nice","mine":true,"sender":"","attachment":false,
           "reply":{"header":"You replied to Test Subject 2","text":"","media":"3-1"}},
          {"id":1,"text":"ok","mine":false,"sender":"Test Subject 2","attachment":false,
           "reply":{"header":"Test Subject 2 replied to you","text":"See you at 5","media":null}},
          {"id":2,"text":"plain","mine":false,"sender":"Test Subject 2","attachment":false,"reply":null}]}
        """
        let messages = try XCTUnwrap(MessengerThread.decode(fromJSON: json)).messages
        XCTAssertEqual(messages[0].reply?.media, "3-1")
        XCTAssertEqual(messages[1].reply?.text, "See you at 5")
        XCTAssertNil(messages[1].reply?.media)
        XCTAssertNil(messages[2].reply)
    }

    func testRejectsAnOpenChatWithoutAThreadID() {
        XCTAssertNil(MessengerThread.decode(fromJSON: #"{"id":"x","messages":[]}"#))
        XCTAssertNil(MessengerThread.decode(fromJSON: "[]"))
    }

    func testReadsAnAnimatedStickersFrameGrid() throws {
        let sheet = try XCTUnwrap(MessengerMedia.decode(fromJSON:
            #"{"key":"1-0","url":"https://scontent.xx.fbcdn.net/s.png","columns":4,"rows":3}"#))
        XCTAssertEqual([sheet.columns, sheet.rows], [4, 3])

        let single = try XCTUnwrap(MessengerMedia.decode(fromJSON:
            #"{"key":"1-1","url":"https://scontent.xx.fbcdn.net/s.png","columns":0,"rows":"x"}"#))
        XCTAssertEqual([single.columns, single.rows], [1, 1])

        let picker = try XCTUnwrap(MessengerPicker.decode(fromJSON: """
            {"kind":"sticker","tabs":[],"items":[
              {"src":"https://scontent.xx.fbcdn.net/a.png","label":"Hug","columns":4,"rows":3},
              {"src":"https://scontent.xx.fbcdn.net/b.png","label":"Kiss"}]}
            """))
        XCTAssertEqual(picker.items.map(\.columns), [4, 1])
        XCTAssertEqual(picker.items.map(\.rows), [3, 1])
    }

    func testReadsReactionsUnderAMessage() throws {
        let json = """
        {"id":"1","messages":[
          {"id":0,"text":"Trông dc ko","mine":true,"sender":"","attachment":false,
           "reactions":{"emoji":["👍","❤"],"count":3}},
          {"id":1,"text":"ok","mine":false,"sender":"Test Subject 1","attachment":false,"reactions":{"emoji":[],"count":0}},
          {"id":2,"text":"yo","mine":false,"sender":"Test Subject 1","attachment":false}]}
        """
        let messages = try XCTUnwrap(MessengerThread.decode(fromJSON: json)).messages
        XCTAssertEqual(messages[0].reactions, .init(emoji: ["👍", "❤"], count: 3))
        XCTAssertNil(messages[1].reactions)
        XCTAssertNil(messages[2].reactions)
    }

    func testKeepsQuotesBySentReply() throws {
        var store = MessengerQuoteStore()
        let sticker = MessengerQuoteStore.Quote(text: "", url: URL(string: "https://scontent.xx.fbcdn.net/fox.png"),
                                                data: nil, columns: 4, rows: 3)
        XCTAssertTrue(store.remember(sticker, for: "At 15:17, You: nice"))
        XCTAssertFalse(store.remember(sticker, for: "At 15:17, You: nice"))
        XCTAssertEqual(store.quote(for: "At 15:17, You: nice"), sticker)
        XCTAssertNil(store.quote(for: "At 15:18, You: ok"))

        // Nothing to show, or no reply to show it for: not kept.
        XCTAssertFalse(store.remember(.init(text: "", url: nil, data: nil), for: "At 1"))
        XCTAssertFalse(store.remember(.init(text: "Hi", url: nil, data: nil), for: ""))

        // A large picture keeps only its address; without one, only the text.
        let big = Data(count: MessengerQuoteStore.pictureDataLimit + 1)
        store.remember(.init(text: "Look", url: nil, data: big), for: "At 2")
        XCTAssertEqual(store.quote(for: "At 2"), .init(text: "Look", url: nil, data: nil))

        let saved = try JSONDecoder().decode(MessengerQuoteStore.self, from: JSONEncoder().encode(store))
        XCTAssertEqual(saved, store)
    }

    func testForgetsTheOldestQuotesPastTheLimit() {
        var store = MessengerQuoteStore()
        for i in 0...MessengerQuoteStore.limit {
            store.remember(.init(text: "\(i)", url: nil, data: nil), for: "ref \(i)")
        }
        XCTAssertEqual(store.count, MessengerQuoteStore.limit)
        XCTAssertNil(store.quote(for: "ref 0"))
        XCTAssertEqual(store.quote(for: "ref \(MessengerQuoteStore.limit)")?.text, "\(MessengerQuoteStore.limit)")
    }

    func testMessageKeysStayWhenOlderMessagesLoadAbove() {
        let newer = [
            MessengerMessage(id: 0, text: "ok", mine: true, sender: "", attachment: false, ref: "At 15:17, You: ok"),
            MessengerMessage(id: 1, text: "ok", mine: true, sender: "", attachment: false, ref: "At 15:17, You: ok"),
            MessengerMessage(id: 2, text: "Hi", mine: false, sender: "Test Subject 2", attachment: false)
        ]
        let older = [
            MessengerMessage(id: 0, text: "Hi", mine: false, sender: "Test Subject 2", attachment: false),
            MessengerMessage(id: 1, text: "yo", mine: true, sender: "", attachment: false, ref: "At 9:00, You: yo")
        ]
        let before = MessengerThread.stableKeys(for: newer)
        let after = MessengerThread.stableKeys(for: older + newer.map {
            MessengerMessage(id: $0.id + 2, text: $0.text, mine: $0.mine, sender: $0.sender,
                             attachment: $0.attachment, ref: $0.ref)
        })
        XCTAssertEqual(Set(before).count, 3)
        XCTAssertEqual(Array(after.suffix(3)), before)
        XCTAssertEqual(Set(after).count, 5)
    }

    private func stretch(_ labels: [String]) -> [MessengerMessage] {
        labels.enumerated().map { i, label in
            MessengerMessage(id: i, text: label, mine: false, sender: "Test Subject 1", attachment: false, ref: "At \(label)")
        }
    }

    private func texts(_ messages: [MessengerMessage]) -> [String] { messages.map(\.text) }

    func testJoinsOlderStretchesAndKeepsTheNewest() {
        // The chat opens on its newest messages…
        var history = MessengerThread.merging(stretch(["5", "6", "7", "8"]), into: [])
        // …scrolling up shows older ones and drops the newest from the page…
        history = MessengerThread.merging(stretch(["2", "3", "4", "5", "6"]), into: history)
        history = MessengerThread.merging(stretch(["1", "2", "3"]), into: history)
        XCTAssertEqual(texts(history), ["1", "2", "3", "4", "5", "6", "7", "8"])
        XCTAssertEqual(history.map(\.id), Array(0..<8))
        // …and back at the bottom a new message comes in.
        history = MessengerThread.merging(stretch(["6", "7", "8", "9"]), into: history)
        XCTAssertEqual(texts(history), ["1", "2", "3", "4", "5", "6", "7", "8", "9"])
    }

    func testDecodesTheSendersPictureOnlyFromFacebook() throws {
        let json = """
        {"id":"1","messages":[
          {"id":0,"text":"a","mine":false,"sender":"Test Subject 1","attachment":false,"avatar":"https://scontent.xx.fbcdn.net/p.jpg"},
          {"id":1,"text":"b","mine":false,"sender":"Test Subject 1","attachment":false,"avatar":"https://evil.example/p.jpg"}
        ]}
        """
        let thread = try XCTUnwrap(MessengerThread.decode(fromJSON: json))
        XCTAssertEqual(thread.messages[0].avatar?.host(), "scontent.xx.fbcdn.net")
        XCTAssertNil(thread.messages[1].avatar)
    }

    func testPutsTheSendersPictureBesideTheLastMessageOfEachRun() {
        let one = URL(string: "https://scontent.xx.fbcdn.net/1.jpg")!
        let two = URL(string: "https://scontent.xx.fbcdn.net/2.jpg")!
        let chat = URL(string: "https://scontent.xx.fbcdn.net/chat.jpg")!
        func m(_ sender: String, mine: Bool = false, avatar: URL? = nil) -> MessengerMessage {
            MessengerMessage(id: 0, text: "x", mine: mine, sender: sender, attachment: false, avatar: avatar)
        }
        // A group: each run ends with its sender's picture, taken from
        // another run when the page showed none there.
        let group = [m("Test Subject 1"), m("Test Subject 1", avatar: one), m("Test Subject 2", avatar: two),
                     m("", mine: true), m("Test Subject 1"), m("Test Subject 3")]
        XCTAssertEqual(MessengerThread.avatarSlots(for: group, chatAvatar: chat),
                       [.gap, .picture(one), .picture(two), .none, .picture(one), .picture(nil)])
        // The page named no senders: its own pictures still close each run.
        let unnamed = [m(""), m("", avatar: one), m(""), m("", avatar: two), m("")]
        XCTAssertEqual(MessengerThread.avatarSlots(for: unnamed, chatAvatar: nil),
                       [.gap, .picture(one), .gap, .picture(two), .picture(two)])
        // One other person: the chat's picture stands in.
        let pair = [m("Test Subject 1"), m("Test Subject 1"), m("", mine: true)]
        XCTAssertEqual(MessengerThread.avatarSlots(for: pair, chatAvatar: chat), [.gap, .picture(chat), .none])
    }

    func testTellsWhenOlderMessagesArrived() {
        // The page opens a chat on its last two messages, then brings the rest.
        let opened = MessengerThread.merging(stretch(["7", "8"]), into: [])
        let filled = MessengerThread.merging(stretch(["3", "4", "5", "6", "7", "8"]), into: opened)
        XCTAssertEqual(texts(filled), ["3", "4", "5", "6", "7", "8"])
        XCTAssertTrue(MessengerThread.gainedEarlier(filled, than: opened))
        // A new message at the end is not an earlier one.
        let newer = MessengerThread.merging(stretch(["7", "8", "9"]), into: opened)
        XCTAssertFalse(MessengerThread.gainedEarlier(newer, than: opened))
        XCTAssertFalse(MessengerThread.gainedEarlier(opened, than: opened))
    }

    func testAStretchReplacesWhatItOverlaps() {
        let history = MessengerThread.merging(stretch(["1", "2", "3", "4", "5"]), into: [])
        // "3" was removed, and "2" got a reaction.
        var shown = stretch(["2", "4"])
        shown[0] = MessengerMessage(id: 0, text: "2", mine: false, sender: "Test Subject 1", attachment: false,
                                    ref: "At 2", reactions: .init(emoji: ["👍"], count: 1))
        let joined = MessengerThread.merging(shown, into: history)
        XCTAssertEqual(texts(joined), ["1", "2", "4", "5"])
        XCTAssertEqual(joined[1].reactions?.emoji, ["👍"])
    }

    func testAStretchThatOverlapsNothingStartsOver() {
        let history = MessengerThread.merging(stretch(["1", "2"]), into: [])
        XCTAssertEqual(texts(MessengerThread.merging(stretch(["8", "9"]), into: history)), ["8", "9"])
    }

    func testReadsTheForwardDialog() throws {
        let forward = try XCTUnwrap(MessengerForward.decode(fromJSON: """
            {"targets":[
              {"index":0,"name":"Test Subject 1","avatar":"https://scontent.xx.fbcdn.net/a.jpg","sent":false},
              {"index":1,"name":"Test Subject 2","avatar":"https://evil.example/b.jpg","sent":true},
              {"index":2,"name":"Test Subject 3","avatar":null,"sent":false}]}
            """))
        XCTAssertEqual(forward.targets.map(\.name), ["Test Subject 1", "Test Subject 2", "Test Subject 3"])
        XCTAssertEqual(forward.targets.map(\.sent), [false, true, false])
        XCTAssertEqual(forward.targets[0].avatarURL?.host(), "scontent.xx.fbcdn.net")
        XCTAssertNil(forward.targets[1].avatarURL)
        XCTAssertNil(MessengerForward.decode(fromJSON: "null"))
    }

    func testInitialsComeFromTheFirstTwoWords() {
        let chat = MessengerChat(id: "1", name: "Lan Anh Nguyen", snippet: "", time: "", unread: false, avatar: nil, e2ee: false)
        XCTAssertEqual(chat.initials, "LA")
    }

    func testSavedPictureNamesItsTypeAndAvoidsTakenNames() {
        let folder = URL(filePath: "/tmp/photos", directoryHint: .isDirectory)
        let date = Date(timeIntervalSince1970: 0)
        let gif = Data("GIF89a......".utf8)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0])
        XCTAssertEqual(MessengerPhotoFile.fileExtension(for: gif, from: nil), "gif")
        XCTAssertEqual(MessengerPhotoFile.fileExtension(for: png, from: nil), "png")
        XCTAssertEqual(MessengerPhotoFile.fileExtension(for: jpeg, from: nil), "jpg")
        XCTAssertEqual(MessengerPhotoFile.fileExtension(for: Data(), from: URL(string: "https://x.fbcdn.net/a/b.webp?x=1")), "webp")
        XCTAssertEqual(MessengerPhotoFile.fileExtension(for: Data(), from: nil), "jpg")

        let first = MessengerPhotoFile.url(in: folder, for: jpeg, from: nil, at: date) { _ in false }
        XCTAssertTrue(first.lastPathComponent.hasPrefix("Messenger Photo "))
        XCTAssertEqual(first.pathExtension, "jpg")
        let taken: Set<String> = [first.lastPathComponent, first.deletingPathExtension().lastPathComponent + " 2.jpg"]
        let next = MessengerPhotoFile.url(in: folder, for: jpeg, from: nil, at: date) { taken.contains($0.lastPathComponent) }
        XCTAssertEqual(next.lastPathComponent, first.deletingPathExtension().lastPathComponent + " 3.jpg")
    }
}
