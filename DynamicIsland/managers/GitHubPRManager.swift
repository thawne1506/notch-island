//
//  GitHubPRManager.swift
//  DynamicIsland
//
//  The signed-in GitHub user's pull requests for the Home tab's GitHub page,
//  with a badge beside the closed notch when one of them has news.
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
}

/// Something that happened to a pull request since the last look.
struct GitHubPREvent: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        case review, comment, checksPassed, checksFailed, merged, closed
    }

    var id: String { "\(pullRequestID)-\(kind.rawValue)" }
    let pullRequestID: String
    let kind: Kind
    /// A short line for the row, e.g. "Approved by octocat".
    let summary: String
    let date: Date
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
    /// Merged or closed pull requests that still have unseen news.
    @Published private(set) var recentlyFinished: [GitHubPullRequest] = []
    @Published private(set) var status: Status = .idle
    @Published private(set) var login: String?
    /// News not seen yet. The badge beside the closed notch counts the
    /// pull requests these belong to; opening the GitHub page clears them.
    @Published private(set) var unreadEvents: [GitHubPREvent] = [] {
        didSet { persistUnread() }
    }
    /// Pull requests whose news was on screen when the page opened: their
    /// rows keep a dot until the page is left.
    @Published private(set) var highlightedIDs: Set<String> = []
    @Published private(set) var lastUpdated: Date?

    var unreadPullRequestCount: Int {
        Set(unreadEvents.map(\.pullRequestID)).count
    }

    /// The newest news for a pull request, unread or just seen.
    func latestEvent(for id: String) -> GitHubPREvent? {
        (unreadEvents + seenEvents)
            .filter { $0.pullRequestID == id }
            .max { $0.date < $1.date }
    }

    private var seenEvents: [GitHubPREvent] = []
    private var token: String?
    private var timer: Timer?
    private var isPageVisible = false
    private var isFetching = false
    private var enabledObserver: Defaults.Observation?

    private static let pollInterval: TimeInterval = 60
    private static let snapshotKey = "githubPRSnapshot"
    private static let unreadKey = "githubPRUnread"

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
                return
            }
        }
        guard let token else { return }

        do {
            let result = try await Self.query(token: token)
            apply(result)
            status = .ready
            lastUpdated = Date()
        } catch GitHubAPIError.unauthorized {
            // Signed out or the token was refreshed: ask gh again next time.
            self.token = nil
            status = .signedOut
        } catch {
            if pullRequests.isEmpty { status = .failed(error.localizedDescription) }
        }
    }

    // MARK: News

    /// Compares the new list with the last one and records what changed.
    private func apply(_ result: GitHubQueryResult) {
        login = result.login
        let previous = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.id, $0) })
        let isFirstLoad = snapshot.isEmpty && !hasLoadedOnce
        var events: [GitHubPREvent] = []

        for pr in result.pullRequests {
            guard !isFirstLoad, let old = previous[pr.id] else { continue }
            events += Self.events(from: old, to: pr, viewer: result.login)
        }

        let open = result.pullRequests.filter { $0.state == .open }
        snapshot = open
        hasLoadedOnce = true
        UserDefaults.standard.set(true, forKey: Self.loadedKey)

        pullRequests = open.sorted { $0.updatedAt > $1.updatedAt }

        if !events.isEmpty {
            if isPageVisible {
                seenEvents.append(contentsOf: events)
                highlightedIDs.formUnion(events.map(\.pullRequestID))
            } else {
                // A newer event of the same kind replaces the older one.
                let newIDs = Set(events.map(\.id))
                unreadEvents = unreadEvents.filter { !newIDs.contains($0.id) } + events
            }
        }

        let finishedIDs = Set((unreadEvents + seenEvents).map(\.pullRequestID))
        recentlyFinished = result.pullRequests
            .filter { $0.state != .open && finishedIDs.contains($0.id) }
            .sorted { $0.updatedAt > $1.updatedAt }
        // Unread news about pull requests no longer listed is dropped.
        let known = Set(result.pullRequests.map(\.id))
        let kept = unreadEvents.filter { known.contains($0.pullRequestID) }
        if kept.count != unreadEvents.count { unreadEvents = kept }
    }

    private static func events(
        from old: GitHubPullRequest,
        to new: GitHubPullRequest,
        viewer: String
    ) -> [GitHubPREvent] {
        var events: [GitHubPREvent] = []
        let now = Date()

        if new.state != .open {
            let kind: GitHubPREvent.Kind = new.state == .merged ? .merged : .closed
            let summary = new.state == .merged
                ? String(localized: "Merged")
                : String(localized: "Closed")
            return [GitHubPREvent(pullRequestID: new.id, kind: kind, summary: summary, date: now)]
        }

        if new.reviewCount > old.reviewCount,
           let author = new.lastReviewAuthor, author != viewer {
            let summary: String
            switch new.lastReviewState {
            case "APPROVED": summary = String(localized: "Approved by \(author)")
            case "CHANGES_REQUESTED": summary = String(localized: "Changes requested by \(author)")
            default: summary = String(localized: "Reviewed by \(author)")
            }
            events.append(GitHubPREvent(pullRequestID: new.id, kind: .review, summary: summary, date: now))
        }

        if new.commentCount > old.commentCount,
           let author = new.lastCommentAuthor, author != viewer {
            events.append(GitHubPREvent(
                pullRequestID: new.id,
                kind: .comment,
                summary: String(localized: "New comment from \(author)"),
                date: now
            ))
        }

        if old.checks == .pending || old.checks == .none {
            if new.checks == .success {
                events.append(GitHubPREvent(pullRequestID: new.id, kind: .checksPassed, summary: String(localized: "Checks passed"), date: now))
            } else if new.checks == .failure {
                events.append(GitHubPREvent(pullRequestID: new.id, kind: .checksFailed, summary: String(localized: "Checks failed"), date: now))
            }
        }
        return events
    }

    /// The GitHub page came on or left the screen. Arriving marks every
    /// piece of news as seen; their rows stay marked until the page is left.
    func setPageVisible(_ visible: Bool) {
        guard visible != isPageVisible else { return }
        isPageVisible = visible
        if visible {
            highlightedIDs = Set(unreadEvents.map(\.pullRequestID))
            seenEvents.append(contentsOf: unreadEvents)
            unreadEvents = []
            if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 15 { return }
            refresh()
        } else {
            highlightedIDs = []
            seenEvents = []
            recentlyFinished = []
        }
    }

    // MARK: Persistence

    /// The last open pull requests, to tell what changed across relaunches.
    private var snapshot: [GitHubPullRequest] = [] {
        didSet {
            if let data = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(data, forKey: Self.snapshotKey)
            }
        }
    }
    private var hasLoadedOnce = false
    private static let loadedKey = "githubPRLoadedOnce"

    private func loadPersisted() {
        let defaults = UserDefaults.standard
        hasLoadedOnce = defaults.bool(forKey: Self.loadedKey)
        if let data = defaults.data(forKey: Self.snapshotKey),
           let saved = try? JSONDecoder().decode([GitHubPullRequest].self, from: data) {
            snapshot = saved
            pullRequests = saved.sorted { $0.updatedAt > $1.updatedAt }
        }
        if let data = defaults.data(forKey: Self.unreadKey),
           let saved = try? JSONDecoder().decode([GitHubPREvent].self, from: data) {
            unreadEvents = saved
        }
    }

    private func persistUnread() {
        if let data = try? JSONEncoder().encode(unreadEvents) {
            UserDefaults.standard.set(data, forKey: Self.unreadKey)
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
            id number title url isDraft state updatedAt reviewDecision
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
                lastReviewState: node.reviews.nodes.first?.state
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
