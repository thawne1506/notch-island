import AppKit
import Defaults
import UniformTypeIdentifiers
import WebKit

/// Messenger for the Messages tab, read from facebook.com/messages in a web
/// page the user never sees.
///
/// The user signs in on Facebook's own page, in a window this manager shows
/// for that; the session lives in a website data store of its own, apart
/// from every other web view in the app. Nothing is sent anywhere but
/// Facebook, and the page only receives what it would in a browser tab.
///
/// The approach and its traps come from UniMess (written by this app's
/// owner): Facebook lands on the news feed after signing in, not on
/// Messages; a checkpoint needs `fbsbx.com`; and "signed in" does not mean
/// "receiving", since a dialog can stop the page while nobody sees it.
@MainActor
final class MessagesManager: NSObject, ObservableObject {
    static let shared = MessagesManager()

    enum Status: Equatable {
        /// The Messages tab is turned off; no page is loaded.
        case off
        case loading
        case signedOut
        /// Facebook stopped on a page that needs the user (a checkpoint,
        /// two-factor code, a confirmation).
        case needsAttention
        case ready
    }

    @Published private(set) var status: Status = .off {
        didSet { if status != oldValue { settleChatList() } }
    }
    /// The chat list has come, or long enough has passed since Messenger
    /// opened that an empty list really is empty. Messenger opens a few
    /// seconds before it draws its chats.
    @Published private(set) var chatListSettled = false
    private var settleTask: Task<Void, Never>?

    private func settleChatList() {
        settleTask?.cancel()
        guard status == .ready else { chatListSettled = false; return }
        guard chats.isEmpty else { chatListSettled = true; return }
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            self?.chatListSettled = true
        }
    }
    /// Chats with unread messages, as Facebook counts them in the page title.
    @Published private(set) var unreadCount = 0
    /// When the unread count last went up: orders Messenger among the
    /// closed notch's other news.
    private(set) var lastUnreadAt: Date?
    /// The thread list, newest first, as the page shows it.
    @Published private(set) var chats: [MessengerChat] = []
    /// The chat the user opened from the notch; the page shows it too.
    @Published private(set) var openChatID: String?
    /// The open chat's latest messages, oldest first.
    @Published private(set) var messages: [MessengerMessage] = []
    /// Pictures in messages, by the key the page gave them.
    @Published private(set) var media: [String: MessengerMedia] = [:]

    static let startURL = URL(string: "https://www.facebook.com/messages")!

    /// The data store that holds the Facebook session, fixed so the session
    /// survives relaunches. Its own store, so signing out here signs out of
    /// nothing else.
    private static let dataStoreID = UUID(uuidString: "6E0F5C1A-3B8D-4E2A-9C47-5D1B2A7F9E31")!

    private var webView: WKWebView?
    private var window: NSWindow?
    private var observations: [NSKeyValueObservation] = []
    private var settingTask: Task<Void, Never>?
    /// When the page was last sent back to Messages from elsewhere on
    /// Facebook, so a page that keeps leaving is not chased forever.
    private var returnsToMessages: [Date] = []

    private override init() {
        super.init()
    }

    /// Follows the Messages setting: loads the page while it is on, and
    /// drops it, with its memory, when it is turned off.
    func observeSetting() {
        guard settingTask == nil else { return }
        settingTask = Task { [weak self] in
            for await enabled in Defaults.updates(.enableMessagesFeature) {
                guard let self else { return }
                if enabled { self.start() } else { self.stop() }
            }
        }
    }

    // MARK: - Page lifecycle

    private func start() {
        guard webView == nil else { return }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
        // Keep running while out of any window: that is where the page spends
        // its time (the default suspends it).
        configuration.preferences.inactiveSchedulingPolicy = .none
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.pageQuietingScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        // The reader runs in a script world of its own: it sees the page's
        // DOM, but the page's scripts can't see it or post to the app.
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.threadListReaderScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
        configuration.userContentController.add(
            ScriptMessageProxy(owner: self), contentWorld: .defaultClient, name: Self.messageHandlerName
        )
        configuration.userContentController.add(
            ScriptMessageProxy(owner: self), contentWorld: .defaultClient, name: Self.threadHandlerName
        )
        configuration.userContentController.add(
            ScriptMessageProxy(owner: self), contentWorld: .defaultClient, name: Self.mediaHandlerName
        )

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 760), configuration: configuration)
        webView.customUserAgent = Self.safariUserAgent()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observations = [
            webView.observe(\.title, options: [.new]) { [weak self] webView, _ in
                let title = webView.title
                Task { @MainActor in self?.titleChanged(title) }
            },
            // Facebook moves between its pages without loading a new one, so
            // the URL is watched rather than page loads alone.
            webView.observe(\.url, options: [.new]) { [weak self] webView, _ in
                let url = webView.url
                Task { @MainActor in self?.urlChanged(url) }
            },
        ]
        self.webView = webView
        status = .loading
        webView.load(URLRequest(url: Self.startURL))
    }

    private func stop() {
        observations = []
        webView?.configuration.userContentController.removeAllScriptMessageHandlers()
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView?.removeFromSuperview()
        webView = nil
        window?.orderOut(nil)
        window = nil
        returnsToMessages = []
        isReading = false
        unreadCount = 0
        chats = []
        openChatID = nil
        messages = []
        status = .off
    }

    /// Whether the user has a chat in front of them in the notch.
    private var isReading = false

    /// Facebook marks a chat as seen only while its page has focus, which a
    /// page never on screen doesn't have. While the notch shows a chat, the
    /// page is told it has focus, so the chat open there is marked as seen
    /// (and new messages in it too, as they arrive); otherwise it is told it
    /// lost focus, so nothing is marked seen behind the user's back.
    func setReading(_ reading: Bool) {
        guard reading != isReading else { return }
        isReading = reading
        webView?.evaluateJavaScript(Self.focusScript(reading))
    }

    private static func focusScript(_ focused: Bool) -> String {
        """
        (() => {
          window.__notchIslandFocused = \(focused);
          window.dispatchEvent(new FocusEvent('\(focused ? "focus" : "blur")'));
          document.dispatchEvent(new Event('visibilitychange'));
        })();
        """
    }

    /// Opens a chat in the page, so its messages can be read and answered.
    /// Facebook marks it as seen while the notch shows it (`setReading`).
    func select(_ chat: MessengerChat) {
        guard openChatID != chat.id else { return }
        if pickerKind != nil { Task { await closePicker() } }
        if forward != nil { Task { await closeForward() } }
        openChatID = chat.id
        messages = []
        reachedChatStart = false
        attachments = []
        replyingTo = nil
        sendError = nil
        // Following the list's own link moves the page without reloading it.
        webView?.callAsyncJavaScript(
            Self.openThreadScript, arguments: ["id": chat.id], in: nil, in: .defaultClient
        ) { [weak self] result in
            Task { @MainActor in
                guard let self, (try? result.get()) as? Bool != true else { return }
                self.webView?.load(URLRequest(url: chat.threadURL))
            }
        }
    }

    /// Set when the last message couldn't be sent.
    @Published private(set) var sendError: String?
    @Published private(set) var isSending = false
    /// Files to send with the next message in the open chat.
    @Published private(set) var attachments: [URL] = []

    /// Facebook takes files up to 100 MB; the files go to the page through
    /// memory, so a smaller limit keeps that reasonable.
    static let attachmentSizeLimit = 25 * 1024 * 1024

    /// Adds files to the next message; ones too large are left out, and
    /// say so.
    func addAttachments(_ urls: [URL]) {
        var tooLarge: [String] = []
        for url in urls where !attachments.contains(url) {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > Self.attachmentSizeLimit {
                tooLarge.append(url.lastPathComponent)
            } else {
                attachments.append(url)
            }
        }
        sendError = tooLarge.isEmpty ? nil
            : String(localized: "Over 25 MB, send in Messenger: \(tooLarge.joined(separator: ", "))")
    }

    func removeAttachment(_ url: URL) {
        attachments.removeAll { $0 == url }
    }

    /// Sends a message in the open chat, with any attached files: the files
    /// go into Facebook's own file picker, the text into its message box,
    /// and the message is sent the way pressing Return would.
    @discardableResult
    func send(_ text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let webView, let id = openChatID, !text.isEmpty || !attachments.isEmpty, !isSending else { return false }
        isSending = true
        defer { isSending = false }
        let files: [[String: String]] = attachments.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            return ["name": url.lastPathComponent, "type": type, "data": data.base64EncodedString()]
        }
        guard files.count == attachments.count else {
            sendError = String(localized: "A file couldn't be read.")
            return false
        }
        let result = try? await webView.callAsyncJavaScript(
            Self.sendScript, arguments: ["id": id, "text": text, "files": files], in: nil, contentWorld: .defaultClient
        )
        let outcome = result as? String ?? "error"
        if outcome == "sent" {
            attachments = []
            replyingTo = nil
            sendError = nil
        } else {
            sendError = String(localized: "Couldn't send. Open Messenger to send it there.")
        }
        return outcome == "sent"
    }

    // MARK: Stickers and GIFs

    /// Facebook's sticker or GIF picker, open in the page for the open chat.
    @Published private(set) var picker: MessengerPicker?
    @Published private(set) var pickerKind: MessengerPickerKind?
    @Published private(set) var isPickerBusy = false

    func openPicker(_ kind: MessengerPickerKind) async {
        pickerKind = kind
        picker = nil
        await runPicker(["action": "open", "kind": kind.rawValue])
    }

    func searchPicker(_ query: String) async {
        await runPicker(["action": "search", "query": query])
    }

    func selectPickerTab(_ tab: MessengerPicker.Tab) async {
        await runPicker(["action": "tab", "index": tab.index])
    }

    func loadMorePicker() async {
        guard !isPickerBusy else { return }
        await runPicker(["action": "more"])
    }

    /// Sends the sticker or GIF: Facebook sends one as soon as it is picked.
    func sendPickerItem(_ item: MessengerPicker.Item) async {
        guard let id = openChatID, let webView else { return }
        isPickerBusy = true
        defer { isPickerBusy = false }
        let result = try? await webView.callAsyncJavaScript(
            Self.pickerScript,
            arguments: ["action": "send", "src": item.src, "id": id, "kind": pickerKind?.rawValue ?? ""],
            in: nil, contentWorld: .defaultClient
        )
        if result as? String == "sent" {
            sendError = nil
            replyingTo = nil
            await closePicker()
        } else {
            sendError = String(localized: "Couldn't send. Open Messenger to send it there.")
        }
    }

    func closePicker() async {
        let kind = pickerKind
        pickerKind = nil
        picker = nil
        guard let kind, let webView else { return }
        _ = try? await webView.callAsyncJavaScript(
            Self.pickerScript, arguments: ["action": "close", "kind": kind.rawValue], in: nil, contentWorld: .defaultClient
        )
    }

    private func runPicker(_ arguments: [String: Any]) async {
        guard let webView, let kind = pickerKind else { return }
        isPickerBusy = true
        defer { isPickerBusy = false }
        var arguments = arguments
        arguments["kind"] = kind.rawValue
        let result = try? await webView.callAsyncJavaScript(
            Self.pickerScript, arguments: arguments, in: nil, contentWorld: .defaultClient
        )
        guard pickerKind == kind else { return }
        if let json = result as? String, let picker = MessengerPicker.decode(fromJSON: json) {
            self.picker = picker
        } else if picker == nil {
            sendError = String(localized: "Messenger's picker didn't open. Open Messenger to send it there.")
            pickerKind = nil
        }
    }

    // MARK: Reactions, replies and the message menu

    /// The message the next one answers, while Facebook's reply is set up.
    @Published private(set) var replyingTo: MessengerMessage?

    /// The quick reactions, in the order Facebook's reaction bar shows them.
    static let reactions = ["❤️", "😆", "😮", "😢", "😡", "👍"]

    /// Reacts to a message with one of the quick reactions; picking the
    /// reaction already given takes it back, as in Messenger.
    func react(to message: MessengerMessage, with index: Int) async {
        guard Self.reactions.indices.contains(index) else { return }
        switch await runAction("react", on: message, ["index": index]) {
        case "done":
            sendError = nil
        case "unconfirmed":
            sendError = String(localized: "The reaction may not have gone through. Check in Messenger.")
        default:
            sendError = String(localized: "Couldn't react. Open Messenger to react there.")
        }
    }

    func reply(to message: MessengerMessage) async {
        if await runAction("reply", on: message) == "done" {
            replyingTo = message
        } else {
            sendError = String(localized: "Couldn't reply to that message.")
        }
    }

    // MARK: Forward

    /// Facebook's Forward dialog, while it is open: shown in place of the
    /// messages.
    @Published private(set) var forward: MessengerForward?
    @Published private(set) var isForwardBusy = false

    func searchForward(_ query: String) async {
        await updateForward("search", ["query": query])
    }

    func sendForward(to target: MessengerForward.Target) async {
        await updateForward("send", ["index": target.index, "name": target.name])
    }

    func closeForward() async {
        forward = nil
        _ = await runForward("close")
    }

    private func updateForward(_ action: String, _ extra: [String: Any]) async {
        guard forward != nil, !isForwardBusy else { return }
        isForwardBusy = true
        defer { isForwardBusy = false }
        if let dialog = await runForward(action, extra) {
            forward = dialog
        } else {
            // The dialog went away in the page.
            forward = nil
        }
    }

    private func runForward(_ action: String, _ extra: [String: Any] = [:]) async -> MessengerForward? {
        guard let webView else { return nil }
        var arguments: [String: Any] = ["action": action, "query": "", "index": 0, "name": ""]
        arguments.merge(extra) { $1 }
        let json = try? await webView.callAsyncJavaScript(
            Self.forwardScript, arguments: arguments, in: nil, contentWorld: .defaultClient
        ) as? String
        return json.flatMap(MessengerForward.decode(fromJSON:))
    }

    /// Reads and works Facebook's Forward dialog: a search field, and a
    /// row per person or group with its picture, its name and a Send button
    /// ("Send to Test Subject 1") that turns into Sent.
    private static let forwardScript = """
    const sleep = ms => new Promise(r => setTimeout(r, ms));
    const find = () => [...document.querySelectorAll('[role="dialog"]')].reverse()
      .find(d => d.querySelector('input[type="search"]')
        && [...d.querySelectorAll('[role="button"][aria-label]')].some(b => b.innerText.trim()));
    // The dialog appears before its search field and list are drawn.
    let dialog = find();
    for (let i = 0; !dialog && action === 'read' && i < 20; i++) { await sleep(150); dialog = find(); }
    if (!dialog) return null;
    const input = dialog.querySelector('input[type="search"]');
    const rowOf = button => {
      let row = button;
      for (let i = 0; i < 6 && row && !row.querySelector('img, image'); i++) row = row.parentElement;
      return row && !row.contains(input) ? row : null;
    };
    // A row's button has text (Send, Sent); the dialog's close button is an icon.
    const buttons = () => [...dialog.querySelectorAll('[role="button"][aria-label]')]
      .filter(b => b.innerText.trim() && rowOf(b));
    const nameOf = (button, row) => row.innerText.split('\\n').map(s => s.trim())
      .filter(s => s && s !== button.innerText.trim())[0] || button.getAttribute('aria-label');
    const read = () => {
      const list = buttons();
      // Most rows say Send; one that says something else was sent to.
      const counts = {};
      for (const b of list) counts[b.innerText.trim()] = (counts[b.innerText.trim()] || 0) + 1;
      const send = Object.keys(counts).sort((a, b) => counts[b] - counts[a])[0];
      return JSON.stringify({ targets: list.map((b, index) => {
        const row = rowOf(b);
        const image = row.querySelector('image'), img = row.querySelector('img');
        return {
          index, name: nameOf(b, row),
          avatar: image ? (image.getAttribute('xlink:href') || image.getAttribute('href')) : (img ? img.src : null),
          sent: b.getAttribute('aria-disabled') === 'true' || (list.length > 1 && b.innerText.trim() !== send)
        };
      }) });
    };
    if (action === 'read') return read();
    if (action === 'close') {
      const close = [...dialog.querySelectorAll('[role="button"][aria-label]')].find(b => !b.innerText.trim() && !rowOf(b));
      if (close) close.click();
      return null;
    }
    if (action === 'search') {
      const before = read();
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, query);
      input.dispatchEvent(new Event('input', { bubbles: true }));
      for (let i = 0; i < 20; i++) { await sleep(150); if (read() !== before) break; }
      await sleep(200);
      return read();
    }
    if (action === 'send') {
      // The row at that place, if it is still the one asked for.
      const list = buttons();
      let button = list[index];
      if (!button || nameOf(button, rowOf(button)) !== name) button = list.find(b => nameOf(b, rowOf(b)) === name);
      if (!button) return read();
      const before = button.innerText.trim();
      button.click();
      for (let i = 0; i < 20; i++) {
        await sleep(150);
        if (!document.contains(button) || button.innerText.trim() !== before || button.getAttribute('aria-disabled') === 'true') break;
      }
      return read();
    }
    return read();
    """

    // MARK: Pictures at full size

    /// A larger copy of a photo from an encrypted chat (the messages carry
    /// a small one); nil when there is none, or the picture is on
    /// Facebook's servers already, or a GIF that is whole already.
    func fullPicture(for key: String) async -> Data? {
        guard let picture = media[key], let data = picture.data, let webView,
              !data.starts(with: Array("GIF8".utf8)) else { return nil }
        let result = try? await webView.callAsyncJavaScript(
            "return window.notchIslandFullPicture ? await window.notchIslandFullPicture(key) : null",
            arguments: ["key": key], in: nil, contentWorld: .defaultClient
        )
        return (result as? String).flatMap { Data(base64Encoded: $0) }
    }

    // MARK: Earlier messages

    /// The page starts a chat with only its latest messages.
    @Published private(set) var isLoadingEarlier = false
    /// Nothing older came the last time: the start of the chat.
    @Published private(set) var reachedChatStart = false

    /// Has the page load older messages in the open chat.
    func loadEarlierMessages() async {
        guard !isLoadingEarlier, !reachedChatStart, let webView, let id = openChatID else { return }
        isLoadingEarlier = true
        defer { isLoadingEarlier = false }
        let outcome = try? await webView.callAsyncJavaScript(
            Self.messageActionScript, arguments: ["action": "loadEarlier", "id": id, "ref": "", "index": 0, "item": ""],
            in: nil, contentWorld: .defaultClient
        ) as? String
        if outcome == "none", openChatID == id { reachedChatStart = true }
    }

    func cancelReply() async {
        replyingTo = nil
        guard let webView, let id = openChatID else { return }
        _ = try? await webView.callAsyncJavaScript(
            Self.messageActionScript, arguments: ["action": "cancelReply", "id": id, "ref": "", "index": 0, "item": ""],
            in: nil, contentWorld: .defaultClient
        )
    }

    /// What Facebook's menu offers for a message ("Unsend", "Pin",
    /// "Forward"…), in the page's language.
    func menuItems(for message: MessengerMessage) async -> [String] {
        guard let json = await runAction("menu", on: message),
              let data = json.data(using: .utf8),
              let items = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return items
    }

    /// Picks an item in a message's menu. Unsend and Remove ask which
    /// people to remove it for (`choice`: 0 everyone, 1 just the user);
    /// anything that needs more than a click (Forward, Report, Edit) is
    /// finished in the Messenger window.
    func perform(_ item: String, on message: MessengerMessage, choice: Int = 0) async {
        let outcome = await runAction("menuItem", on: message, ["item": item, "index": choice])
        switch outcome {
        case "done":
            sendError = nil
        case "dialog":
            // Forward is answered in the notch; anything else in the window.
            if let dialog = await runForward("read") {
                forward = dialog
            } else {
                showWindow()
            }
        default:
            sendError = String(localized: "Couldn't do that here. Open Messenger to do it there.")
        }
    }

    private func runAction(_ action: String, on message: MessengerMessage, _ extra: [String: Any] = [:]) async -> String? {
        guard let webView, let id = openChatID, !message.ref.isEmpty else { return nil }
        var arguments: [String: Any] = ["action": action, "id": id, "ref": message.ref, "index": 0, "item": ""]
        arguments.merge(extra) { $1 }
        return try? await webView.callAsyncJavaScript(
            Self.messageActionScript, arguments: arguments, in: nil, contentWorld: .defaultClient
        ) as? String
    }

    /// Works a message's own controls in the page: hovering a message shows
    /// three buttons (react, reply, more) in its "Message actions" toolbar.
    /// The message is found again by its block's label (`ref`), which holds
    /// its time, sender and content.
    private static let messageActionScript = """
    const sleep = ms => new Promise(r => setTimeout(r, ms));
    if (!new RegExp('/messages/(?:e2ee/)?t/' + id + '(?:/|$)').test(location.pathname)) return 'wrong-chat';
    const escape = () => document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
    if (action === 'cancelReply') {
      const cancel = [...document.querySelectorAll('[role="button"][aria-label]')].find(b => /cancel reply/i.test(b.getAttribute('aria-label')));
      if (cancel) cancel.click();
      return 'done';
    }
    const log = document.querySelector('[role="log"]');
    if (!log) return 'no-chat';
    if (action === 'loadEarlier') {
      // Facebook loads older messages as its chat scrolls up, and keeps
      // only the messages near what it shows. So scroll up a part of a
      // screen at a time, giving the reader (300 ms behind) time to see
      // each stretch, which overlaps the last: the app joins them. Stop
      // after about 20 new messages, or when none come for a while (the
      // start of the chat). Then back to the newest, where it was.
      // A chat that has just opened may hold only its last message or two
      // under a loading block, too short to scroll yet: that is not the
      // start of the chat, so the scroller is whatever block scrolls, full
      // or not, and the page gets longer to answer while it is loading.
      const scrollerOf = () => [log, ...log.querySelectorAll('*')].find(e =>
        /auto|scroll/.test(getComputedStyle(e).overflowY) && e.clientHeight > 100);
      const loading = () => !!log.querySelector('[role="progressbar"]');
      const labels = () => [...log.querySelectorAll('[role="article"]')].map(a => {
        const holder = a.querySelector('[aria-label]:not([role])');
        return holder ? holder.getAttribute('aria-label') : '';
      });
      const seen = new Set(labels());
      let found = 0;
      let lastNew = Date.now();
      while (found < 20 && Date.now() - lastNew < (loading() ? 8000 : 4000)) {
        const scroller = scrollerOf();
        if (scroller) {
          // Already at the top, setting scrollTop changes nothing; a wheel
          // turn upwards is what asks the page for more.
          if (scroller.scrollTop <= 1) {
            scroller.dispatchEvent(new WheelEvent('wheel', { deltaY: -400, bubbles: true, cancelable: true }));
          }
          scroller.scrollTop = Math.max(0, scroller.scrollTop - scroller.clientHeight * 0.7);
          scroller.dispatchEvent(new Event('scroll'));
        }
        await sleep(600);
        for (const label of labels()) {
          if (!seen.has(label)) { seen.add(label); found++; lastNew = Date.now(); }
        }
      }
      await sleep(400);
      const scroller = scrollerOf();
      if (scroller) scroller.scrollTop = scroller.scrollHeight;
      if (found) return 'more';
      // Still loading, or nothing to scroll: it may be slow, not the start.
      return loading() || !scroller || scroller.scrollHeight <= scroller.clientHeight ? 'waiting' : 'none';
    }
    const labelOf = article => {
      const holder = article.querySelector('[aria-label]:not([role])');
      return holder ? holder.getAttribute('aria-label') : '';
    };
    const findArticle = () => [...log.querySelectorAll('[role="article"]')].reverse().find(a => labelOf(a) === ref);
    let article = findArticle();
    // An older message Facebook has dropped from the page (it keeps only
    // those near what it shows): scroll up until it is back, a part of a
    // screen at a time, and to the newest again a little after, so the
    // chat's new messages keep coming.
    if (!article) {
      const scroller = [...log.querySelectorAll('*')].find(e =>
        /auto|scroll/.test(getComputedStyle(e).overflowY) && e.scrollHeight > e.clientHeight);
      if (!scroller) return 'gone';
      const started = Date.now();
      let lastTop = -1, still = Date.now();
      while (!article && Date.now() - started < 15000) {
        scroller.scrollTop = Math.max(0, scroller.scrollTop - scroller.clientHeight * 0.7);
        scroller.dispatchEvent(new Event('scroll'));
        await sleep(400);
        article = findArticle();
        // At the top with nothing more coming: the message isn't there.
        if (scroller.scrollTop !== lastTop) { lastTop = scroller.scrollTop; still = Date.now(); }
        else if (Date.now() - still > 3000) break;
      }
      setTimeout(() => { scroller.scrollTop = scroller.scrollHeight; }, article ? 6000 : 0);
      if (!article) return 'gone';
    }
    article.scrollIntoView({ block: 'nearest' });
    const hover = () => {
      const r = article.getBoundingClientRect();
      const at = { bubbles: true, clientX: r.left + r.width / 2, clientY: r.top + r.height / 2 };
      for (const type of ['pointerover', 'mouseover', 'mousemove']) {
        article.dispatchEvent(new (type.startsWith('pointer') ? PointerEvent : MouseEvent)(type, at));
      }
    };
    // The hover buttons: react, reply and more under a text message;
    // forward, react and more under a picture, whose reply is in the menu.
    // Found by their labels, with more always last.
    const controls = async () => {
      for (let i = 0; i < 10; i++) {
        hover();
        await sleep(100);
        const toolbar = article.querySelector('[role="toolbar"]');
        const buttons = toolbar ? [...toolbar.querySelectorAll('[role="button"][aria-label]')] : [];
        if (buttons.length >= 3) return buttons;
      }
      return null;
    };
    const waitFor = async find => { for (let i = 0; i < 15; i++) { await sleep(100); const f = find(); if (f) return f; } return null; };
    const buttons = await controls();
    if (!buttons) return 'no-controls';
    const named = pattern => buttons.find(b => pattern.test(b.getAttribute('aria-label')));
    const moreButton = buttons[buttons.length - 1];
    const forwardButton = named(/forward/i);
    const reactButton = named(/react|emoji/i) || (forwardButton ? buttons[1] : buttons[0]);
    const replyButton = named(/reply/i) || (forwardButton ? null : buttons[1]);
    const menuItems = () => [...document.querySelectorAll('[role="menuitem"]')].filter(e => e.getBoundingClientRect().width > 0);
    const isReply = e => /^reply$/i.test(e.innerText.trim());

    if (action === 'reply') {
      if (replyButton) {
        replyButton.click();
      } else {
        moreButton.click();
        const items = await waitFor(() => { const f = menuItems(); return f.length ? f : null; });
        const reply = items && items.find(isReply);
        if (!reply) { escape(); return 'no-reply'; }
        reply.click();
      }
      // Facebook shows the message being answered over the message box.
      const replying = await waitFor(() => [...document.querySelectorAll('[role="button"][aria-label]')]
        .find(b => /cancel reply/i.test(b.getAttribute('aria-label'))));
      return replying ? 'done' : 'not-taken';
    }
    if (action === 'react') {
      reactButton.click();
      const choices = await waitFor(() => {
        const items = [...document.querySelectorAll('[role="menu"] [role="menuitemradio"]')];
        return items.length >= 6 ? items : null;
      });
      if (!choices) { escape(); return 'no-reactions'; }
      // The reaction bar doesn't take clicks: each choice is a "press" that
      // starts on pointerdown and finishes on a release it listens for only
      // after that, or on Return from the keyboard. Return goes first; then
      // a press with time between down and up. It counts only once the
      // message shows one more emoji.
      const choice = choices[index];
      const emojiCount = () => [...article.querySelectorAll('img')].filter(i => i.src.includes('emoji.php')).length;
      const before = emojiCount();
      const closed = () => !document.contains(choice) || choice.getBoundingClientRect().width === 0;
      const key = type => choice.dispatchEvent(new KeyboardEvent(type, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true }));
      choice.focus();
      key('keydown');
      key('keyup');
      if (!(await waitFor(closed))) {
        const target = choice.querySelector('img') || choice;
        const box = target.getBoundingClientRect();
        const at = { bubbles: true, cancelable: true, composed: true, button: 0, buttons: 1,
                     clientX: box.left + box.width / 2, clientY: box.top + box.height / 2,
                     pointerId: 1, pointerType: 'mouse', isPrimary: true };
        target.dispatchEvent(new PointerEvent('pointerdown', at));
        target.dispatchEvent(new MouseEvent('mousedown', at));
        await sleep(120);
        const up = { ...at, buttons: 0 };
        target.dispatchEvent(new PointerEvent('pointerup', up));
        target.dispatchEvent(new MouseEvent('mouseup', up));
        target.dispatchEvent(new MouseEvent('click', up));
        if (!(await waitFor(closed))) { escape(); return 'not-taken'; }
      }
      for (let i = 0; i < 20; i++) {
        if (emojiCount() !== before) return 'done';
        await sleep(150);
      }
      return 'unconfirmed';
    }
    // A picture's Forward is a button of its own; the app lists it with
    // the menu. Reply has its own button in the app, so it isn't listed.
    const forwardName = forwardButton ? forwardButton.getAttribute('aria-label').trim() : '';
    const dialogsBefore = document.querySelectorAll('[role="dialog"]').length;
    let chosen = null;
    if (action === 'menuItem' && forwardButton && item === forwardName) {
      chosen = forwardButton;
    } else {
      moreButton.click();
      const items = await waitFor(() => { const f = menuItems(); return f.length ? f : null; });
      if (!items) return action === 'menu' ? JSON.stringify(forwardName ? [forwardName] : []) : 'no-menu';
      if (action === 'menu') {
        const names = items.filter(e => !isReply(e)).map(e => e.innerText.trim()).filter(Boolean);
        escape();
        return JSON.stringify(forwardName ? [forwardName, ...names] : names);
      }
      chosen = items.find(e => e.innerText.trim() === item);
      if (!chosen) { escape(); return 'gone'; }
    }
    chosen.click();
    const dialog = await waitFor(() => {
      const all = document.querySelectorAll('[role="dialog"]');
      return all.length > dialogsBefore ? all[all.length - 1] : null;
    });
    if (!dialog) return 'done';
    // Unsend and Remove ask whom to remove it for, then confirm; the app
    // has asked already. Anything else is finished in Messenger's window.
    const confirm = [...dialog.querySelectorAll('[role="button"]')].find(b => /^(remove|unsend)$/i.test((b.getAttribute('aria-label') || b.innerText).trim()));
    if (!/^(unsend|remove)$/i.test(item) || !confirm) return 'dialog';
    const options = [...dialog.querySelectorAll('input[type="radio"]')];
    if (options[index]) { options[index].click(); await sleep(200); }
    confirm.click();
    await sleep(600);
    return 'done';
    """

    /// Opens a chat in the Messenger window.
    func open(_ chat: MessengerChat) {
        webView?.load(URLRequest(url: chat.threadURL))
        showWindow()
    }

    /// Shows the page in a window, to sign in or to answer what Facebook asks.
    func showWindow() {
        guard let webView else { return }
        let window = self.window ?? makeWindow()
        self.window = window
        if webView.superview !== window.contentView {
            webView.frame = window.contentView?.bounds ?? webView.frame
            webView.autoresizingMask = [.width, .height]
            window.contentView?.addSubview(webView)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Signs out of Facebook here: removes every cookie and stored item of
    /// this page's data store, then loads the sign-in page again.
    func signOut() async {
        guard let store = webView?.configuration.websiteDataStore else { return }
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        quoteStore = MessengerQuoteStore()
        pendingQuotes = [:]
        try? FileManager.default.removeItem(at: Self.quotesFile)
        unreadCount = 0
        chats = []
        status = .loading
        webView?.load(URLRequest(url: Self.startURL))
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Messenger")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    // MARK: - Reading the page

    private func titleChanged(_ title: String?) {
        let count = Self.unreadCount(fromTitle: title, previous: unreadCount)
        if count > unreadCount { lastUnreadAt = Date() }
        unreadCount = count
    }

    private func urlChanged(_ url: URL?) {
        guard let url, webView != nil else { return }
        switch Self.pageKind(of: url) {
        case .messages:
            // Facebook can show its sign-in form at the Messages address
            // too; the page is checked once it has loaded.
            if status != .ready { checkForSignInForm() }
        case .signIn:
            unreadCount = 0
            chats = []
            status = .signedOut
        case .attention:
            status = .needsAttention
        case .elsewhere:
            // After signing in Facebook lands on the news feed: back to
            // Messages, a few times at most.
            let now = Date()
            returnsToMessages = returnsToMessages.filter { now.timeIntervalSince($0) < 120 }
            if returnsToMessages.count < 3 {
                returnsToMessages.append(now)
                webView?.load(URLRequest(url: Self.startURL))
            } else {
                status = .needsAttention
            }
        }
    }

    private func checkForSignInForm() {
        webView?.evaluateJavaScript("!!document.querySelector('input[name=\"pass\"]')") { [weak self] result, _ in
            Task { @MainActor in
                guard let self, let webView = self.webView,
                      let url = webView.url, Self.pageKind(of: url) == .messages else { return }
                if (result as? Bool) == true {
                    self.unreadCount = 0
                    self.chats = []
                    self.status = .signedOut
                } else {
                    self.status = .ready
                    self.titleChanged(webView.title)
                }
            }
        }
    }

    fileprivate func receivedMedia(_ body: Any) {
        guard let json = body as? String, let item = MessengerMedia.decode(fromJSON: json) else { return }
        // Keys are new for every page load; a long session keeps the last
        // few hundred (and the saved quotes' pictures).
        if media.count > 300 { media = media.filter { $0.key.hasPrefix(Self.savedQuoteKeyPrefix) } }
        media[item.key] = item
        // A quote's picture often arrives after the reply that holds it.
        if let pending = pendingQuotes.removeValue(forKey: item.key) {
            saveQuote(text: pending.text, picture: item, for: pending.ref)
        }
    }

    fileprivate func receivedThread(_ body: Any) {
        guard let json = body as? String, let thread = MessengerThread.decode(fromJSON: json),
              thread.id == openChatID else { return }
        let filled = MessengerThread.merging(thread.messages.map(fillingQuote), into: messages)
        // Older messages arrived after all: the chat's start wasn't reached.
        if reachedChatStart, MessengerThread.gainedEarlier(filled, than: messages) { reachedChatStart = false }
        if filled != messages { messages = filled }
    }

    // MARK: Saved quotes

    private static let savedQuoteKeyPrefix = "saved-quote-"
    private lazy var quoteStore: MessengerQuoteStore = Self.loadQuotes()
    /// Quotes waiting for their picture: picture key → reply.
    private var pendingQuotes: [String: (ref: String, text: String)] = [:]

    /// Saves a reply's quote when Facebook shows it, and shows the saved one
    /// when Facebook leaves it empty.
    private func fillingQuote(_ message: MessengerMessage) -> MessengerMessage {
        guard let reply = message.reply, !message.ref.isEmpty else { return message }
        if reply.media != nil || !reply.text.isEmpty {
            if let key = reply.media {
                if let picture = media[key] {
                    saveQuote(text: reply.text, picture: picture, for: message.ref)
                } else {
                    pendingQuotes[key] = (message.ref, reply.text)
                }
            } else {
                saveQuote(text: reply.text, picture: nil, for: message.ref)
            }
            return message
        }
        guard let saved = quoteStore.quote(for: message.ref) else { return message }
        var key: String?
        if saved.hasPicture {
            let savedKey = Self.savedQuoteKeyPrefix + String(message.ref.hashValue)
            if media[savedKey] == nil {
                media[savedKey] = MessengerMedia(key: savedKey, data: saved.data, url: saved.url,
                                                 columns: saved.columns, rows: saved.rows)
            }
            key = savedKey
        }
        return message.replacingReply(.init(header: reply.header, text: saved.text, media: key))
    }

    private func saveQuote(text: String, picture: MessengerMedia?, for ref: String) {
        let quote = MessengerQuoteStore.Quote(text: text, url: picture?.url, data: picture?.data,
                                              columns: picture?.columns ?? 1, rows: picture?.rows ?? 1)
        if quoteStore.remember(quote, for: ref) { Self.storeQuotes(quoteStore) }
    }

    /// Kept beside the app's other data; removed on signing out.
    private static var quotesFile: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "NotchIsland", isDirectory: true)
            .appendingPathComponent("MessengerQuotes.json")
    }

    private static func loadQuotes() -> MessengerQuoteStore {
        guard let data = try? Data(contentsOf: quotesFile),
              let store = try? JSONDecoder().decode(MessengerQuoteStore.self, from: data) else { return MessengerQuoteStore() }
        return store
    }

    private static func storeQuotes(_ store: MessengerQuoteStore) {
        let file = quotesFile
        guard let data = try? JSONEncoder().encode(store) else { return }
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: [.atomic, .completeFileProtection])
        }
    }

    fileprivate func receivedThreadList(_ body: Any) {
        guard let json = body as? String, let list = MessengerChat.list(fromJSON: json) else { return }
        if list != chats { chats = list }
        if !list.isEmpty, !chatListSettled { chatListSettled = true }
        if status != .ready, let url = webView?.url, Self.pageKind(of: url) == .messages {
            status = .ready
        }
    }

    enum PageKind: Equatable {
        case messages, signIn, attention, elsewhere
    }

    /// What a page on Facebook is to the Messages tab.
    nonisolated static func pageKind(of url: URL) -> PageKind {
        let host = url.host()?.lowercased() ?? ""
        let path = url.path().lowercased()
        if host.hasSuffix("fbsbx.com") { return .attention }
        guard host == "facebook.com" || host.hasSuffix(".facebook.com") else { return .elsewhere }
        if path.hasPrefix("/messages") { return .messages }
        if path.hasPrefix("/login") || path.hasPrefix("/recover") || path == "/r.php" { return .signIn }
        if path.hasPrefix("/checkpoint") || path.hasPrefix("/two_step_verification")
            || path.hasPrefix("/auth_platform") || path.hasPrefix("/confirmemail") {
            return .attention
        }
        return .elsewhere
    }

    /// The unread count Facebook writes at the start of the page title,
    /// "(3) Messenger | Facebook". A title without one says no chat is
    /// unread, except while it flashes a notice ("Test Subject 1 messaged you"),
    /// which leaves the count as it was.
    nonisolated static func unreadCount(fromTitle title: String?, previous: Int) -> Int {
        guard let title = title?.trimmingCharacters(in: .whitespaces), !title.isEmpty else { return previous }
        if let match = title.wholeMatch(of: /\((\d+)\+?\)\s.*/) {
            return Int(match.1) ?? previous
        }
        let lowered = title.lowercased()
        return lowered.contains("messenger") || lowered.contains("facebook") ? 0 : previous
    }

    /// Safari's user agent, with the version of the Safari on this Mac:
    /// Facebook serves web views it doesn't know a page that says the
    /// browser isn't supported.
    private static func safariUserAgent() -> String {
        let safariInfo = NSDictionary(contentsOfFile: "/Applications/Safari.app/Contents/Info.plist")
        let version = safariInfo?["CFBundleShortVersionString"] as? String ?? "18.0"
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Safari/605.1.15"
    }

    private static let messageHandlerName = "notchIslandThreadList"
    private static let threadHandlerName = "notchIslandThread"
    private static let mediaHandlerName = "notchIslandMedia"

    /// Works Facebook's sticker and GIF pickers in the page, and returns
    /// what they show as JSON. The pickers open from the buttons beside the
    /// message box ("Choose a sticker", "Choose a GIF"); where those carry
    /// labels in another language, the two buttons nearest the box's left
    /// edge are used, the GIF button nearest. In a picker every choice is a
    /// button with a picture; the sticker picker also has a tab per pack.
    private static let pickerScript = """
    const sleep = ms => new Promise(r => setTimeout(r, ms));
    const box = document.querySelector('[role="textbox"][contenteditable="true"][data-lexical-editor]');
    const composerButton = () => {
      const label = kind === 'gif' ? 'Choose a GIF' : 'Choose a sticker';
      const named = [...document.querySelectorAll('[role="button"][aria-label]')].find(b => b.getAttribute('aria-label') === label);
      if (named || !box) return named;
      const row = box.getBoundingClientRect();
      const beside = [...document.querySelectorAll('[role="button"]')].filter(b => {
        const r = b.getBoundingClientRect();
        return r.width > 0 && r.right <= row.left + 2 && Math.abs((r.top + r.bottom) / 2 - (row.top + row.bottom) / 2) < 30;
      }).sort((a, b) => b.getBoundingClientRect().left - a.getBoundingClientRect().left);
      return kind === 'gif' ? beside[0] : beside[1];
    };
    const dialog = () => [...document.querySelectorAll('[role="dialog"]')].filter(d => d.querySelector('[role="button"] img')).pop();
    const dialogKind = d => d.querySelector('[role="tablist"]') ? 'sticker' : 'gif';
    const read = () => {
      const d = dialog();
      if (!d || dialogKind(d) !== kind) return null;
      const seen = new Set();
      const items = [];
      for (const b of d.querySelectorAll('[role="button"]')) {
        if (b.closest('[role="tab"]')) continue;
        const img = b.querySelector('img');
        if (!img || !img.src.startsWith('https://') || seen.has(img.src)) continue;
        seen.add(img.src);
        // An animated sticker is a sheet of frames, stretched (400% by 300%
        // for four columns and three rows) so only its first frame shows.
        const grid = v => Math.max(1, Math.round((parseFloat(v) || 100) / 100));
        items.push({ src: img.src, label: b.getAttribute('aria-label') || img.alt || '',
                     columns: grid(img.style.width), rows: grid(img.style.height) });
      }
      const tabs = [...d.querySelectorAll('[role="tab"]')].map((t, index) => {
        const img = t.querySelector('img');
        return {
          index, label: t.getAttribute('aria-label') || t.textContent.trim(),
          icon: img && img.src.startsWith('https://') ? img.src : null,
          selected: t.getAttribute('aria-selected') === 'true'
        };
      });
      return JSON.stringify({ kind, items: items.slice(0, 120), tabs });
    };
    const settle = async () => { for (let i = 0; i < 12; i++) { await sleep(150); const r = read(); if (r && JSON.parse(r).items.length) return r; } return read(); };

    if (action === 'open') {
      const open = dialog();
      if (open && dialogKind(open) === kind) return read();
      const button = composerButton();
      if (!button) return null;
      button.click();
      return await settle();
    }
    const d = dialog();
    if (action === 'close') {
      if (d && dialogKind(d) === kind) { const b = composerButton(); if (b) b.click(); }
      return null;
    }
    if (!d) return null;
    if (action === 'search') {
      const input = d.querySelector('input');
      if (!input) return read();
      const setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
      setValue.call(input, query);
      input.dispatchEvent(new Event('input', { bubbles: true }));
      await sleep(1200);
      return await settle();
    }
    if (action === 'tab') {
      // Facebook's pack strip shows a row of five; a pack outside that row
      // ignores clicks until it is scrolled into it.
      const tab = d.querySelectorAll('[role="tab"]')[index];
      if (!tab) return read();
      const before = JSON.parse(read() || '{"items":[]}').items.map(i => i.src).join();
      tab.scrollIntoView({ block: 'nearest', inline: 'nearest' });
      await sleep(100);
      tab.click();
      for (let i = 0; i < 20; i++) {
        await sleep(150);
        const r = read();
        if (!r) continue;
        const now = JSON.parse(r);
        const chosen = now.tabs[index] && now.tabs[index].selected;
        if (chosen && now.items.length && now.items.map(i => i.src).join() !== before) return r;
      }
      return read();
    }
    if (action === 'more') {
      const scroller = [...d.querySelectorAll('*')].find(e => e.scrollHeight > e.clientHeight + 20 && /(auto|scroll)/.test(getComputedStyle(e).overflowY) && e.querySelector('[role="button"] img'));
      if (scroller) scroller.scrollTop = scroller.scrollHeight;
      await sleep(1000);
      return read();
    }
    if (action === 'send') {
      const m = location.pathname.match(/\\/messages\\/(?:e2ee\\/)?t\\/(\\d+)/);
      if (!m || m[1] !== id) return 'wrong-chat';
      const button = [...d.querySelectorAll('[role="button"]')].find(b => !b.closest('[role="tab"]') && b.querySelector('img') && b.querySelector('img').src === src);
      if (!button) return 'gone';
      button.click();
      await sleep(600);
      return 'sent';
    }
    return null;
    """

    /// Follows the thread list's link to a chat; false when the list has
    /// no link to it, and the chat's page is loaded instead.
    private static let openThreadScript = """
    const link = [...document.querySelectorAll('a[href]')].find(a => {
      const m = (a.getAttribute('href') || '').match(/\\/messages\\/(?:e2ee\\/)?t\\/(\\d+)/);
      return m && m[1] === id;
    });
    if (!link) return false;
    // Already there: nothing on the page changes, so have the reader send
    // the chat again. Elsewhere the page's change sends it.
    const here = new RegExp('/messages/(?:e2ee/)?t/' + id + '(?:/|$)').test(location.pathname);
    link.click();
    if (here) window.dispatchEvent(new Event('notchIslandReread'));
    return true;
    """

    /// Puts the files into the chat's file picker and the text into its
    /// message box, then sends with Return, checking first that the page
    /// shows the chat it is meant for. Sent means the box and the file
    /// previews have emptied; if Return leaves them, the send button that
    /// appeared beside the box is clicked instead.
    private static let sendScript = """
    const sleep = ms => new Promise(r => setTimeout(r, ms));
    const m = location.pathname.match(/\\/messages\\/(?:e2ee\\/)?t\\/(\\d+)/);
    if (!m || m[1] !== id) return 'wrong-chat';
    const box = document.querySelector('[role="textbox"][contenteditable="true"][data-lexical-editor]');
    if (!box) return 'no-box';
    // The composer: the nearest block holding the box and its file picker.
    let composer = box.parentElement;
    while (composer && !composer.querySelector('input[type="file"]')) composer = composer.parentElement;
    if (files.length && !composer) return 'no-file-picker';
    const size = () => composer ? composer.querySelectorAll('*').length : 0;

    box.focus();
    const selection = getSelection();
    const all = document.createRange();
    all.selectNodeContents(box);
    selection.removeAllRanges();
    selection.addRange(all);
    document.execCommand('delete');
    await sleep(100);
    const empty = size();

    if (files.length) {
      const picker = composer.querySelector('input[type="file"]');
      const transfer = new DataTransfer();
      for (const f of files) {
        const bytes = Uint8Array.from(atob(f.data), c => c.charCodeAt(0));
        transfer.items.add(new File([bytes], f.name, { type: f.type }));
      }
      picker.files = transfer.files;
      picker.dispatchEvent(new Event('change', { bubbles: true }));
      await sleep(1500);
      if (size() <= empty) return 'not-attached';
      box.focus();
    }
    if (text) {
      document.execCommand('insertText', false, text);
      await sleep(200);
      if (box.textContent.trim() === '') return 'not-typed';
    }
    const before = new Set(document.querySelectorAll('[role="button"]'));
    const sent = async () => {
      for (let i = 0; i < 25; i++) {
        await sleep(400);
        if (box.textContent.trim() === '' && size() <= empty + 2) return true;
      }
      return false;
    };
    box.dispatchEvent(new KeyboardEvent('keydown', {
      key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true
    }));
    if (await sent()) return 'sent';
    const row = box.getBoundingClientRect();
    const button = [...document.querySelectorAll('[role="button"]')].filter(b => {
      if (before.has(b)) return false;
      const r = b.getBoundingClientRect();
      return r.left >= row.right - 4 && Math.abs((r.top + r.bottom) / 2 - (row.top + row.bottom) / 2) < 40;
    }).pop();
    if (!button) return 'not-sent';
    button.click();
    return await sent() ? 'sent' : 'not-sent';
    """

    /// Reads the thread list from the page and posts it, as JSON, whenever
    /// it changes. Facebook's class names are generated, so the reader goes
    /// by roles, links and type weight instead:
    /// - each chat is a `row` holding a link to /messages/(e2ee/)t/<id>/;
    /// - labels only for screen readers ("Active now", "Group chat: …",
    ///   "Unread message:") are clipped to one pixel, and are skipped;
    /// - the name is the first text set at weight 500 or more;
    /// - after the name comes the last message, then "·" and the time;
    /// - an unread chat sets its name or message heavier (600 or more);
    /// - emoji are images from emoji.php; their alt text stands in for them
    ///   (other small images with alt text are "Seen by" avatars).
    private static let threadListReaderScript = """
    (() => {
      if (window.__notchIslandReader) return;
      window.__notchIslandReader = true;
      const THREAD = /\\/messages\\/(?:e2ee\\/)?t\\/(\\d+)\\/?/;
      const weight = el => parseInt(getComputedStyle(el).fontWeight, 10) || 400;
      const clean = s => s.replace(/\\s+/g, ' ').trim();

      function readRow(row) {
        const link = [...row.querySelectorAll('a[href]')].find(a => THREAD.test(a.getAttribute('href')));
        if (!link) return null;
        const href = link.getAttribute('href');
        const parts = [];
        const walker = document.createTreeWalker(link, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
        while (walker.nextNode()) {
          const n = walker.currentNode;
          if (n.nodeType === Node.TEXT_NODE) {
            const t = clean(n.textContent);
            // Labels only for screen readers ("Unread message:", "Active
            // now") are clipped to a pixel; text not drawn at all is 0×0.
            const box = n.parentElement.getBoundingClientRect();
            if (t && box.width > 1 && box.height > 1) parts.push({ t, el: n.parentElement });
          } else if (n.tagName === 'IMG' && n.alt && n.src.includes('emoji.php')) {
            parts.push({ t: n.alt, el: n, emoji: true });
          }
        }
        const nameAt = parts.findIndex(p => !p.emoji && weight(p.el) >= 500);
        if (nameAt < 0) return null;
        const rest = parts.slice(nameAt + 1);
        const dot = rest.findIndex(p => p.t === '·');
        const message = dot >= 0 ? rest.slice(0, dot) : rest;
        const avatar = [...link.querySelectorAll('img, image')]
          .map(i => i.tagName === 'IMG' ? i.src : (i.href && i.href.baseVal))
          .find(s => s && s.startsWith('https://') && !s.includes('emoji.php'));
        return {
          id: href.match(THREAD)[1],
          name: parts[nameAt].t,
          snippet: clean(message.map(p => p.t).join(' ')),
          time: dot >= 0 && rest[dot + 1] ? rest[dot + 1].t : '',
          unread: weight(parts[nameAt].el) >= 600 || message.some(p => !p.emoji && weight(p.el) >= 600),
          avatar: avatar || null,
          e2ee: href.includes('/e2ee/'),
        };
      }

      // The open chat: each message is an `article` in the conversation's
      // `log`. Its text is what is drawn, at message size, outside the
      // labelled button that carries "Message sent … by …" for screen
      // readers; the sender's name is a one-pixel label before it. The user's own messages sit at the
      // right edge, everyone else's at the left.
      // Pictures and stickers in a message go to the app once each, under
      // a key of their own. In end-to-end encrypted chats the page decrypts them into data:
      // and blob: addresses the app can't load: photos go as a small JPEG
      // drawn from the page's own copy, GIFs as the file itself so they
      // still move. Elsewhere they are on Facebook's servers, and only the
      // address goes.
      const run = Math.random().toString(36).slice(2, 8);
      const mediaKeys = new Map();
      // Each key's picture, to send larger when the app shows it full size.
      const keyImages = new Map();
      let nextKey = 0;
      function mediaKey(img) {
        const src = img.currentSrc || img.src;
        if (!src) return null;
        let key = mediaKeys.get(src);
        if (!key) {
          key = run + '-' + (nextKey++);
          mediaKeys.set(src, key);
          if (img instanceof HTMLImageElement) keyImages.set(key, img);
          exportMedia(key, img, src);
        }
        return key;
      }
      // A photo from an encrypted chat at up to 2048 points, as JPEG.
      window.notchIslandFullPicture = async key => {
        const img = keyImages.get(key);
        if (!img) return null;
        if (!img.complete || !img.naturalWidth) {
          await new Promise(resolve => { img.addEventListener('load', resolve, { once: true }); setTimeout(resolve, 5000); });
        }
        if (!img.naturalWidth || img.sticker) return null;
        const scale = Math.min(1, 2048 / Math.max(img.naturalWidth, img.naturalHeight));
        const canvas = document.createElement('canvas');
        canvas.width = Math.max(1, Math.round(img.naturalWidth * scale));
        canvas.height = Math.max(1, Math.round(img.naturalHeight * scale));
        try {
          canvas.getContext('2d').drawImage(img, 0, 0, canvas.width, canvas.height);
          return canvas.toDataURL('image/jpeg', 0.9).split(',')[1];
        } catch (e) { return null; }
      };
      // A sticker keeps its see-through background (PNG) and, when it is
      // a sheet of frames, only its first frame.
      function snapshot(img) {
        const grid = img.grid || [1, 1];
        const width = img.naturalWidth / grid[0], height = img.naturalHeight / grid[1];
        const scale = Math.min(1, 320 / Math.max(width, height));
        const canvas = document.createElement('canvas');
        canvas.width = Math.max(1, Math.round(width * scale));
        canvas.height = Math.max(1, Math.round(height * scale));
        canvas.getContext('2d').drawImage(img, 0, 0, width, height, 0, 0, canvas.width, canvas.height);
        return img.sticker
          ? canvas.toDataURL('image/png').split(',')[1]
          : canvas.toDataURL('image/jpeg', 0.8).split(',')[1];
      }
      async function exportMedia(key, img, src) {
        const post = payload => window.webkit.messageHandlers.\(mediaHandlerName).postMessage(JSON.stringify(payload));
        try {
          if (src.startsWith('https://')) {
            const grid = img.grid || [1, 1];
            post({ key, url: src, columns: grid[0], rows: grid[1] });
            return;
          }
          if (!img.complete || !img.naturalWidth) {
            await new Promise(resolve => { img.addEventListener('load', resolve, { once: true }); setTimeout(resolve, 5000); });
          }
          if (src.startsWith('blob:')) {
            try {
              const blob = await (await fetch(src)).blob();
              if (blob.type === 'image/gif' && blob.size <= 2000000) {
                const data = await new Promise(resolve => {
                  const reader = new FileReader();
                  reader.onload = () => resolve(String(reader.result).split(',')[1]);
                  reader.readAsDataURL(blob);
                });
                post({ key, data });
                return;
              }
            } catch (e) {}
          }
          if (img.naturalWidth) post({ key, data: snapshot(img) });
        } catch (e) {}
      }

      let lastThread = '';
      function readThread() {
        const m = location.pathname.match(THREAD);
        const log = document.querySelector('[role="log"]');
        if (!m || !log) return;
        const edge = log.getBoundingClientRect();
        const messages = [];
        for (const article of log.querySelectorAll('[role="article"]')) {
          const parts = [];
          let sender = '';
          let left = Infinity, right = Infinity, media = [], video = false, avatar = null, avatarName = '';
          // A reply quotes the message it answers in a labelled button with
          // the quoted text or picture ("Go to replied message"), under a
          // small "You replied to Test Subject 2".
          // Walking the message in order: a small visible line ("You
          // replied to Test Subject 2") and then a labelled button, before any of the
          // message's own text or pictures, is the quote. Facebook leaves
          // the quote empty for an older message in an encrypted chat, so
          // its content isn't required.
          let quote = null, header = '', reply = null;
          {
            const scan = document.createTreeWalker(article, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
            while (scan.nextNode()) {
              const n = scan.currentNode;
              if (n.nodeType === Node.TEXT_NODE) {
                const t = clean(n.textContent);
                const box = n.parentElement.getBoundingClientRect();
                if (!t || box.width <= 1 || box.height <= 1) continue;
                if (n.parentElement.closest('[role="button"][aria-label]')) continue;
                if (parseFloat(getComputedStyle(n.parentElement).fontSize) >= 13) break;
                header = t;
              } else if (n.matches('[role="button"][aria-label]') && !n.querySelector('svg')) {
                if (header) quote = n;
                break;
              } else if (n.tagName === 'IMG' && n.width > 40) {
                break;
              } else if (n.getAttribute('role') === 'img' && /url\\(/.test(getComputedStyle(n).backgroundImage)) {
                break;
              }
            }
          }
          if (quote) {
            let picture = null;
            const pictured = [quote, ...quote.querySelectorAll('*')].find(e => /url\\(/.test(getComputedStyle(e).backgroundImage) && e.getBoundingClientRect().width > 30);
            const img = quote.querySelector('img');
            if (pictured) {
              const url = getComputedStyle(pictured).backgroundImage.match(/url\\("?((?:https|blob):[^")]+)"?\\)/);
              if (url) {
                let source = { currentSrc: url[1] };
                if (!url[1].startsWith('https:')) { source = new Image(); source.src = url[1]; source.sticker = true; }
                const size = getComputedStyle(pictured).backgroundSize.split(' ');
                const box = pictured.getBoundingClientRect();
                const grid = (v, side) => { const x = parseFloat(v); return x ? Math.max(1, Math.round(v.endsWith('%') ? x / 100 : x / side)) : 1; };
                source.grid = [grid(size[0], box.width), grid(size[1] || size[0], box.height)];
                picture = mediaKey(source);
              }
            } else if (img && !img.src.includes('emoji.php') && (img.width > 20 || !img.complete)) {
              // In an encrypted chat the quoted photo is still being
              // decrypted, with no size yet, when the reply first shows.
              picture = mediaKey(img);
            }
            // The quote's own text, without the screen reader's 1-point
            // "Original message:" before it.
            const quoted = [];
            const quoteWalker = document.createTreeWalker(quote, NodeFilter.SHOW_TEXT);
            while (quoteWalker.nextNode()) {
              const t = quoteWalker.currentNode;
              const box = t.parentElement.getBoundingClientRect();
              if (box.width > 1 && box.height > 1 && clean(t.textContent)) quoted.push(clean(t.textContent));
            }
            reply = { header, text: clean(quoted.join(' ')).slice(0, 200), media: picture };
          }
          const walker = document.createTreeWalker(article, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
          while (walker.nextNode()) {
            const n = walker.currentNode;
            const el = n.nodeType === Node.TEXT_NODE ? n.parentElement : n;
            if (quote && quote.contains(el)) continue;
            // A sticker is a labelled block with the sticker as its
            // background picture, not an image.
            if (n.nodeType === Node.ELEMENT_NODE && n.tagName === 'DIV' && n.hasAttribute('aria-label')) {
              // https in most chats; a blob: for one sent from this page in
              // an encrypted chat.
              const picture = getComputedStyle(n).backgroundImage.match(/url\\("?((?:https|blob):[^")]+)"?\\)/);
              const box = n.getBoundingClientRect();
              if (picture && box.width > 40) {
                // An animated sticker's background is a sheet of frames,
                // sized to the sheet ("384px 288px" for 4 by 3 frames).
                const size = getComputedStyle(n).backgroundSize.split(' ');
                const grid = (v, side) => {
                  const x = parseFloat(v);
                  if (!x) return 1;
                  return Math.max(1, Math.round(v.endsWith('%') ? x / 100 : x / side));
                };
                const sheet = [grid(size[0], box.width), grid(size[1] || size[0], box.height)];
                let source = { currentSrc: picture[1] };
                if (!picture[1].startsWith('https:')) {
                  source = new Image();
                  source.src = picture[1];
                  source.sticker = true;
                }
                source.grid = sheet;
                const key = mediaKey(source);
                if (key && !media.includes(key)) media.push(key);
                left = Math.min(left, box.left - edge.left);
                right = Math.min(right, edge.right - box.right);
                continue;
              }
            }
            const label = el.closest('[role="button"][aria-label]');
            if (label && article.contains(label)) continue;
            const box = el.getBoundingClientRect();
            if (n.nodeType === Node.TEXT_NODE) {
              const t = clean(n.textContent);
              if (!t) continue;
              if (box.width <= 1 || box.height <= 1) { if (!parts.length) sender = t; continue; }
              // Message text is set at 14px or more; the status under the
              // last message ("Sent", "Seen") and other notes are smaller.
              if (parseFloat(getComputedStyle(el).fontSize) < 13) continue;
              parts.push(t);
              left = Math.min(left, box.left - edge.left);
              right = Math.min(right, edge.right - box.right);
            } else if (n.tagName === 'IMG') {
              if (n.alt && n.src.includes('emoji.php')) { parts.push(n.alt); continue; }
              // The sender's picture: 28 points, at the chat's left edge,
              // beside the last message of each run (smaller ones further
              // in are "Seen by" receipts).
              if (n.width >= 20 && n.width <= 40 && box.left - edge.left < 48 && n.src.startsWith('https://')) {
                avatar = n.currentSrc || n.src;
                avatarName = clean(n.alt || '');
                continue;
              }
              if (n.width > 40) {
                const key = mediaKey(n);
                if (key && !media.includes(key)) media.push(key);
                left = Math.min(left, box.left - edge.left);
                right = Math.min(right, edge.right - box.right);
              }
            } else if (n.tagName === 'VIDEO') {
              video = true;
              left = Math.min(left, box.left - edge.left);
              right = Math.min(right, edge.right - box.right);
            }
          }
          if (!parts.length && !media.length && !video) continue;
          const mine = right < left;
          // The message's block is labelled with its time, sender and
          // content ("At 15:17, You: nice"); the label finds it again for a
          // reaction or a reply.
          const holder = article.querySelector('[aria-label]:not([role])');
          const ref = holder ? holder.getAttribute('aria-label') : '';
          // Reactions sit under the message in a labelled button holding
          // their emoji ("1 reaction with 👍; see who reacted to this").
          let reactions = null;
          for (const b of article.querySelectorAll('[role="button"][aria-label]')) {
            if (quote && quote.contains(b)) continue;
            const emoji = [...b.querySelectorAll('img')].filter(i => i.src.includes('emoji.php') && i.alt).map(i => i.alt);
            if (!emoji.length) continue;
            const count = parseInt(b.getAttribute('aria-label'), 10);
            reactions = { emoji: [...new Set(emoji)].slice(0, 3), count: count > 0 ? count : emoji.length };
            break;
          }
          messages.push({
            id: messages.length, text: clean(parts.join(' ')), mine, sender: mine ? '' : sender,
            attachment: !parts.length && !media.length, media, ref, reply, reactions,
            avatar: mine ? null : avatar, avatarName: mine ? '' : avatarName
          });
        }
        // In a group the page names the sender on few messages, but its
        // picture (with their name) closes each run: name the run's
        // messages after it.
        let runName = '';
        for (let i = messages.length - 1; i >= 0; i--) {
          const message = messages[i];
          if (message.mine) { runName = ''; continue; }
          if (message.avatarName) runName = message.avatarName;
          if (!message.sender && runName) message.sender = runName;
          delete message.avatarName;
        }
        const json = JSON.stringify({ id: m[1], messages: messages.slice(-100) });
        if (json === lastThread || !messages.length) return;
        lastThread = json;
        window.webkit.messageHandlers.\(threadHandlerName).postMessage(json);
      }

      let last = '';
      function read() {
        readThread();
        const seen = new Set();
        const chats = [];
        for (const row of document.querySelectorAll('[role="row"]')) {
          const chat = readRow(row);
          if (!chat || seen.has(chat.id)) continue;
          seen.add(chat.id);
          chats.push(chat);
          if (chats.length >= 40) break;
        }
        const json = JSON.stringify(chats);
        if (json === last || chats.length === 0) return;
        last = json;
        window.webkit.messageHandlers.\(messageHandlerName).postMessage(json);
      }

      // At most about three reads a second, however busy the page is.
      let pending = null;
      const schedule = () => { if (!pending) pending = setTimeout(() => { pending = null; try { read(); } catch (e) {} }, 300); };
      new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true, characterData: true });
      schedule();
      // The app opened a chat: send it again even if the page already
      // showed it (the app may have missed it, before it asked for it).
      window.addEventListener('notchIslandReread', () => { lastThread = ''; schedule(); });
      // A picture that finishes loading changes nothing the observer sees,
      // but it may now be big enough to count (a photo in a reply's quote).
      document.addEventListener('load', e => { if (e.target.tagName === 'IMG') schedule(); }, true);

      // An encrypted chat sometimes stays on "Loading..." in a page that
      // has just started; loading the page again brings its messages. At
      // most once a minute, so a chat that really is slow isn't reloaded
      // over and over.
      // It also stops, now and then, at the last message or two above a
      // loading block that never fills: the chat then showed only those.
      let stuckSince = 0;
      setInterval(() => {
        const log = document.querySelector('[role="log"]');
        const articles = log ? log.querySelectorAll('[role="article"]').length : 0;
        const loadingBlock = log && log.querySelector('[role="progressbar"]');
        const empty = articles === 0 && (loadingBlock || /loading/i.test(log && log.innerText));
        // Too few to fill the chat, with no way to scroll for more. A chat
        // that really holds only a message or two looks the same, so each
        // chat is reloaded for this at most once a session.
        const scroller = log && [log, ...log.querySelectorAll('*')].find(e =>
          /auto|scroll/.test(getComputedStyle(e).overflowY) && e.clientHeight > 100);
        const short = articles > 0 && articles <= 2
          && (loadingBlock || (scroller && scroller.scrollHeight <= scroller.clientHeight + 4));
        const onChat = /\\/messages\\/(?:e2ee\\/)?t\\/\\d+/.test(location.pathname);
        const shortKey = 'notchIslandShortReload:' + location.pathname;
        const stuck = onChat && log && (empty || (short && !sessionStorage.getItem(shortKey)));
        if (!stuck) { stuckSince = 0; return; }
        if (!stuckSince) { stuckSince = Date.now(); return; }
        const lastReload = Number(sessionStorage.getItem('notchIslandReload') || 0);
        // Facebook's own loading block says it is stuck sooner than a chat
        // that merely looks short, which may really hold so few.
        const patience = loadingBlock ? 4000 : 12000;
        if (Date.now() - stuckSince > patience && Date.now() - lastReload > 60000) {
          sessionStorage.setItem('notchIslandReload', String(Date.now()));
          if (short) sessionStorage.setItem(shortKey, '1');
          location.reload();
        }
      }, 2000);
    })();
    """

    /// Runs before Facebook's own scripts: the page must not post its own
    /// notifications or play its message sound from a page nobody sees, and
    /// must render although it is never on screen.
    private static let pageQuietingScript = """
    (() => {
      try {
        const Silent = function () {};
        Silent.permission = 'denied';
        Silent.requestPermission = () => Promise.resolve('denied');
        Object.defineProperty(window, 'Notification', { value: Silent, configurable: true, writable: true });
      } catch (e) {}
      // The page is never drawn, so WebKit calls it hidden and runs no
      // animation frames, and Facebook then barely renders: a chat opened
      // from the notch took ten seconds or more to show its messages. It is
      // told it is visible and gets frames from a timer instead. Focus
      // follows the notch (`setReading`): Facebook marks chats as seen only
      // in a focused page, so it has focus only while a chat shows there.
      try {
        Document.prototype.hasFocus = function () { return window.__notchIslandFocused === true; };
        Object.defineProperty(Document.prototype, 'visibilityState', { get: () => 'visible', configurable: true });
        Object.defineProperty(Document.prototype, 'hidden', { get: () => false, configurable: true });
        window.requestAnimationFrame = callback => setTimeout(() => callback(performance.now()), 16);
        window.cancelAnimationFrame = id => clearTimeout(id);
      } catch (e) {}
      try {
        const play = HTMLMediaElement.prototype.play;
        HTMLMediaElement.prototype.play = function () { this.muted = true; return play.call(this); };
      } catch (e) {}
    })();
    """
}

// MARK: - Navigation

extension MessagesManager: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let url = webView.url { urlChanged(url) }
        if isReading { webView.evaluateJavaScript(Self.focusScript(true)) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if status == .loading { status = .needsAttention }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if status == .loading { status = .needsAttention }
    }

    /// Facebook's own pages, and the sign-in helpers they use, open in the
    /// page; any other link opens in the default browser.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard navigationAction.targetFrame?.isMainFrame ?? true,
              let url = navigationAction.request.url else { return .allow }
        if Self.mayOpenInPage(url) { return .allow }
        NSWorkspace.shared.open(url)
        return .cancel
    }

    /// Links that ask for a new window go to the default browser.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url, url.scheme?.hasPrefix("http") == true {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    nonisolated static func mayOpenInPage(_ url: URL) -> Bool {
        if url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" { return true }
        guard url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return ["facebook.com", "fbsbx.com", "messenger.com"].contains { host == $0 || host.hasSuffix(".\($0)") }
    }
}

// MARK: - Window

extension MessagesManager: NSWindowDelegate {
    /// Closing only hides the window: the page goes back out of sight and
    /// keeps running.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        webView?.removeFromSuperview()
        if let url = webView?.url { urlChanged(url) }
        return false
    }
}

// MARK: - Script messages

/// Holds the manager weakly: the content controller keeps its handlers
/// alive, and would otherwise keep the manager's page alive with them.
private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var owner: MessagesManager?

    init(owner: MessagesManager) {
        self.owner = owner
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        let name = message.name
        MainActor.assumeIsolated {
            if name == "notchIslandThread" {
                owner?.receivedThread(body)
            } else if name == "notchIslandMedia" {
                owner?.receivedMedia(body)
            } else {
                owner?.receivedThreadList(body)
            }
        }
    }
}

