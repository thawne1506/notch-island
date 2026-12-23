//
//  NotchGitHubPage.swift
//  DynamicIsland
//
//  The Home tab's GitHub page: the user's open and draft pull requests, in
//  the style of a native macOS list.
//

import AppKit
import Defaults
import SwiftUI

/// Secondary text on the notch's black, which stays dark whatever the
/// system appearance: `.secondary` would follow Light mode and vanish.
private let notchSecondaryText = Color.white.opacity(0.6)

struct NotchGitHubPage: View {
    @ObservedObject private var github = GitHubPRManager.shared
    @EnvironmentObject private var vm: DynamicIslandViewModel
    /// The repository to show, as "owner/name"; empty for all of them.
    @Default(.githubRepositoryFilter) private var repositoryFilter
    @Default(.githubShowsReady) private var showsReady
    @Default(.githubShowsDrafts) private var showsDrafts
    @State private var pageIndex = 0
    @State private var menuToken = UUID()
    @State private var sortMenuToken = UUID()
    @State private var isRepositoryPickerPresented = false
    @State private var isSortPickerPresented = false
    @State private var isFilterPopoverPresented = false
    @State private var filterMenuToken = UUID()
    @Default(.githubDefaultSort) private var defaultSortKey
    @Default(.githubDefaultSortAscending) private var defaultSortAscending
    @ObservedObject private var sortSession = NotchSortSession.shared
    fileprivate static let secondaryText = notchSecondaryText

    /// Rows per page: as many as the standard Home height holds, so turning
    /// to this page never resizes the notch.
    static let pageSize = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .foregroundStyle(.white)
        .onChange(of: repositoryFilter) { _, _ in pageIndex = 0 }
        .onChange(of: showsReady) { _, _ in pageIndex = 0 }
        .onChange(of: showsDrafts) { _, _ in pageIndex = 0 }
        .onChange(of: sort) { _, _ in pageIndex = 0 }
        .onChange(of: isSortPickerPresented) { _, presented in
            // Keeps the notch open while the menu is up, like the other popovers.
            vm.setMediaOutputPopoverActive(presented, token: sortMenuToken)
        }
        .onDisappear {
            vm.setMediaOutputPopoverActive(false, token: sortMenuToken)
        }
        .onChange(of: rows.count) { _, _ in pageIndex = min(pageIndex, pageCount - 1) }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 6) {
            Image("Github")
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 15, height: 15)

            if isSignedIn {
                // Gives way step by step on a narrow notch: the count goes
                // first, then Open and Draft fold into a filter button, then
                // the pager shortens; the repository name truncates last.
                ViewThatFits(in: .horizontal) {
                    headerControls(showsCount: true, foldsFilters: false, shortPager: false)
                    headerControls(showsCount: false, foldsFilters: false, shortPager: false)
                    headerControls(showsCount: false, foldsFilters: true, shortPager: false)
                    headerControls(showsCount: false, foldsFilters: true, shortPager: true)
                }
                // The popovers hang off fixed spots rather than the buttons:
                // only one of the rows above is on screen at a time.
                .background(alignment: .leading) {
                    Color.clear
                        .frame(width: 120, height: 20)
                        .popover(isPresented: $isRepositoryPickerPresented, arrowEdge: .bottom) {
                            GitHubRepositoryPicker(
                                repositories: repositories.map { ($0, count(in: $0)) },
                                total: github.pullRequests.count + github.otherHighlightedNotifications.count,
                                selection: repositoryFilter
                            ) { choice in
                                repositoryFilter = choice
                                isRepositoryPickerPresented = false
                            }
                        }
                }
                .background(alignment: .trailing) {
                    Color.clear
                        .frame(width: 110, height: 20)
                        .popover(isPresented: $isFilterPopoverPresented, arrowEdge: .bottom) {
                            stateFilters
                                .padding(12)
                        }
                }
                .onChange(of: isRepositoryPickerPresented) { _, presented in
                    // Keeps the notch open while the picker is up, like the other popovers.
                    vm.setMediaOutputPopoverActive(presented, token: menuToken)
                }
                .onChange(of: isFilterPopoverPresented) { _, presented in
                    vm.setMediaOutputPopoverActive(presented, token: filterMenuToken)
                }
                .onDisappear {
                    vm.setMediaOutputPopoverActive(false, token: menuToken)
                    vm.setMediaOutputPopoverActive(false, token: filterMenuToken)
                }
            } else {
                // Nothing to pick or filter until gh is installed and signed in.
                Text(verbatim: "GitHub")
                    .font(.system(size: 15, weight: .semibold))

                Spacer(minLength: 8)
            }

            if isSignedIn {
                sortButton
            }

            Button {
                github.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Self.secondaryText)
                    .rotationEffect(.degrees(github.status == .loading ? 360 : 0))
                    .animation(
                        github.status == .loading
                            ? .linear(duration: 1).repeatForever(autoreverses: false)
                            : .default,
                        value: github.status == .loading
                    )
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Refresh")
        }
    }

    /// The repository, the count, the Open/Draft filters and the pager, in
    /// one of the shapes the header steps through as space runs out.
    private func headerControls(showsCount: Bool, foldsFilters: Bool, shortPager: Bool) -> some View {
        HStack(alignment: .center, spacing: 6) {
            repositoryPicker

            if showsCount && !rows.isEmpty {
                Text("\(rows.count)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Self.secondaryText)
            }

            Spacer(minLength: 8)

            if foldsFilters {
                filterButton
            } else {
                stateFilters
                    .padding(.trailing, 4)
            }

            if pageCount > 1 {
                pager(short: shortPager)
            }
        }
    }

    /// Open and Draft behind one button, for a notch too narrow for both
    /// checkboxes. Tinted while one of them is cleared.
    private var filterButton: some View {
        let isFiltered = !(showsReady && showsDrafts)
        return Button {
            isFilterPopoverPresented.toggle()
        } label: {
            Image(systemName: isFiltered
                  ? "line.3.horizontal.decrease.circle.fill"
                  : "line.3.horizontal.decrease.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isFiltered ? Color.accentColor : Self.secondaryText)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Filter"))
    }

    private static let sortPage = "github"

    private var defaultSort: NotchSort {
        NotchSort(key: defaultSortKey, ascending: defaultSortAscending)
    }

    /// The order in view: the saved default until it is changed here.
    private var sort: NotchSort {
        sortSession.sort(for: Self.sortPage, default: defaultSort)
    }

    private var sortButton: some View {
        NotchSortButton(
            options: GitHubSortOrder.allCases.map { ($0.rawValue, $0.title) },
            sort: sort,
            defaultSort: defaultSort,
            change: { sortSession.set($0, for: Self.sortPage) },
            setDefault: {
                defaultSortKey = sort.key
                defaultSortAscending = sort.ascending
            },
            isPresented: $isSortPickerPresented
        )
    }

    /// The repository in view, with a chevron like a pop-up button; clicking
    /// opens a native menu of every repository with an open pull request.
    private var repositoryPicker: some View {
        Button {
            isRepositoryPickerPresented.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(repositoryFilter.isEmpty ? String(localized: "All Repositories") : Self.shortName(repositoryFilter))
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Self.secondaryText)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.08))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(repositoryFilter.isEmpty ? String(localized: "All Repositories") : repositoryFilter)
    }

    /// Open and Draft checkboxes. The last one ticked cannot be cleared, so
    /// the list is never filtered down to nothing.
    private var stateFilters: some View {
        HStack(spacing: 10) {
            Toggle(isOn: $showsReady) {
                filterLabel(String(localized: "Open"), count: count(drafts: false))
            }
            .disabled(showsReady && !showsDrafts)
            Toggle(isOn: $showsDrafts) {
                filterLabel(String(localized: "Draft"), count: count(drafts: true))
            }
            .disabled(showsDrafts && !showsReady)
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
        // The notch is black whatever the system appearance.
        .environment(\.colorScheme, .dark)
    }

    private func filterLabel(_ title: String, count: Int) -> some View {
        HStack(spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
            Text("\(count)")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Self.secondaryText)
        }
        .foregroundStyle(.white)
    }

    /// Open pull requests of one kind in the picked repository.
    private func count(drafts: Bool) -> Int {
        github.pullRequests.filter {
            $0.isDraft == drafts && (repositoryFilter.isEmpty || $0.repository == repositoryFilter)
        }.count
    }

    /// "‹ 1 of 3 ›", like Preview's page controls; "‹ 1/3 ›" when short.
    private func pager(short: Bool) -> some View {
        HStack(spacing: 2) {
            pagerButton(symbol: "chevron.left", enabled: pageIndex > 0) {
                pageIndex -= 1
            }
            Text(short ? "\(pageIndex + 1)/\(pageCount)" : String(localized: "\(pageIndex + 1) of \(pageCount)"))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Self.secondaryText)
                .lineLimit(1)
                .frame(minWidth: short ? 24 : 38)
            pagerButton(symbol: "chevron.right", enabled: pageIndex < pageCount - 1) {
                pageIndex += 1
            }
        }
    }

    private func pagerButton(symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.smooth(duration: 0.25)) { action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Color.white : Color.white.opacity(0.25))
        .disabled(!enabled)
    }

    /// False while gh is missing or signed out: the list, and the controls
    /// that act on it, would only show stale data.
    private var isSignedIn: Bool {
        github.status != .missingCLI && github.status != .signedOut
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch github.status {
        case .missingCLI:
            placeholder(
                symbol: "terminal",
                title: String(localized: "GitHub CLI not found"),
                detail: String(localized: "Install it with `brew install gh`, then run `gh auth login`.")
            )
        case .signedOut:
            placeholder(
                symbol: "person.crop.circle.badge.exclamationmark",
                title: String(localized: "Not signed in to GitHub"),
                detail: String(localized: "Run `gh auth login` in Terminal, then refresh.")
            )
        case .failed(let message) where github.pullRequests.isEmpty:
            placeholder(
                symbol: "exclamationmark.triangle",
                title: String(localized: "Couldn't load pull requests"),
                detail: message
            )
        case .loading where github.pullRequests.isEmpty:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            if rows.isEmpty {
                placeholder(
                    symbol: "checkmark.circle",
                    title: String(localized: "No Pull Requests"),
                    detail: ""
                )
            } else {
                list
            }
        }
    }

    /// Every repository with a pull request or fresh notification, for the menu.
    private var repositories: [String] {
        Array(Set(github.pullRequests.map(\.repository) + github.otherHighlightedNotifications.map(\.repository)))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private func count(in repository: String) -> Int {
        github.pullRequests.filter { $0.repository == repository }.count
            + github.otherHighlightedNotifications.filter { $0.repository == repository }.count
    }

    /// Fresh notifications about anything else first (they are the news),
    /// then the user's own pull requests, in the order picked.
    private var rows: [GitHubPageRow] {
        let open = (GitHubSortOrder(rawValue: sort.key) ?? .updated).sorted(
            github.pullRequests.filter { $0.isDraft ? showsDrafts : showsReady },
            ascending: sort.ascending
        )
        let all = github.otherHighlightedNotifications.map(GitHubPageRow.notification)
            + open.map(GitHubPageRow.pullRequest)
        guard !repositoryFilter.isEmpty else { return all }
        return all.filter { $0.repository == repositoryFilter }
    }

    private var pageCount: Int {
        max(1, (rows.count + Self.pageSize - 1) / Self.pageSize)
    }

    private var pageRows: [GitHubPageRow] {
        let start = min(pageIndex, pageCount - 1) * Self.pageSize
        return Array(rows.dropFirst(start).prefix(Self.pageSize))
    }

    private var list: some View {
        let shown = pageRows
        return VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                switch row {
                case .pullRequest(let pr):
                    let thread = github.highlightedNotification(for: pr)
                    GitHubPullRequestRow(
                        pullRequest: pr,
                        notification: thread,
                        isHighlighted: thread != nil,
                        showsRepository: repositoryFilter.isEmpty
                    )
                case .notification(let thread):
                    GitHubNotificationRow(
                        notification: thread,
                        showsRepository: repositoryFilter.isEmpty
                    )
                }
                if index < shown.count - 1 {
                    Divider()
                        .overlay(Color.white.opacity(0.08))
                        .padding(.leading, 30)
                }
            }
        }
        .id(pageIndex)
        .transition(.opacity)
    }

    private func placeholder(symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Self.secondaryText)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            if !detail.isEmpty {
                Text(.init(detail))
                    .font(.system(size: 11))
                    .foregroundStyle(Self.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 320)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static func shortName(_ repository: String) -> String {
        repository.split(separator: "/").last.map(String.init) ?? repository
    }
}

/// One line of the list: one of the user's pull requests, or a fresh
/// notification about something else.
private enum GitHubPageRow: Identifiable {
    case pullRequest(GitHubPullRequest)
    case notification(GitHubNotification)

    var id: String {
        switch self {
        case .pullRequest(let pr): return "pr-\(pr.id)"
        case .notification(let thread): return "thread-\(thread.id)"
        }
    }

    var repository: String {
        switch self {
        case .pullRequest(let pr): return pr.repository
        case .notification(let thread): return thread.repository
        }
    }
}

/// The repository list, laid out like the weather page's location picker:
/// a checkmark beside the one in view and a count beside each.
/// The ways the GitHub page can order pull requests.
enum GitHubSortOrder: String, CaseIterable {
    case updated, created, comments, repository

    var title: String {
        switch self {
        case .updated: return String(localized: "Last Updated")
        case .created: return String(localized: "Date Created")
        case .comments: return String(localized: "Comments")
        case .repository: return String(localized: "Repository")
        }
    }

    /// Ties keep the newest activity first.
    func sorted(_ pullRequests: [GitHubPullRequest], ascending: Bool) -> [GitHubPullRequest] {
        switch self {
        case .updated: return notchSorted(pullRequests, ascending: ascending) { $0.updatedAt }
        case .created: return notchSorted(pullRequests, ascending: ascending) { $0.createdAt }
        case .comments: return notchSorted(pullRequests, ascending: ascending) { $0.commentCount + $0.reviewCount }
        case .repository: return notchSorted(pullRequests, ascending: ascending) { $0.repository.lowercased() }
        }
    }
}

private struct GitHubRepositoryPicker: View {
    let repositories: [(name: String, count: Int)]
    let total: Int
    let selection: String
    let choose: (String) -> Void
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Repository")
                .font(.callout.weight(.semibold))

            VStack(spacing: 2) {
                row(value: "", title: String(localized: "All Repositories"), count: total)
                if !repositories.isEmpty {
                    Divider().padding(.vertical, 4)
                }
                ForEach(repositories, id: \.name) { repository in
                    row(value: repository.name, title: repository.name, count: repository.count)
                }
            }
        }
        .frame(width: 280)
        .padding(14)
    }

    private func row(value: String, title: String, count: Int) -> some View {
        Button {
            choose(value)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(selection == value ? 1 : 0)
                    .frame(width: 14)
                Text(title)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text("\(count)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovered == value ? Color.primary.opacity(0.08) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? value : (hovered == value ? nil : hovered) }
    }
}

// MARK: - Row

private struct GitHubPullRequestRow: View {
    fileprivate static let secondaryText = notchSecondaryText
    let pullRequest: GitHubPullRequest
    let notification: GitHubNotification?
    let isHighlighted: Bool
    /// Off when one repository is picked: its name would repeat on every row.
    var showsRepository = true
    @State private var isHovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(pullRequest.url)
        } label: {
            HStack(alignment: .center, spacing: 8) {
                // Mail's unread dot.
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 7, height: 7)
                    .opacity(isHighlighted ? 1 : 0)
                    .frame(width: 8)

                Image(systemName: stateSymbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(stateColor)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(pullRequest.title)
                            .font(.system(size: 13, weight: isHighlighted ? .semibold : .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if pullRequest.isDraft && pullRequest.state == .open {
                            tag(String(localized: "Draft"), color: .gray)
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(isHighlighted ? Color.white.opacity(0.85) : Self.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                trailingStatus
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(isHovering ? 0.08 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(pullRequest.url.absoluteString)
    }

    private var subtitle: String {
        let place = showsRepository
            ? "\(NotchGitHubPage.shortName(pullRequest.repository)) #\(pullRequest.number)"
            : "#\(pullRequest.number)"
        if let notification, isHighlighted {
            return "\(notification.summary) · \(place)"
        }
        let relative = Self.relativeFormatter.localizedString(for: pullRequest.updatedAt, relativeTo: Date())
        return "\(place) · \(relative)"
    }

    @ViewBuilder
    private var trailingStatus: some View {
        HStack(spacing: 8) {
            switch pullRequest.review {
            case .approved:
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                    .help("Approved")
            case .changesRequested:
                Image(systemName: "exclamationmark.bubble.fill")
                    .foregroundStyle(.orange)
                    .help("Changes requested")
            case .reviewRequired, .none:
                EmptyView()
            }

            if pullRequest.commentCount > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "bubble.left")
                    Text("\(pullRequest.commentCount)")
                        .monospacedDigit()
                }
                .foregroundStyle(Self.secondaryText)
            }

            switch pullRequest.checks {
            case .success:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .help("Checks passed")
            case .failure:
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
                    .help("Checks failed")
            case .pending:
                Image(systemName: "clock.fill")
                    .foregroundStyle(.yellow)
                    .help("Checks running")
            case .none:
                EmptyView()
            }
        }
        .font(.system(size: 11, weight: .medium))
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.3)))
            .foregroundStyle(.white.opacity(0.85))
    }

    private var stateSymbol: String {
        switch pullRequest.state {
        case .merged: return "arrow.triangle.merge"
        case .closed: return "xmark.circle"
        case .open: return "arrow.triangle.pull"
        }
    }

    /// GitHub's own colours: green open, grey draft, purple merged, red closed.
    private var stateColor: Color {
        switch pullRequest.state {
        case .merged: return .purple
        case .closed: return .red
        case .open: return pullRequest.isDraft ? .gray : .green
        }
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()
}

// MARK: - Notification row

/// A fresh notification about something other than the user's own open pull
/// requests: someone else's pull request, an issue, a workflow run.
private struct GitHubNotificationRow: View {
    let notification: GitHubNotification
    var showsRepository = true
    @State private var isHovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(notification.webURL)
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 7, height: 7)
                    .frame(width: 8)

                Image(systemName: notification.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(symbolColor)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 2) {
                    Text(notification.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Text(Self.relativeFormatter.localizedString(for: notification.updatedAt, relativeTo: Date()))
                    .font(.system(size: 11))
                    .foregroundStyle(notchSecondaryText)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(isHovering ? 0.08 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(notification.webURL.absoluteString)
    }

    private var subtitle: String {
        var place = showsRepository ? NotchGitHubPage.shortName(notification.repository) : ""
        if let number = notification.number {
            place += place.isEmpty ? "#\(number)" : " #\(number)"
        }
        return place.isEmpty ? notification.summary : "\(notification.summary) · \(place)"
    }

    private var symbolColor: Color {
        switch notification.type {
        case "PullRequest": return .green
        case "Issue": return .green
        case "CheckSuite": return notification.title.localizedCaseInsensitiveContains("failed") ? .red : .white
        default: return .white
        }
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()
}

// MARK: - Closed notch badge

/// Beside the closed notch while a pull request has unseen news: the pull
/// request symbol and how many have news. Opening the GitHub page clears it.
struct GitHubNotchBadge: View {
    @ObservedObject private var github = GitHubPRManager.shared

    var body: some View {
        let count = github.unseenCount
        HStack(spacing: 4) {
            Image("Github")
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 11, height: 11)
            Text("\(count)")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .frame(height: 18)
        .background(Capsule().fill(Color.accentColor))
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        .opacity(count > 0 ? 1 : 0)
        .scaleEffect(count > 0 ? 1 : 0.6)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: count)
        .contentTransition(.numericText())
        .accessibilityLabel(Text("\(count) new GitHub notifications"))
    }
}
