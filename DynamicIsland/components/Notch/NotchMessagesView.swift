import SwiftUI

/// The Messages tab: Messenger chats, read by `MessagesManager`.
struct NotchMessagesView: View {
    @ObservedObject private var manager = MessagesManager.shared
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @State private var selectedID: String?
    @State private var scrollSuppressionToken = UUID()
    @State private var availableWidth: CGFloat = 600

    var body: some View {
        Group {
            switch manager.status {
            case .off, .loading:
                VStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Connecting to Messenger…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .signedOut:
                message(
                    symbol: "bubble.left.and.bubble.right",
                    title: String(localized: "Sign In to Messenger"),
                    detail: "Sign in on Facebook’s own page. Your chats stay between this Mac and Facebook.",
                    action: "Sign In…"
                )
            case .needsAttention:
                message(
                    symbol: "exclamationmark.bubble",
                    title: String(localized: "Facebook Needs You"),
                    detail: "Messenger stopped on a page that asks you to confirm something.",
                    action: "Open Messenger"
                )
            case .ready:
                if manager.chats.isEmpty && !manager.chatListSettled {
                    // Messenger has opened but not drawn its chats yet.
                    VStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Loading Chats…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if manager.chats.isEmpty {
                    message(
                        symbol: "bubble.left.and.bubble.right",
                        title: String(localized: "No Chats Yet"),
                        detail: nil,
                        action: "Open Messenger"
                    )
                } else {
                    chatsView
                }
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
        .environment(\.colorScheme, .dark)
        .onChange(of: vm.notchState) { _, state in
            if state == .closed { MessengerPhotoViewer.shared.notchClosed() }
        }
        .onDisappear { MessengerPhotoViewer.shared.notchClosed() }
    }

    // MARK: Chats

    /// The list keeps a readable width; on a narrow notch it takes a larger
    /// share and the open chat the rest.
    private var listWidth: CGFloat {
        min(270, max(200, availableWidth * 0.45))
    }

    /// Only a chat the user picked: opening one marks it as seen on
    /// Facebook, so none is opened just because the tab is showing.
    private var selectedChat: MessengerChat? {
        manager.chats.first { $0.id == (selectedID ?? manager.openChatID) }
    }

    private var chatsView: some View {
        HStack(alignment: .top, spacing: 10) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 1) {
                    ForEach(manager.chats) { chat in
                        // A button, not a tap gesture: the first click in this
                        // tab makes the notch key, and a tap gesture drops it.
                        Button {
                            selectedID = chat.id
                            manager.select(chat)
                        } label: {
                            MessengerChatRow(chat: chat, isSelected: chat.id == selectedChat?.id)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(width: listWidth)

            Rectangle()
                .fill(.white.opacity(0.08))
                .frame(width: 1)

            if let chat = selectedChat {
                MessengerChatDetail(chat: chat, manager: manager)
                    // The chat on screen is the one Facebook marks as seen.
                    .onAppear { manager.setReading(vm.notchState == .open) }
                    .onDisappear { manager.setReading(false) }
                    .onChange(of: vm.notchState) { _, state in manager.setReading(state == .open) }
            } else {
                Text("Choose a chat to read and reply.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 4)
        .padding(.bottom, 6)
        // The lists scroll up and down: while the pointer is over them a
        // two-finger swipe scrolls them, instead of closing the notch.
        .onHover { vm.setScrollGestureSuppression($0, token: scrollSuppressionToken) }
        .onDisappear { vm.setScrollGestureSuppression(false, token: scrollSuppressionToken) }
    }

    private func message(symbol: String, title: String, detail: LocalizedStringKey?, action: LocalizedStringKey) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 320)
            }
            Button(action) {
                manager.showWindow()
            }
            .controlSize(.small)
        }
    }
}

// MARK: - Pieces

private struct MessengerAvatar: View {
    let chat: MessengerChat
    var size: CGFloat = 30

    var body: some View {
        AsyncImage(url: chat.avatar) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Circle()
                    .fill(Color.gray.gradient)
                    .overlay(
                        Text(chat.initials)
                            .font(.system(size: size * 0.38, weight: .semibold))
                            .foregroundStyle(.white)
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

private struct MessengerChatRow: View {
    let chat: MessengerChat
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            MessengerAvatar(chat: chat)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(chat.name)
                        .font(.system(size: 11.5, weight: chat.unread ? .bold : .medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(chat.time)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
                HStack(spacing: 4) {
                    Text(chat.snippet)
                        .font(.system(size: 10.5, weight: chat.unread ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(chat.unread ? 0.9 : 0.5))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if chat.unread {
                        Circle()
                            .fill(Color.blue)
                            .frame(width: 7, height: 7)
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.white.opacity(isSelected ? 0.12 : 0))
        )
    }
}

/// The chosen chat: its latest messages and a field to answer.
private struct MessengerChatDetail: View {
    let chat: MessengerChat
    @ObservedObject var manager: MessagesManager
    @State private var draft = ""
    /// The top message when older ones were asked for, kept in view as they come.
    @State private var earlierAnchor: String?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                MessengerAvatar(chat: chat, size: 22)
                Text(chat.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Button {
                    manager.open(chat)
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.6))
                .help("Open in Messenger")
            }

            if let forward = manager.forward {
                MessengerForwardPanel(forward: forward, manager: manager)
            } else if let kind = manager.pickerKind {
                MessengerPickerPanel(kind: kind, manager: manager)
            } else {
                messageList
            }

            if let replying = manager.replyingTo {
                HStack(spacing: 6) {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(replying.mine ? String(localized: "Replying to yourself")
                             : String(localized: "Replying to \(replying.sender.isEmpty ? chat.name : replying.sender)"))
                            .font(.system(size: 9.5, weight: .semibold))
                        if !replying.text.isEmpty || replying.media.isEmpty {
                            Text(replying.text.isEmpty ? String(localized: "Attachment") : replying.text)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    // The picture or sticker being answered, small and dimmed.
                    if let key = replying.media.first {
                        MessengerPicture(picture: manager.media[key], maxSide: 28)
                            .opacity(0.7)
                    }
                    Button {
                        Task { await manager.cancelReply() }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.6))
                    .help("Cancel Reply")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.07)))
            }

            if let error = manager.sendError {
                Text(error)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
            }

            if !manager.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(manager.attachments, id: \.self) { url in
                            AttachmentChip(url: url) { manager.removeAttachment(url) }
                        }
                    }
                }
                .claimsHorizontalSwipe()
            }

            HStack(spacing: 8) {
                Button(action: chooseFiles) {
                    Image(systemName: "paperclip")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.7))
                .disabled(manager.isSending)
                .help("Attach Photos or Files")

                pickerButton(.sticker) {
                    Image(systemName: "face.smiling")
                }
                .help("Stickers")

                pickerButton(.gif) {
                    Text("GIF")
                        .font(.system(size: 9, weight: .heavy))
                        .padding(.horizontal, 3)
                        .padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(lineWidth: 1.2))
                }
                .help("GIFs")

                TextField("Message", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .focused($fieldFocused)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(.white.opacity(0.1)))
                    .onSubmit(send)
                    .disabled(manager.isSending)
                Button(action: send) {
                    if manager.isSending {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(canSend ? Color.blue : Color.secondary)
                .disabled(!canSend || manager.isSending)
                .help("Send")
            }
            .font(.system(size: 13))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: chat.id) { _, _ in draft = "" }
    }

    @ViewBuilder
    private var messageList: some View {
        if manager.messages.isEmpty || manager.openChatID != chat.id {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let keys = MessengerThread.stableKeys(for: manager.messages)
            let avatars = MessengerThread.avatarSlots(for: manager.messages, chatAvatar: chat.avatar)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 3) {
                        earlierMessagesButton(keepingInView: keys.first)
                        ForEach(Array(zip(keys, manager.messages).enumerated()), id: \.element.0) { index, pair in
                            let (key, message) = pair
                            MessengerBubble(
                                message: message,
                                // Named once, above the first message of each run.
                                showsSender: isGroup && (index == 0 || avatars[index - 1] != .gap),
                                avatar: avatars[index],
                                pictures: message.media.compactMap { manager.media[$0] },
                                manager: manager
                            )
                                .id(key)
                        }
                    }
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: keys) { old, new in
                    if let anchor = earlierAnchor, new.first != old.first, new.contains(anchor) {
                        // Older messages came in above: stay where the reader was.
                        proxy.scrollTo(anchor, anchor: .top)
                    } else if let last = new.last, last != old.last {
                        withAnimation(.smooth(duration: 0.2)) { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func earlierMessagesButton(keepingInView first: String?) -> some View {
        if manager.isLoadingEarlier {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        } else if !manager.reachedChatStart {
            Button {
                earlierAnchor = first
                Task {
                    await manager.loadEarlierMessages()
                    // The page's last stretch reaches the app a moment later.
                    try? await Task.sleep(for: .seconds(1))
                    earlierAnchor = nil
                }
            } label: {
                Label("Load Earlier Messages", systemImage: "arrow.up.circle")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
    }

    /// More than one other person has written: name each message's sender.
    private var isGroup: Bool {
        Set(manager.messages.filter { !$0.mine && !$0.sender.isEmpty }.map(\.sender)).count > 1
    }

    /// Opens a picker, or closes it when it is the one already open.
    private func pickerButton<Label: View>(_ kind: MessengerPickerKind, @ViewBuilder label: () -> Label) -> some View {
        Button {
            Task {
                if manager.pickerKind == kind {
                    await manager.closePicker()
                } else {
                    await manager.openPicker(kind)
                }
            }
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .foregroundStyle(manager.pickerKind == kind ? Color.blue : Color.white.opacity(0.7))
        .disabled(manager.isSending)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespaces).isEmpty || !manager.attachments.isEmpty
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = String(localized: "Choose photos or files to send to \(chat.name)")
        panel.prompt = String(localized: "Attach")
        // Above the notch, which sits over the menu bar.
        panel.level = .popUpMenu
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            manager.addAttachments(panel.urls)
        }
        fieldFocused = true
    }

    private func send() {
        let text = draft
        guard canSend else { return }
        Task {
            if await manager.send(text) {
                draft = ""
            }
            fieldFocused = true
        }
    }
}

private struct MessengerBubble: View {
    let message: MessengerMessage
    let showsSender: Bool
    let avatar: MessengerAvatarSlot
    /// The message's pictures that have arrived from the page so far.
    let pictures: [MessengerMedia]
    @ObservedObject var manager: MessagesManager
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @State private var hovering = false
    @State private var actionsOpen = false

    var body: some View {
        HStack(spacing: 6) {
            if message.mine {
                Spacer(minLength: 36)
                actions
            }
            HStack(alignment: .bottom, spacing: 6) {
                senderPicture
                content
            }
            if !message.mine {
                actions
                Spacer(minLength: 36)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    /// Left of someone else's message: their picture beside the last of a
    /// run, room for it beside the others.
    @ViewBuilder
    private var senderPicture: some View {
        switch avatar {
        case .none:
            EmptyView()
        case .gap:
            Color.clear.frame(width: Self.pictureSize, height: 1)
        case .picture(let url):
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Circle()
                        .fill(Color.gray.gradient)
                        .overlay(
                            Text(MessengerChat.initials(of: message.sender))
                                .font(.system(size: Self.pictureSize * 0.4, weight: .semibold))
                                .foregroundStyle(.white)
                        )
                }
            }
            .frame(width: Self.pictureSize, height: Self.pictureSize)
            .clipShape(Circle())
            .padding(.bottom, message.reactions == nil ? 0 : 9)
            .help(message.sender)
        }
    }

    private static let pictureSize: CGFloat = 22

    /// React, reply and more, beside the message while the pointer is on
    /// it, as in Messenger; it stays while one of them is open.
    @ViewBuilder
    private var actions: some View {
        if !message.ref.isEmpty && (hovering || actionsOpen) {
            MessengerMessageActions(message: message, manager: manager, isOpen: $actionsOpen)
                .transition(.opacity)
        }
    }

    /// The message this one answers, dimmed above it as Messenger shows it.
    private func replyQuote(_ reply: MessengerMessage.Reply) -> some View {
        VStack(alignment: message.mine ? .trailing : .leading, spacing: 2) {
            if !reply.header.isEmpty {
                Label(reply.header, systemImage: "arrowshape.turn.up.left.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
            if let key = reply.media {
                MessengerPicture(picture: manager.media[key], maxSide: 48)
                    .opacity(0.6)
            } else if !reply.text.isEmpty {
                Text(reply.text)
                    .font(.system(size: 10.5))
                    .lineLimit(2)
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.white.opacity(0.07))
                    )
            }
        }
    }

    private var content: some View {
            VStack(alignment: message.mine ? .trailing : .leading, spacing: 2) {
                if showsSender && !message.sender.isEmpty {
                    Text(message.sender)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                }
                if let reply = message.reply {
                    replyQuote(reply)
                }
                if !message.media.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(message.media, id: \.self) { key in
                            let picture = pictures.first { $0.key == key }
                            MessengerPicture(picture: picture)
                                .onTapGesture {
                                    // Photos and GIFs open large; a sticker's sheet of frames doesn't.
                                    guard let picture, picture.columns == 1, picture.rows == 1 else { return }
                                    MessengerPhotoViewer.shared.show(picture, manager: manager, vm: vm)
                                }
                        }
                    }
                }
                if !message.text.isEmpty || message.attachment {
                    Text(message.attachment ? String(localized: "Video or file") : message.text)
                        .font(.system(size: 11.5))
                        .italic(message.attachment)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(message.mine
                                      ? AnyShapeStyle(LinearGradient(colors: [.blue, .purple], startPoint: .leading, endPoint: .trailing))
                                      : AnyShapeStyle(Color.white.opacity(0.13)))
                        )
                        .textSelection(.enabled)
                }
            }
            .padding(.bottom, message.reactions == nil ? 0 : 9)
            .overlay(alignment: message.mine ? .bottomLeading : .bottomTrailing) {
                if let reactions = message.reactions {
                    reactionBadge(reactions)
                }
            }
    }

    /// The reactions, in a small pill over the message's lower corner, as
    /// Messenger shows them.
    private func reactionBadge(_ reactions: MessengerMessage.Reactions) -> some View {
        HStack(spacing: 1) {
            Text(reactions.emoji.joined())
                .font(.system(size: 10))
            if reactions.count > 1 {
                Text("\(reactions.count)")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
        .background(Capsule().fill(Color(white: 0.2)))
        .overlay(Capsule().stroke(.black, lineWidth: 1.5))
        .padding(.horizontal, 6)
        .accessibilityLabel(Text("\(reactions.count) reactions: \(reactions.emoji.joined())"))
    }
}

/// The controls beside a message: three round buttons, which open in place
/// into the quick reactions, the message's menu, or a confirmation.
private struct MessengerMessageActions: View {
    let message: MessengerMessage
    @ObservedObject var manager: MessagesManager
    @Binding var isOpen: Bool

    private enum Mode: Equatable {
        case buttons, reactions, menu([String]), confirm(String)
    }
    @State private var mode = Mode.buttons
    @State private var busy = false

    var body: some View {
        HStack(spacing: 4) {
            if busy {
                ProgressView().controlSize(.mini)
            } else {
                switch mode {
                case .buttons:
                    round("face.smiling", help: "React") { mode = .reactions }
                    round("arrowshape.turn.up.left.fill", help: "Reply") {
                        run { await manager.reply(to: message) }
                    }
                    round("ellipsis", help: "More") {
                        busy = true
                        Task {
                            let items = await manager.menuItems(for: message)
                            busy = false
                            mode = items.isEmpty ? .buttons : .menu(items)
                        }
                    }
                case .reactions:
                    ForEach(Array(MessagesManager.reactions.enumerated()), id: \.offset) { index, emoji in
                        Button {
                            run { await manager.react(to: message, with: index) }
                        } label: {
                            Text(emoji).font(.system(size: 15))
                        }
                        .buttonStyle(.plain)
                    }
                    close
                case .menu(let items):
                    ForEach(items, id: \.self) { item in
                        pill(item, destructive: Self.removes(item)) {
                            if Self.removes(item) {
                                mode = .confirm(item)
                            } else {
                                run { await manager.perform(item, on: message) }
                            }
                        }
                    }
                    close
                case .confirm(let item):
                    if item.lowercased() == "unsend" {
                        pill(String(localized: "Unsend for Everyone"), destructive: true) {
                            run { await manager.perform(item, on: message, choice: 0) }
                        }
                        pill(String(localized: "Unsend for You"), destructive: true) {
                            run { await manager.perform(item, on: message, choice: 1) }
                        }
                    } else {
                        pill(String(localized: "\(item) for You"), destructive: true) {
                            run { await manager.perform(item, on: message, choice: 0) }
                        }
                    }
                    close
                }
            }
        }
        .padding(.horizontal, mode == .buttons ? 0 : 6)
        .padding(.vertical, mode == .buttons ? 0 : 3)
        .background {
            if mode != .buttons {
                Capsule().fill(.white.opacity(0.12))
            }
        }
        .onChange(of: mode) { _, mode in isOpen = mode != .buttons }
    }

    /// Unsend and Remove take a message away; they are confirmed first.
    private static func removes(_ item: String) -> Bool {
        ["unsend", "remove"].contains(item.lowercased())
    }

    private func run(_ action: @escaping () async -> Void) {
        busy = true
        Task {
            await action()
            busy = false
            mode = .buttons
        }
    }

    private var close: some View {
        Button {
            mode = .buttons
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white.opacity(0.6))
        }
        .buttonStyle(.plain)
        .help("Close")
    }

    private func round(_ symbol: String, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.8))
        .help(help)
    }

    private func pill(_ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(destructive ? Color.red : Color.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
    }
}

/// A picture in a message, at most 120 points tall. GIFs move.
private struct MessengerPicture: View {
    let picture: MessengerMedia?
    var maxSide: CGFloat = 120

    var body: some View {
        Group {
            if let data = picture?.data, let image = NSImage(data: data) {
                AnimatedImageView(image: image)
                    .frame(width: fitted(image.size).width, height: fitted(image.size).height)
            } else if let picture, let url = picture.url, picture.columns > 1 || picture.rows > 1 {
                StickerFrame(url: url, columns: picture.columns, rows: picture.rows, side: min(96, maxSide))
            } else if let url = picture?.url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else {
                        placeholder
                    }
                }
                .frame(maxWidth: maxSide, maxHeight: maxSide)
            } else {
                placeholder
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(.white.opacity(0.08))
            .frame(width: min(80, maxSide), height: min(80, maxSide))
            .overlay(ProgressView().controlSize(.mini))
    }

    private func fitted(_ size: NSSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: maxSide, height: maxSide) }
        let scale = min(maxSide / size.width, maxSide / size.height, 1)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

/// A picture from Facebook's servers in a square. An animated sticker is a
/// sheet of square frames in a grid; only its first frame is shown.
private struct StickerFrame: View {
    let url: URL?
    let columns: Int
    let rows: Int
    let side: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                if columns > 1 || rows > 1 {
                    image.resizable()
                        .frame(width: side * CGFloat(columns), height: side * CGFloat(rows))
                        .frame(width: side, height: side, alignment: .topLeading)
                } else {
                    image.resizable().scaledToFit()
                }
            } else {
                Color.white.opacity(0.06)
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// NSImageView plays an animated GIF's frames; SwiftUI's Image shows one.
private struct AnimatedImageView: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.animates = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.image = image
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        if view.image !== image { view.image = image }
    }
}

/// Facebook's sticker or GIF picker, shown in place of the messages: GIFs
/// with a search field, stickers with their packs. Picking one sends it.
private struct MessengerPickerPanel: View {
    let kind: MessengerPickerKind
    @ObservedObject var manager: MessagesManager
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if kind == .gif {
                    TextField("Search GIFs", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.white.opacity(0.1)))
                        .onSubmit { Task { await manager.searchPicker(query) } }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(manager.picker?.tabs ?? []) { tab in
                                Button {
                                    Task { await manager.selectPickerTab(tab) }
                                } label: {
                                    tabLabel(tab)
                                }
                                .buttonStyle(.plain)
                                .help(tab.label)
                            }
                        }
                    }
                    .claimsHorizontalSwipe()
                }
                if manager.isPickerBusy {
                    ProgressView().controlSize(.mini)
                }
                Button {
                    Task { await manager.closePicker() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.6))
                .help("Close")
            }
            .frame(height: 22)

            if let items = manager.picker?.items, !items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHGrid(rows: rows, spacing: 4) {
                        ForEach(items) { item in
                            Button {
                                Task { await manager.sendPickerItem(item) }
                            } label: {
                                StickerFrame(url: item.url, columns: item.columns, rows: item.rows, side: cellSize)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .help(item.label)
                            .disabled(manager.isPickerBusy)
                            .onAppear {
                                if item == items.last { Task { await manager.loadMorePicker() } }
                            }
                        }
                    }
                }
                .claimsHorizontalSwipe()
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var cellSize: CGFloat { kind == .gif ? 92 : 46 }

    private var rows: [GridItem] {
        Array(repeating: GridItem(.fixed(cellSize), spacing: 4), count: kind == .gif ? 1 : 2)
    }

    @ViewBuilder
    private func tabLabel(_ tab: MessengerPicker.Tab) -> some View {
        Group {
            if let url = tab.iconURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else {
                        Color.white.opacity(0.06)
                    }
                }
                .frame(width: 18, height: 18)
            } else {
                Image(systemName: tab.index == 0 ? "magnifyingglass" : "face.smiling")
                    .font(.system(size: 11))
                    .frame(width: 18, height: 18)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(.white.opacity(tab.selected ? 0.18 : 0))
        )
    }
}

/// A file waiting to go with the next message.
private struct AttachmentChip: View {
    let url: URL
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 14, height: 14)
            Text(url.lastPathComponent)
                .font(.system(size: 10))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 140, alignment: .leading)
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.6))
            .help("Remove")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(.white.opacity(0.12)))
    }
}

/// Facebook's Forward dialog, shown in place of the messages: a search
/// field and the people and groups to send the message to.
private struct MessengerForwardPanel: View {
    let forward: MessengerForward
    @ObservedObject var manager: MessagesManager
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Forward")
                    .font(.system(size: 11, weight: .semibold))
                TextField("Search for people and groups", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.white.opacity(0.1)))
                    .onSubmit { Task { await manager.searchForward(query) } }
                if manager.isForwardBusy {
                    ProgressView().controlSize(.mini)
                }
                Button {
                    Task { await manager.closeForward() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.6))
                .help("Close")
            }
            .frame(height: 22)

            if forward.targets.isEmpty {
                Text("No one matches.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 2) {
                        ForEach(forward.targets) { target in
                            row(target)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func row(_ target: MessengerForward.Target) -> some View {
        HStack(spacing: 8) {
            AsyncImage(url: target.avatarURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .foregroundStyle(.white.opacity(0.3))
                }
            }
            .frame(width: 24, height: 24)
            .clipShape(Circle())
            Text(target.name)
                .font(.system(size: 11.5))
                .lineLimit(1)
            Spacer()
            if target.sent {
                Text("Sent")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
            } else {
                Button("Send") {
                    Task { await manager.sendForward(to: target) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(manager.isForwardBusy)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
    }
}
