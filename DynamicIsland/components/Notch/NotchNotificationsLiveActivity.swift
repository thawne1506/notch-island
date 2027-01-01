//
//  NotchNotificationsLiveActivity.swift
//  DynamicIsland
//
//  What the user hasn't seen yet on GitHub, ClickUp and Messenger, shown inside the
//  closed notch: the sources' icons stacked on the left, how many sources
//  have news on the right. While music plays, the newest source's icon sits on the album art
//  and the total takes the spectrum's place. Clicking the notch then opens
//  the newest source: its Home page, or the Messages tab.
//
//  Drawn inside the notch rather than beside it: beside the notch the
//  badges covered the menu bar's own icons, and under it they met the pet.
//

import Defaults
import SwiftUI

/// One app with something the user hasn't seen.
struct NotchNotificationSource: Equatable, Identifiable {
    /// The Home page it opens (`HomePage` key), or `messagesID`.
    let id: String
    let imageName: String
    let count: Int
    /// When its newest unseen item happened.
    let newest: Date
    /// `imageName` is an SF Symbol rather than an asset.
    var isSymbol = false

    /// Messenger opens the Messages tab, not a Home page.
    static let messagesID = "messages"
}

/// Every source with something unseen, newest first.
struct NotchNotificationSummary: Equatable {
    let sources: [NotchNotificationSource]

    /// Nil when there is nothing to show.
    init?(_ sources: [NotchNotificationSource]) {
        let shown = sources.filter { $0.count > 0 }.sorted { $0.newest > $1.newest }
        guard !shown.isEmpty else { return nil }
        self.sources = shown
    }

    var total: Int { sources.reduce(0) { $0 + $1.count } }
    var newest: NotchNotificationSource { sources[0] }

    /// At most two icons in the stack; the rest are counted in a "+n".
    static let maxIcons = 2
    var stackedIcons: [NotchNotificationSource] { Array(sources.prefix(Self.maxIcons)) }
    var hiddenSourceCount: Int { max(0, sources.count - Self.maxIcons) }

    /// What the notch reads: how many sources have news (not how many items).
    var countText: String { "\(sources.count)" }

    func contains(any ids: Set<String>) -> Bool { sources.contains { ids.contains($0.id) } }

    var id: String { "notifications-\(sources.map { "\($0.id)\($0.count)" }.joined(separator: "-"))" }

    /// GitHub and ClickUp, each only while its Home page is on, and
    /// Messenger while the Messages tab is on.
    @MainActor
    static func current() -> NotchNotificationSummary? {
        #if DEBUG
        if let preview = debugPreview() { return preview }
        #endif
        var sources: [NotchNotificationSource] = []
        if Defaults[.showGitHubHomePage] {
            let unseen = GitHubPRManager.shared.unseenNotifications
            if let newest = unseen.map(\.updatedAt).max() {
                sources.append(NotchNotificationSource(id: "github", imageName: "Github", count: unseen.count, newest: newest))
            }
        }
        if Defaults[.showClickUpHomePage] {
            let unseen = ClickUpTaskManager.shared.unseenNews
            if let newest = unseen.map(\.date).max() {
                sources.append(NotchNotificationSource(id: "clickup", imageName: "ClickUp", count: unseen.count, newest: newest))
            }
        }
        if Defaults[.enableMessagesFeature] {
            let messenger = MessagesManager.shared
            if messenger.unreadCount > 0 {
                sources.append(NotchNotificationSource(id: NotchNotificationSource.messagesID,
                                                       imageName: "bubble.left.and.bubble.right.fill",
                                                       count: messenger.unreadCount,
                                                       newest: messenger.lastUnreadAt ?? .distantPast,
                                                       isSymbol: true))
            }
        }
        return NotchNotificationSummary(sources)
    }

    #if DEBUG
    /// Made-up news, to see the notch without waiting for real news (Debug
    /// builds only): `defaults write com.thawne1506.notchisland.dev
    /// debugNotificationPreview -int N` shows the first N of Messenger,
    /// ClickUp and GitHub, newest first; `defaults delete` ends it.
    private static func debugPreview() -> NotchNotificationSummary? {
        let count = UserDefaults.standard.integer(forKey: "debugNotificationPreview")
        guard count > 0 else { return nil }
        let now = Date()
        let all = [
            NotchNotificationSource(id: NotchNotificationSource.messagesID, imageName: "bubble.left.and.bubble.right.fill",
                                    count: 1, newest: now, isSymbol: true),
            NotchNotificationSource(id: "clickup", imageName: "ClickUp", count: 1, newest: now - 60),
            NotchNotificationSource(id: "github", imageName: "Github", count: 1, newest: now - 120),
        ]
        return NotchNotificationSummary(Array(all.prefix(count)))
    }
    #endif
}

/// A source's logo in a small dark circle, ringed in black so stacked
/// circles stay apart.
struct NotchNotificationIcon: View {
    let imageName: String
    var isSymbol = false
    let size: CGFloat

    init(source: NotchNotificationSource, size: CGFloat) {
        self.imageName = source.imageName
        self.isSymbol = source.isSymbol
        self.size = size
    }

    var body: some View {
        (isSymbol ? Image(systemName: imageName) : Image(imageName))
            .renderingMode(.template)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: size * 0.56, height: size * 0.56)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Color(white: 0.24)))
            .overlay(Circle().strokeBorder(Color.black, lineWidth: 1.5))
    }
}

/// The sources' icons overlapping like avatars, newest in front.
struct NotchNotificationStack: View {
    let summary: NotchNotificationSummary
    let iconSize: CGFloat

    /// How far each icon shows from under the one in front of it.
    private var step: CGFloat { iconSize * 0.62 }

    var width: CGFloat {
        let items = summary.stackedIcons.count + (summary.hiddenSourceCount > 0 ? 1 : 0)
        return iconSize + step * CGFloat(max(0, items - 1))
    }

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(Array(summary.stackedIcons.enumerated()), id: \.element.id) { index, source in
                NotchNotificationIcon(source: source, size: iconSize)
                    .offset(x: step * CGFloat(index))
                    .zIndex(Double(summary.stackedIcons.count - index))
            }
            if summary.hiddenSourceCount > 0 {
                Text("+\(summary.hiddenSourceCount)")
                    .font(.system(size: iconSize * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: iconSize, height: iconSize)
                    .background(Circle().fill(Color(white: 0.24)))
                    .overlay(Circle().strokeBorder(Color.black, lineWidth: 1.5))
                    .offset(x: step * CGFloat(summary.stackedIcons.count))
            }
        }
        .frame(width: width, height: iconSize, alignment: .leading)
        .animation(.smooth(duration: 0.3), value: summary.sources.map(\.id))
    }
}

/// The closed notch with notifications and nothing else to show:
///   [stacked icons] ─── [ notch ] ─── [total]
/// Both sides the same width, so the notch stays centred.
struct NotchNotificationsLiveActivity: View {
    @EnvironmentObject var vm: DynamicIslandViewModel
    let summary: NotchNotificationSummary

    var body: some View {
        let iconSize = max(14, min(20, vm.effectiveClosedNotchHeight - 14))
        let stack = NotchNotificationStack(summary: summary, iconSize: iconSize)
        let sideWidth = max(stack.width, 28) + 6

        HStack(spacing: 0) {
            stack
                .frame(width: sideWidth, alignment: .leading)

            Rectangle()
                .fill(Color.black)
                .frame(width: vm.closedNotchSize.width)

            NotchNotificationTotal(summary: summary)
                .frame(width: sideWidth, alignment: .trailing)
        }
        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("New notifications from \(summary.sources.count) apps"))
    }
}

/// How many sources have news, in the accent colour the old badges used.
struct NotchNotificationTotal: View {
    let summary: NotchNotificationSummary

    var body: some View {
        Text(summary.countText)
            .font(.system(.callout, design: .rounded, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(Color.accentColor)
            .contentTransition(.numericText(countsDown: false))
            .animation(.smooth(duration: 0.3), value: summary.sources.count)
    }
}

/// A blue dot at the top right of a tab's or a Home page's icon while one
/// of `sources` has news. It watches the sources itself, so the icon's own
/// view doesn't redraw with every count.
struct NotchNewsDot: View {
    let sources: Set<String>
    var size: CGFloat = 6
    @ObservedObject private var github = GitHubPRManager.shared
    @ObservedObject private var clickup = ClickUpTaskManager.shared
    @ObservedObject private var messenger = MessagesManager.shared

    init(_ sources: Set<String>, size: CGFloat = 6) {
        self.sources = sources
        self.size = size
    }

    var body: some View {
        if NotchNotificationSummary.current()?.contains(any: sources) == true {
            Circle()
                .fill(Color.blue)
                .overlay(Circle().strokeBorder(Color.black, lineWidth: 1))
                .frame(width: size, height: size)
                .transition(.scale.combined(with: .opacity))
                .allowsHitTesting(false)
        }
    }
}
