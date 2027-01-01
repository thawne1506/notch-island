import Foundation

/// A chat in the Messenger thread list, as the page shows it.
struct MessengerChat: Identifiable, Equatable, Decodable {
    /// Facebook's thread id, from the chat's link.
    let id: String
    let name: String
    /// The last message, as the list shows it ("You: Coming").
    let snippet: String
    /// How long ago, as Facebook writes it ("17m", "1d").
    let time: String
    let unread: Bool
    let avatar: URL?
    /// End-to-end encrypted chats live under /messages/e2ee/t/.
    let e2ee: Bool

    var threadURL: URL {
        URL(string: "https://www.facebook.com/messages/\(e2ee ? "e2ee/" : "")t/\(id)/")!
    }

    var initials: String { Self.initials(of: name) }

    static func initials(of name: String) -> String {
        let words = name.split(separator: " ").prefix(2)
        return words.compactMap(\.first).map(String.init).joined().uppercased()
    }

    /// The list the page's reader sends: a JSON array of chats. Entries that
    /// don't decode are dropped rather than failing the whole list.
    static func list(fromJSON json: String) -> [MessengerChat]? {
        guard let data = json.data(using: .utf8),
              let entries = try? JSONDecoder().decode([Lossy].self, from: data) else { return nil }
        return entries.compactMap(\.chat)
    }

    private struct Lossy: Decodable {
        let chat: MessengerChat?
        init(from decoder: Decoder) throws {
            chat = try? MessengerChat(from: decoder)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, snippet, time, unread, avatar, e2ee
    }

    init(id: String, name: String, snippet: String, time: String, unread: Bool, avatar: URL?, e2ee: Bool) {
        self.id = id
        self.name = name
        self.snippet = snippet
        self.time = time
        self.unread = unread
        self.avatar = avatar
        self.e2ee = e2ee
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        snippet = (try? c.decode(String.self, forKey: .snippet)) ?? ""
        time = (try? c.decode(String.self, forKey: .time)) ?? ""
        unread = (try? c.decode(Bool.self, forKey: .unread)) ?? false
        // Only images from Facebook's own servers.
        let avatarString = try? c.decode(String.self, forKey: .avatar)
        avatar = avatarString.flatMap(URL.init(string:)).flatMap { url in
            guard url.scheme == "https", let host = url.host()?.lowercased(),
                  host == "fbcdn.net" || host.hasSuffix(".fbcdn.net") else { return nil }
            return url
        }
        e2ee = (try? c.decode(Bool.self, forKey: .e2ee)) ?? false
        guard !id.isEmpty, id.allSatisfy(\.isNumber), !name.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "Not a chat")
        }
    }
}

/// A message in the open chat, as the page shows it.
struct MessengerMessage: Identifiable, Equatable, Decodable {
    /// Its place in the part of the chat the page has loaded.
    let id: Int
    let text: String
    /// Sent by the signed-in user (drawn on the right).
    let mine: Bool
    /// Who sent it, in a group; empty for the user's own messages.
    let sender: String
    /// A video or file with no text of its own (pictures are in `media`).
    let attachment: Bool
    /// Keys of the message's pictures, in `MessagesManager.media`.
    let media: [String]
    /// The page's label for the message, which finds it again to react to
    /// it or answer it; empty when the page gave none.
    let ref: String
    /// The message this one answers, as the page quotes it.
    let reply: Reply?
    /// The reactions under it, if any.
    let reactions: Reactions?
    /// The sender's picture, when the page shows it beside this message
    /// (the last of each run); only on Facebook's servers.
    let avatar: URL?

    struct Reactions: Equatable, Decodable {
        /// The different emoji given, at most three.
        let emoji: [String]
        /// How many people reacted.
        let count: Int
    }

    struct Reply: Equatable, Decodable {
        /// "You replied to Test Subject 2", in the page's language.
        let header: String
        let text: String
        /// Key of the quoted picture or sticker, in `MessagesManager.media`.
        let media: String?
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, mine, sender, attachment, media, ref, reply, reactions, avatar
    }

    init(id: Int, text: String, mine: Bool, sender: String, attachment: Bool, media: [String] = [],
         ref: String = "", reply: Reply? = nil, reactions: Reactions? = nil, avatar: URL? = nil) {
        self.id = id
        self.text = text
        self.mine = mine
        self.sender = sender
        self.attachment = attachment
        self.media = media
        self.ref = ref
        self.reply = reply
        self.reactions = reactions
        self.avatar = avatar
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        mine = try c.decode(Bool.self, forKey: .mine)
        sender = try c.decode(String.self, forKey: .sender)
        attachment = try c.decode(Bool.self, forKey: .attachment)
        media = (try? c.decode([String].self, forKey: .media)) ?? []
        ref = (try? c.decode(String.self, forKey: .ref)) ?? ""
        reply = try? c.decode(Reply.self, forKey: .reply)
        reactions = (try? c.decode(Reactions.self, forKey: .reactions)).flatMap { $0.emoji.isEmpty ? nil : $0 }
        avatar = (try? c.decode(String.self, forKey: .avatar)).flatMap(URL.init(string:)).flatMap { MessengerMedia.isFacebookCDN($0) ? $0 : nil }
    }
}

/// A picture from a message: the image itself (from an encrypted chat, or
/// a GIF), or its address on Facebook's servers.
struct MessengerMedia: Equatable {
    let key: String
    let data: Data?
    let url: URL?
    /// An animated sticker is a sheet of frames in a grid; 1 by 1 otherwise.
    var columns = 1
    var rows = 1

    static func decode(fromJSON json: String) -> MessengerMedia? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let key = object["key"] as? String, !key.isEmpty else { return nil }
        if let base64 = object["data"] as? String, let data = Data(base64Encoded: base64), !data.isEmpty {
            return MessengerMedia(key: key, data: data, url: nil)
        }
        if let string = object["url"] as? String, let url = URL(string: string), isFacebookCDN(url) {
            return MessengerMedia(key: key, data: nil, url: url,
                                  columns: frameCount(object["columns"]), rows: frameCount(object["rows"]))
        }
        return nil
    }

    /// Pictures are loaded only from Facebook's own servers.
    static func isFacebookCDN(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return host == "fbcdn.net" || host.hasSuffix(".fbcdn.net")
    }

    /// A sheet has at most a few dozen frames a side; anything else is 1.
    static func frameCount(_ value: Any?) -> Int {
        guard let n = value as? Int, (1...32).contains(n) else { return 1 }
        return n
    }
}

/// The open chat's latest messages, oldest first.
struct MessengerThread: Equatable, Decodable {
    let id: String
    let messages: [MessengerMessage]

    static func decode(fromJSON json: String) -> MessengerThread? {
        guard let data = json.data(using: .utf8),
              let thread = try? JSONDecoder().decode(MessengerThread.self, from: data),
              !thread.id.isEmpty, thread.id.allSatisfy(\.isNumber) else { return nil }
        return thread
    }
}

/// Facebook's sticker or GIF picker, as the page shows it.
enum MessengerPickerKind: String {
    case sticker, gif
}

struct MessengerPicker: Equatable, Decodable {
    struct Item: Identifiable, Equatable, Decodable {
        /// The picture's address, which also finds its button again.
        let src: String
        let label: String
        /// An animated sticker is a sheet of frames in a grid; 1 by 1 otherwise.
        let columns: Int
        let rows: Int
        var id: String { src }

        private enum CodingKeys: String, CodingKey { case src, label, columns, rows }

        init(src: String, label: String, columns: Int = 1, rows: Int = 1) {
            self.src = src
            self.label = label
            self.columns = columns
            self.rows = rows
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            src = try c.decode(String.self, forKey: .src)
            label = (try? c.decode(String.self, forKey: .label)) ?? ""
            columns = MessengerMedia.frameCount(try? c.decode(Int.self, forKey: .columns))
            rows = MessengerMedia.frameCount(try? c.decode(Int.self, forKey: .rows))
        }
        var url: URL? { MessengerPicker.allowedImageURL(src) }
    }

    /// A sticker pack (or the sticker search).
    struct Tab: Identifiable, Equatable, Decodable {
        let index: Int
        let label: String
        let icon: String?
        let selected: Bool
        var id: Int { index }
        var iconURL: URL? { icon.flatMap(MessengerPicker.allowedImageURL) }
    }

    let kind: String
    let items: [Item]
    let tabs: [Tab]

    static func decode(fromJSON json: String) -> MessengerPicker? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(MessengerPicker.self, from: data)
    }

    /// Pictures load only from Facebook's servers and the GIF services its
    /// picker uses.
    static func allowedImageURL(_ string: String) -> URL? {
        guard let url = URL(string: string), url.scheme == "https", let host = url.host()?.lowercased() else { return nil }
        let allowed = ["fbcdn.net", "giphy.com", "tenor.com"]
        return allowed.contains { host == $0 || host.hasSuffix(".\($0)") } ? url : nil
    }
}

/// Facebook's Forward dialog, as the page shows it: people and groups to
/// send the message to, recent ones first or those matching a search.
struct MessengerForward: Equatable, Decodable {
    struct Target: Identifiable, Equatable, Decodable {
        /// Its place in the dialog's list, which finds its button again.
        let index: Int
        let name: String
        let avatar: String?
        /// Sent to already; Facebook doesn't send twice.
        let sent: Bool
        var id: String { "\(index)|\(name)" }
        var avatarURL: URL? { avatar.flatMap(MessengerPicker.allowedImageURL) }
    }

    let targets: [Target]

    static func decode(fromJSON json: String) -> MessengerForward? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(MessengerForward.self, from: data)
    }
}

extension MessengerThread {
    /// A key per message that stays the same when older messages load above
    /// it (its place in the page doesn't): the page's label, or its content
    /// without one, and how many messages after it share that.
    /// What sits left of each message, as in Messenger: the sender's
    /// picture beside the last message of each run of theirs (the page
    /// shows one there), and the same
    /// width left empty beside the others, so their bubbles line up. The
    /// page shows a picture only beside some messages; a run without one
    /// takes one seen for the same sender, and in a chat with one other
    /// person, the chat's own.
    static func avatarSlots(for messages: [MessengerMessage], chatAvatar: URL?) -> [MessengerAvatarSlot] {
        var known: [String: URL] = [:]
        for m in messages where !m.mine { if let url = m.avatar { known[m.sender] = url } }
        let isGroup = Set(messages.filter { !$0.mine && !$0.sender.isEmpty }.map(\.sender)).count > 1
        return messages.indices.map { i in
            let m = messages[i]
            guard !m.mine else { return .none }
            let next = messages.indices.contains(i + 1) ? messages[i + 1] : nil
            // The page's own picture closes a run, even where it named no
            // sender; otherwise the run ends where the sender changes.
            let closesRun = m.avatar != nil || next == nil || next!.mine || next!.sender != m.sender
            guard closesRun else { return .gap }
            return .picture(m.avatar ?? known[m.sender] ?? (isGroup ? nil : chatAvatar))
        }
    }

    static func stableKeys(for messages: [MessengerMessage]) -> [String] {
        var seen: [String: Int] = [:]
        return messages.reversed().map { message in
            let base = message.identity
            let n = seen[base, default: 0]
            seen[base] = n + 1
            return "\(n)#\(base)"
        }.reversed()
    }

    /// The most messages kept for the open chat.
    static let historyLimit = 1000

    /// Joins the stretch of a chat the page shows now (oldest first) to the
    /// messages seen before. Facebook keeps only the messages near what it
    /// shows, so scrolling up to older ones drops the newest from the page.
    /// The stretch replaces what it overlaps (reactions change, messages are
    /// removed); what was seen before and after it stays. A stretch that
    /// overlaps nothing seen starts over.
    static func merging(_ stretch: [MessengerMessage], into history: [MessengerMessage]) -> [MessengerMessage] {
        guard let first = stretch.first, let last = stretch.last, !history.isEmpty else { return renumbered(stretch) }
        let seen = history.map(\.identity)
        let shown = stretch.map(\.identity)

        // Where the stretch starts in the history: the place it agrees with longest.
        var start: Int?
        var longest = 0
        for i in seen.indices where seen[i] == first.identity {
            var length = 0
            while length < shown.count, i + length < seen.count, seen[i + length] == shown[length] { length += 1 }
            if length >= longest { longest = length; start = i }
        }
        if start == nil {
            // The stretch begins before anything seen: it must reach into it.
            guard shown.contains(seen[0]) else { return renumbered(stretch) }
            start = 0
        }
        let from = start ?? 0
        let after = seen[from...].firstIndex(of: last.identity).map { $0 + 1 } ?? seen.count
        let joined = Array(history[..<from]) + stretch + Array(history[after...])
        return renumbered(Array(joined.suffix(historyLimit)))
    }

    /// Whether `merged` starts with messages older than anything in
    /// `history`: the page brought earlier ones.
    static func gainedEarlier(_ merged: [MessengerMessage], than history: [MessengerMessage]) -> Bool {
        guard let oldest = history.first?.identity else { return !merged.isEmpty }
        guard let at = merged.firstIndex(where: { $0.identity == oldest }) else { return false }
        return at > 0
    }

    private static func renumbered(_ messages: [MessengerMessage]) -> [MessengerMessage] {
        messages.enumerated().map { index, m in
            m.id == index ? m : MessengerMessage(id: index, text: m.text, mine: m.mine, sender: m.sender,
                                                 attachment: m.attachment, media: m.media, ref: m.ref,
                                                 reply: m.reply, reactions: m.reactions, avatar: m.avatar)
        }
    }
}

extension MessengerMessage {
    /// What tells the message apart from its neighbours: the page's label
    /// (its time, sender and content), or its content without one.
    var identity: String {
        ref.isEmpty ? "\(mine ? "me" : sender)|\(text)|\(media.joined(separator: ","))" : ref
    }

    func replacingReply(_ reply: Reply?) -> MessengerMessage {
        MessengerMessage(id: id, text: text, mine: mine, sender: sender, attachment: attachment,
                         media: media, ref: ref, reply: reply, reactions: reactions, avatar: avatar)
    }
}

/// What replies quoted, kept by the reply's page label. In an encrypted
/// chat Facebook fills a reply's quote only in the session it was sent or
/// first loaded in; after the page loads again the quote is empty, so the
/// app shows what it saw before.
struct MessengerQuoteStore: Codable, Equatable {
    struct Quote: Codable, Equatable {
        let text: String
        let url: URL?
        let data: Data?
        var columns = 1
        var rows = 1

        var hasPicture: Bool { url != nil || data != nil }
    }

    private struct Entry: Codable, Equatable {
        let ref: String
        let quote: Quote
    }

    /// Oldest first.
    private var entries: [Entry] = []

    static let limit = 150
    /// Larger pictures keep only their address, if they have one.
    static let pictureDataLimit = 200 * 1024

    func quote(for ref: String) -> Quote? {
        entries.last { $0.ref == ref }?.quote
    }

    /// Saves a quote; true when that changed what is kept.
    @discardableResult
    mutating func remember(_ quote: Quote, for ref: String) -> Bool {
        guard !ref.isEmpty, quote.hasPicture || !quote.text.isEmpty else { return false }
        var quote = quote
        if let data = quote.data, data.count > Self.pictureDataLimit {
            quote = Quote(text: quote.text, url: quote.url, data: nil, columns: quote.columns, rows: quote.rows)
            guard quote.hasPicture || !quote.text.isEmpty else { return false }
        }
        if self.quote(for: ref) == quote { return false }
        entries.removeAll { $0.ref == ref }
        entries.append(Entry(ref: ref, quote: quote))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        return true
    }

    var count: Int { entries.count }
}

/// What the chat shows left of a message.
enum MessengerAvatarSlot: Equatable {
    /// The user's own message: nothing.
    case none
    /// Inside a run: room the size of a picture.
    case gap
    /// The last message of a run: the sender's picture, or their initials.
    case picture(URL?)
}
