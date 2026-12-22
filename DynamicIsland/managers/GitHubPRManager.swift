//
//  GitHubPRManager.swift
//  DynamicIsland
//
//  The signed-in GitHub user's pull requests for the Home tab's GitHub page,
//  and their GitHub notifications inbox, counted by a badge beside the
//  closed notch until the page is opened.
//

import AppKit
import Combine
import Defaults
import Foundation

/// One of the user's pull requests, as the GitHub page shows it.
struct GitHubPullRequest: Codable, Equatable, Identifiable {
    enum State: String, Codable {
        case open, merged, closed
    }

    enum Checks: String, Codable {
        case none, pending, success, failure
    }

    enum Review: String, Codable {
        case none, approved, changesRequested, reviewRequired
    }

    let id: String
    let number: Int
    let title: String
    let url: URL
    let repository: String
    let isDraft: Bool
    let state: State
    let updatedAt: Date
    let checks: Checks
    let review: Review
    /// Issue comments plus reviews, to notice new ones.
    let commentCount: Int
    let reviewCount: Int
    /// Who wrote the newest comment and review: news only when it is not the user.
    let lastCommentAuthor: String?
    let lastReviewAuthor: String?
    let lastReviewState: String?
    /// Optional: pull requests saved before it was kept have none.
    var createdAt: Date? = nil
}

/// An unread thread from the user's GitHub notifications inbox.
struct GitHubNotification: Codable, Equatable, Identifiable {
    /// The thread id: stays the same as new activity arrives on it.
    let id: String
    /// Why GitHub sent it: review_requested, mention, comment, ci_activity...
    let reason: String
    /// What it is about: PullRequest, Issue, CheckSuite, Release...
    let type: String
    let title: String
    let repository: String
    /// The pull request or issue number, when it is about one.
    let number: Int?
    let webURL: URL
    let updatedAt: Date

    /// A short line for the row, from the reason.
    var summary: String {
        switch reason {
        case "review_requested": return String(localized: "Review requested")
        case "mention", "team_mention": return String(localized: "You were mentioned")
        case "comment": return String(localized: "New comment")
        case "author": return String(localized: "New activity on your thread")
        case "state_change": return String(localized: "Merged or closed")
        case "ci_activity": return String(localized: "Workflow run finished")
        case "assign": return String(localized: "Assigned to you")
        case "approval_requested": return String(localized: "Deployment approval requested")
        case "security_alert": return String(localized: "Security alert")
        default: return String(localized: "New activity")
        }
    }

    var symbol: String {
        switch type {
        case "PullRequest": return "arrow.triangle.pull"
        case "Issue": return "smallcircle.filled.circle"
        case "CheckSuite": return "gearshape.2"
        case "Release": return "tag"
        case "Discussion": return "bubble.left.and.bubble.right"
        default: return "bell"
        }
    }

    func matches(_ pullRequest: GitHubPullRequest) -> Bool {
        type == "PullRequest" && repository == pullRequest.repository && number == pullRequest.number
    }
}

@MainActor
final class GitHubPRManager: ObservableObject {
    static let shared = GitHubPRManager()

    enum Status: Equatable {
        case idle
        case loading
        case ready
        /// The `gh` command line tool is not installed.
        case missingCLI
        /// `gh` is installed but not signed in.
        case signedOut
        case failed(String)
    }

    /// Open pull requests, drafts included, newest activity first.
    @Published private(set) var pullRequests: [GitHubPullRequest] = []
    @Published private(set) var status: Status = .idle
    @Published private(set) var login: String?
    /// Unread threads in the GitHub notifications inbox, newest first.
    @Published private(set) var notifications: [GitHubNotification] = []
    /// When each thread was last looked at here, by its `updatedAt` then.
    /// A thread is news while GitHub has activity newer than this.
    @Published private var seenUpdates: [String: Date] = [:] {
        didSet { persistSeen() }
    }
    /// Threads that were news when the page opened, or arrived while it was
    /// open: their rows keep a dot until the page is left.
    @Published private(set) var highlightedIDs: Set<String> = []
    @Published private(set) var lastUpdated: Date?

    /// Threads with activity not seen here yet.
    var unseenNotifications: [GitHubNotification] {
        notifications.filter { thread in
            guard let seen = seenUpdates[thread.id] else { return true }
            return thread.updatedAt > seen
        }
    }

    /// What the badge beside the closed notch counts.
    var unseenCount: Int { unseenNotifications.count }

    /// The highlighted thread about this pull request, if any.
    func highlightedNotification(for pullRequest: GitHubPullRequest) -> GitHubNotification? {
        notifications.first { highlightedIDs.contains($0.id) && $0.matches(pullRequest) }
    }

    /// Highlighted threads that are not about one of the listed pull
    /// requests: other people's pull requests, issues, workflow runs.
    var otherHighlightedNotifications: [GitHubNotification] {
        notifications.filter { thread in
            highlightedIDs.contains(thread.id)
                && !pullRequests.contains(where: { thread.matches($0) })
        }
    }

    private var token: String?
    private var timer: Timer?
    private var isPageVisible = false
    private var isFetching = false
    private var enabledObserver: Defaults.Observation?
    /// GitHub's Last-Modified for the inbox: asking with it costs no rate
    /// limit when nothing changed.
    private var inboxLastModified: String?

    private static let pollInterval: TimeInterval = 60
    private static let snapshotKey = "githubPRSnapshot"
    private static let seenKey = "githubNotificationsSeen"
    private static let baselineKey = "githubNotificationsBaseline"

    private init() {
        loadPersisted()
        enabledObserver = Defaults.observe(.showGitHubHomePage, options: []) { [weak self] change in
            Task { @MainActor in self?.setEnabled(change.newValue) }
        }
        setEnabled(Defaults[.showGitHubHomePage])
    }

    // MARK: Polling

    private func setEnabled(_ enabled: Bool) {
        timer?.invalidate()
        timer = nil
        guard enabled else { return }
        refresh()
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        guard Defaults[.showGitHubHomePage], !isFetching else { return }
        isFetching = true
        if pullRequests.isEmpty, status != .ready { status = .loading }
        Task {
            defer { isFetching = false }
            await fetch()
        }
    }

    private func fetch() async {
        if token == nil {
            switch await Self.readCLIToken() {
            case .success(let value):
                token = value
            case .failure(let error):
                status = error.status
                signOutCleanup()
                return
            }
        }
        guard let token else { return }

        do {
            async let inbox = Self.fetchNotifications(token: token, lastModified: inboxLastModified)
            let result = try await Self.query(token: token)
            login = result.login
            let open = result.pullRequests.filter { $0.state == .open }
            pullRequests = open.sorted { $0.updatedAt > $1.updatedAt }
            snapshot = open

            if let (threads, lastModified) = try await inbox {
                inboxLastModified = lastModified
                apply(threads)
            }
            status = .ready
            lastUpdated = Date()
        } catch GitHubAPIError.unauthorized {
            // Signed out or the token was refreshed: ask gh again next time.
            self.token = nil
            status = .signedOut
            signOutCleanup()
        } catch {
            if pullRequests.isEmpty { status = .failed(error.localizedDescription) }
        }
    }

    /// Without a sign-in nothing here is current: drop the list and the
    /// inbox so neither the page nor the badge shows stale news.
    private func signOutCleanup() {
        pullRequests = []
        notifications = []
        highlightedIDs = []
        snapshot = []
        inboxLastModified = nil
    }

    // MARK: News

    private func apply(_ threads: [GitHubNotification]) {
        notifications = threads.sorted { $0.updatedAt > $1.updatedAt }

        // The first time, what is already in the inbox is not news.
        if !UserDefaults.standard.bool(forKey: Self.baselineKey) {
            UserDefaults.standard.set(true, forKey: Self.baselineKey)
            markSeen(threads)
            return
        }

        if isPageVisible {
            let fresh = unseenNotifications
            highlightedIDs.formUnion(fresh.map(\.id))
            markSeen(fresh)
        }

        // Forget threads that left the inbox (read on GitHub).
        let current = Set(threads.map(\.id))
        let kept = seenUpdates.filter { current.contains($0.key) }
        if kept.count != seenUpdates.count { seenUpdates = kept }
    }

    private func markSeen(_ threads: [GitHubNotification]) {
        guard !threads.isEmpty else { return }
        var updates = seenUpdates
        for thread in threads { updates[thread.id] = thread.updatedAt }
        seenUpdates = updates
    }

    /// The GitHub page came on or left the screen. Arriving marks every
    /// unseen thread as seen here (not on GitHub); their rows stay marked
    /// until the page is left.
    func setPageVisible(_ visible: Bool) {
        guard visible != isPageVisible else { return }
        isPageVisible = visible
        if visible {
            let fresh = unseenNotifications
            highlightedIDs = Set(fresh.map(\.id))
            markSeen(fresh)
            if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 15 { return }
            refresh()
        } else {
            highlightedIDs = []
        }
    }

    // MARK: Persistence

    /// The last open pull requests, shown straight away at launch.
    private var snapshot: [GitHubPullRequest] = [] {
        didSet {
            if let data = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(data, forKey: Self.snapshotKey)
            }
        }
    }

    private func loadPersisted() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.snapshotKey),
           let saved = try? JSONDecoder().decode([GitHubPullRequest].self, from: data) {
            snapshot = saved
            pullRequests = saved.sorted { $0.updatedAt > $1.updatedAt }
        }
        if let data = defaults.data(forKey: Self.seenKey),
           let saved = try? JSONDecoder().decode([String: Date].self, from: data) {
            seenUpdates = saved
        }
        // Left over from the version that compared snapshots.
        defaults.removeObject(forKey: "githubPRUnread")
        defaults.removeObject(forKey: "githubPRLoadedOnce")
    }

    private func persistSeen() {
        if let data = try? JSONEncoder().encode(seenUpdates) {
            UserDefaults.standard.set(data, forKey: Self.seenKey)
        }
    }

    // MARK: Notifications API

    /// The unread inbox, or nil when it has not changed since `lastModified`.
    private static func fetchNotifications(
        token: String,
        lastModified: String?
    ) async throws -> ([GitHubNotification], String?)? {
        var request = URLRequest(url: URL(string: "https://api.github.com/notifications?per_page=50")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("NotchIsland", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        if let lastModified { request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since") }

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        if code == 304 { return nil }
        if code == 401 { throw GitHubAPIError.unauthorized }
        guard (200..<300).contains(code) else { throw GitHubAPIError.badResponse(code) }

        let threads = try JSONDecoder.github.decode([NotificationPayload].self, from: data)
            .map(\.notification)
        return (threads, http?.value(forHTTPHeaderField: "Last-Modified"))
    }

    private struct NotificationPayload: Decodable {
        struct Subject: Decodable {
            let title: String
            let url: String?
            let type: String
        }
        struct Repository: Decodable {
            let full_name: String
            let html_url: String
        }

        let id: String
        let reason: String
        let updated_at: Date
        let subject: Subject
        let repository: Repository

        var notification: GitHubNotification {
            // https://api.github.com/repos/o/r/pulls/12 -> https://github.com/o/r/pull/12
            var number: Int?
            var web = URL(string: repository.html_url) ?? URL(string: "https://github.com/notifications")!
            if let api = subject.url, let tail = api.split(separator: "/").last, let value = Int(tail) {
                number = value
                if subject.type == "PullRequest" {
                    web = web.appendingPathComponent("pull/\(value)")
                } else if subject.type == "Issue" {
                    web = web.appendingPathComponent("issues/\(value)")
                }
            } else if subject.type == "CheckSuite" {
                web = web.appendingPathComponent("actions")
            }
            return GitHubNotification(
                id: id,
                reason: reason,
                type: subject.type,
                title: subject.title,
                repository: repository.full_name,
                number: number,
                webURL: web,
                updatedAt: updated_at
            )
        }
    }

    // MARK: GitHub CLI

    enum CLIError: Error {
        case missing, signedOut

        var status: Status {
            switch self {
            case .missing: return .missingCLI
            case .signedOut: return .signedOut
            }
        }
    }

    private static let cliCandidates = [
        "/opt/homebrew/bin/gh",
        "/usr/local/bin/gh",
        "/usr/bin/gh",
    ]

    /// Asks the `gh` command line tool for its token, so the user signs in
    /// once with `gh auth login` and nothing is stored here.
    private static func readCLIToken() async -> Result<String, CLIError> {
        guard let path = cliCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return .failure(.missing)
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = ["auth", "token", "--hostname", "github.com"]
                let output = Pipe()
                process.standardOutput = output
                process.standardError = Pipe()
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: .failure(.missing))
                    return
                }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let token = String(decoding: data, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if process.terminationStatus == 0, !token.isEmpty {
                    continuation.resume(returning: .success(token))
                } else {
                    continuation.resume(returning: .failure(.signedOut))
                }
            }
        }
    }

    // MARK: GitHub API

    enum GitHubAPIError: LocalizedError {
        case unauthorized
        case badResponse(Int)
        case message(String)

        var errorDescription: String? {
            switch self {
            case .unauthorized: return String(localized: "GitHub sign-in expired.")
            case .badResponse(let code): return String(localized: "GitHub returned an error (\(code)).")
            case .message(let text): return text
            }
        }
    }

    struct GitHubQueryResult {
        let login: String
        let pullRequests: [GitHubPullRequest]
    }

    /// Open pull requests, and recently updated merged or closed ones so a
    /// pull request that leaves the open list can be told apart.
    private static let graphQL = """
    query {
      viewer {
        login
        pullRequests(first: 40, orderBy: {field: UPDATED_AT, direction: DESC}) {
          nodes {
            id number title url isDraft state createdAt updatedAt reviewDecision
            repository { nameWithOwner }
            comments(last: 1) { totalCount nodes { author { login } } }
            reviews(last: 1) { totalCount nodes { author { login } state } }
            commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
          }
        }
      }
    }
    """

    private static func query(token: String) async throws -> GitHubQueryResult {
        var request = URLRequest(url: URL(string: "https://api.github.com/graphql")!)
        request.httpMethod = "POST"
        request.setValue("bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("NotchIsland", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": graphQL])

        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw GitHubAPIError.unauthorized }
        guard (200..<300).contains(code) else { throw GitHubAPIError.badResponse(code) }

        let payload = try JSONDecoder.github.decode(GraphQLResponse.self, from: data)
        if let message = payload.errors?.first?.message { throw GitHubAPIError.message(message) }
        guard let viewer = payload.data?.viewer else { throw GitHubAPIError.badResponse(code) }

        let pullRequests = viewer.pullRequests.nodes.compactMap { node -> GitHubPullRequest? in
            guard let url = URL(string: node.url) else { return nil }
            let checks: GitHubPullRequest.Checks
            switch node.commits.nodes.first?.commit.statusCheckRollup?.state {
            case "SUCCESS": checks = .success
            case "FAILURE", "ERROR": checks = .failure
            case "PENDING", "EXPECTED": checks = .pending
            default: checks = .none
            }
            let review: GitHubPullRequest.Review
            switch node.reviewDecision {
            case "APPROVED": review = .approved
            case "CHANGES_REQUESTED": review = .changesRequested
            case "REVIEW_REQUIRED": review = .reviewRequired
            default: review = .none
            }
            let state: GitHubPullRequest.State
            switch node.state {
            case "MERGED": state = .merged
            case "CLOSED": state = .closed
            default: state = .open
            }
            return GitHubPullRequest(
                id: node.id,
                number: node.number,
                title: node.title,
                url: url,
                repository: node.repository.nameWithOwner,
                isDraft: node.isDraft,
                state: state,
                updatedAt: node.updatedAt,
                checks: checks,
                review: review,
                commentCount: node.comments.totalCount,
                reviewCount: node.reviews.totalCount,
                lastCommentAuthor: node.comments.nodes.first?.author?.login,
                lastReviewAuthor: node.reviews.nodes.first?.author?.login,
                lastReviewState: node.reviews.nodes.first?.state,
                createdAt: node.createdAt
            )
        }
        return GitHubQueryResult(login: viewer.login, pullRequests: pullRequests)
    }

    private struct GraphQLResponse: Decodable {
        struct DataField: Decodable { let viewer: Viewer }
        struct Viewer: Decodable {
            let login: String
            let pullRequests: Connection
        }
        struct Connection: Decodable { let nodes: [Node] }
        struct Node: Decodable {
            let id: String
            let number: Int
            let createdAt: Date?
            let title: String
            let url: String
            let isDraft: Bool
            let state: String
            let updatedAt: Date
            let reviewDecision: String?
            let repository: Repository
            let comments: Counted<Comment>
            let reviews: Counted<Review>
            let commits: Commits
        }
        struct Repository: Decodable { let nameWithOwner: String }
        struct Counted<T: Decodable>: Decodable {
            let totalCount: Int
            let nodes: [T]
        }
        struct Author: Decodable { let login: String }
        struct Comment: Decodable { let author: Author? }
        struct Review: Decodable {
            let author: Author?
            let state: String
        }
        struct Commits: Decodable { let nodes: [CommitNode] }
        struct CommitNode: Decodable { let commit: Commit }
        struct Commit: Decodable { let statusCheckRollup: Rollup? }
        struct Rollup: Decodable { let state: String }
        struct ErrorField: Decodable { let message: String }

        let data: DataField?
        let errors: [ErrorField]?
    }

}

private extension JSONDecoder {
    static let github: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
