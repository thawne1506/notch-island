//
//  ClickUpTaskManager.swift
//  DynamicIsland
//
//  The ClickUp tasks assigned to the user, for the Home tab's ClickUp page,
//  read with a personal API token kept in the Keychain.
//

import AppKit
import Combine
import Defaults
import Foundation
import Security

/// One open task assigned to the user, as the ClickUp page shows it.
struct ClickUpTask: Codable, Equatable, Identifiable {
    enum Priority: Int, Codable, Comparable {
        case urgent = 1, high, normal, low

        static func < (lhs: Priority, rhs: Priority) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let id: String
    let name: String
    let url: URL
    /// The status as ClickUp names it ("in progress"), and its colour.
    let status: String
    let statusColor: String
    /// ClickUp's kind of status: open, custom, done or closed.
    let statusType: String
    let spaceID: String
    let spaceName: String
    let listName: String
    /// Optional: lists saved before it was kept have none.
    let listID: String?
    let dueDate: Date?
    let priority: Priority?
    let updatedAt: Date
    /// Who created the task, to tell tasks others assigned from the user's own.
    var creatorID: Int? = nil
    var creatorName: String? = nil
    /// Optional: tasks saved before it was kept have none.
    var createdAt: Date? = nil

    /// The key the status filter keeps: ClickUp matches statuses by name,
    /// whatever their case.
    var statusKey: String { status.lowercased() }
}

/// A status of a list, for the status filter.
struct ClickUpStatus: Equatable, Identifiable {
    let name: String
    let color: String
    /// ClickUp's kind of status: open, custom, done or closed.
    var type: String = "custom"
    /// Its place in the list's workflow.
    var order: Int = 0
    var id: String { name.lowercased() }
}

/// A task's comments, as last read: fetched again only when the task changes.
struct ClickUpCommentInfo: Codable, Equatable {
    /// The task's `updatedAt` when these were read.
    let taskUpdatedAt: Date
    /// Comments plus their replies.
    let count: Int
    /// The newest comment by someone other than the user.
    let latestOtherAuthor: String?
    let latestOtherDate: Date?
}

/// A task's status or due date changing between two reads. ClickUp doesn't
/// say who changed it, so the user's own changes count too.
struct ClickUpFieldChange: Codable, Equatable {
    /// When the task was updated, as ClickUp gives it.
    let date: Date
    /// The new status, if it changed.
    var status: String?
    /// Whether the due date changed, and to what: nil when it was removed.
    var dueChanged = false
    var due: Date?
}

/// Something that happened on one of the user's tasks.
struct ClickUpNews: Equatable {
    enum Kind: Equatable {
        case comment(author: String)
        case assigned(by: String?)
        case changed(ClickUpFieldChange)
    }

    let taskID: String
    let kind: Kind
    let date: Date

    var summary: String {
        switch kind {
        case .comment(let author): return String(localized: "New comment from \(author)")
        case .assigned(let by?): return String(localized: "Assigned by \(by)")
        case .assigned(nil): return String(localized: "Newly assigned to you")
        case .changed(let change):
            var parts: [String] = []
            if let status = change.status { parts.append(String(localized: "Status → \(status)")) }
            if change.dueChanged {
                if let due = change.due {
                    parts.append(String(localized: "Due → \(due.formatted(.dateTime.day().month(.abbreviated)))"))
                } else {
                    parts.append(String(localized: "Due date removed"))
                }
            }
            return parts.joined(separator: ", ")
        }
    }
}

@MainActor
final class ClickUpTaskManager: ObservableObject {
    static let shared = ClickUpTaskManager()

    enum Status: Equatable {
        case idle
        case loading
        case ready
        /// No token in the Keychain yet.
        case noToken
        /// ClickUp turned the token down.
        case unauthorized
        case failed(String)
    }

    /// Open tasks assigned to the user, soonest due first.
    @Published private(set) var tasks: [ClickUpTask] = []
    /// Every status each list with a task of the user's has, by list id,
    /// whether or not a task is in it: the status filter offers them all.
    @Published private(set) var listStatuses: [String: [ClickUpStatus]] = [:]
    @Published private(set) var status: Status = .idle
    @Published private(set) var lastUpdated: Date?
    /// Time the user tracked on each task, all time, by task id.
    @Published private(set) var trackedTime: [String: TimeInterval] = [:]
    /// Comments on each task, by task id.
    @Published private(set) var comments: [String: ClickUpCommentInfo] = [:] {
        didSet { persist(comments, Self.commentsKey) }
    }
    /// When each task was first seen here, by id: a task that turns up
    /// later, created by someone else, was assigned to the user since.
    @Published private var firstSeen: [String: Date] = [:] {
        didSet { persist(firstSeen, Self.firstSeenKey) }
    }
    /// Up to when each task's news has been seen on the page, by task id.
    @Published private var seenUntil: [String: Date] = [:] {
        didSet { persist(seenUntil, Self.seenKey) }
    }
    /// The latest status or due date change on each task, by task id.
    @Published private var changes: [String: ClickUpFieldChange] = [:] {
        didSet { persist(changes, Self.changesKey) }
    }
    /// Tasks with news when the page opened, or that got news while it was
    /// open: their rows keep a dot until the page is left.
    @Published private(set) var highlightedIDs: Set<String> = []
    /// The user's ClickUp id, to leave their own doings out of the news.
    private var userID: Int?
    private var isPageVisible = false

    private var timer: Timer?
    private var isFetching = false
    private var enabledObserver: Defaults.Observation?

    private static let pollInterval: TimeInterval = 120
    /// While the page is off screen only the badge needs the tasks: poll
    /// less often then.
    private static let hiddenPollInterval: TimeInterval = 300
    /// Tracked hours and list statuses change rarely; between these, a poll
    /// only fetches them when the tasks themselves changed.
    private static let trackedTimeMaxAge: TimeInterval = 15 * 60
    private static let statusesMaxAge: TimeInterval = 30 * 60
    private var lastTrackedTimeFetch: Date?
    private var lastStatusesFetch: Date?
    private var statusListIDs: Set<String> = []
    private static let snapshotKey = "clickupTaskSnapshot"
    private static let commentsKey = "clickupTaskComments"
    private static let firstSeenKey = "clickupTaskFirstSeen"
    private static let seenKey = "clickupTaskNewsSeen"
    private static let baselineKey = "clickupNewsBaseline"
    private static let changesKey = "clickupTaskChanges"

    /// Nothing before this is news: the first time tasks were loaded here.
    private let newsBaseline: Date = {
        if let saved = UserDefaults.standard.object(forKey: ClickUpTaskManager.baselineKey) as? Date { return saved }
        let now = Date()
        UserDefaults.standard.set(now, forKey: ClickUpTaskManager.baselineKey)
        return now
    }()

    private init() {
        loadSnapshot()
        enabledObserver = Defaults.observe(.showClickUpHomePage, options: []) { [weak self] change in
            Task { @MainActor in self?.setEnabled(change.newValue) }
        }
        setEnabled(Defaults[.showClickUpHomePage])
    }

    // MARK: Polling

    private func setEnabled(_ enabled: Bool) {
        timer?.invalidate()
        timer = nil
        guard enabled else { return }
        refresh()
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The timer's tick: every 2 minutes while the page shows, every 5 while not.
    private func poll() {
        if !isPageVisible, let lastUpdated,
           Date().timeIntervalSince(lastUpdated) < Self.hiddenPollInterval - 10 {
            return
        }
        refresh(isPoll: true)
    }

    /// Fetches everything now: the refresh button, sign-in, the page opening.
    func refresh() {
        refresh(isPoll: false)
    }

    /// Whether something last fetched at `last` is due again.
    static func isDue(_ last: Date?, maxAge: TimeInterval, now: Date = Date()) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= maxAge
    }

    private func refresh(isPoll: Bool) {
        guard Defaults[.showClickUpHomePage], !isFetching else { return }
        guard let token = ClickUpTokenStore.read() else {
            status = .noToken
            clear()
            return
        }
        isFetching = true
        if tasks.isEmpty, status != .ready { status = .loading }
        Task {
            defer { isFetching = false }
            do {
                let api = ClickUpAPI(token: token)
                let (me, teams, fetched) = try await api.assignedTasks()
                userID = me
                let now = Date()
                let listIDs = Set(fetched.compactMap(\.listID))
                let tasksChanged = Dictionary(tasks.map { ($0.id, $0.updatedAt) }, uniquingKeysWith: { a, _ in a })
                    != Dictionary(fetched.map { ($0.id, $0.updatedAt) }, uniquingKeysWith: { a, _ in a })
                let fetchesStatuses = !isPoll || listIDs != statusListIDs
                    || Self.isDue(lastStatusesFetch, maxAge: Self.statusesMaxAge, now: now)
                // A running timer adds hours without touching the task, so
                // the page in view always gets fresh ones.
                let fetchesTrackedTime = !isPoll || isPageVisible || tasksChanged
                    || Self.isDue(lastTrackedTimeFetch, maxAge: Self.trackedTimeMaxAge, now: now)
                recordChanges(from: tasks, to: fetched)
                tasks = Self.sorted(fetched)
                snapshot = tasks
                recordFirstSeen(fetched)
                let known = comments
                async let statuses: [String: [ClickUpStatus]]? = fetchesStatuses
                    ? api.statuses(ofLists: listIDs) : nil
                async let tracked: [String: TimeInterval]?? = fetchesTrackedTime
                    ? api.trackedTime(by: me, teams: teams) : nil
                // Only tasks that changed since their comments were read.
                async let updatedComments = api.comments(
                    for: fetched.filter { known[$0.id]?.taskUpdatedAt != $0.updatedAt },
                    excluding: me
                )
                if let statuses = await statuses {
                    listStatuses = statuses
                    statusListIDs = listIDs
                    lastStatusesFetch = now
                }
                if let attempt = await tracked, let tracked = attempt {
                    trackedTime = tracked
                    lastTrackedTimeFetch = now
                }
                let ids = Set(fetched.map(\.id))
                var merged = known.filter { ids.contains($0.key) }
                merged.merge(await updatedComments) { _, new in new }
                if merged != comments { comments = merged }
                if isPageVisible { markNewsSeen() }
                status = .ready
                lastUpdated = Date()
            } catch ClickUpAPI.Failure.unauthorized {
                status = .unauthorized
                clear()
            } catch {
                if tasks.isEmpty { status = .failed(error.localizedDescription) }
            }
        }
    }

    /// The ClickUp page came on or left the screen. Arriving marks every
    /// piece of news as seen; their rows stay marked until the page is left.
    func setPageVisible(_ visible: Bool) {
        guard visible != isPageVisible else { return }
        isPageVisible = visible
        highlightedIDs = []
        guard visible else { return }
        markNewsSeen()
        if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 30 { return }
        refresh()
    }

    // MARK: News

    /// What others did on the user's tasks that the page hasn't shown yet,
    /// newest first: comments, status and due date changes, and tasks newly
    /// assigned to them.
    var unseenNews: [ClickUpNews] {
        tasks.compactMap { news(for: $0) }
            .filter { $0.date > max(newsBaseline, seenUntil[$0.taskID] ?? .distantPast) }
            .sorted { $0.date > $1.date }
    }

    /// What the badge beside the closed notch counts: tasks with news.
    var unseenCount: Int { unseenNews.count }

    /// The latest news on a task, seen or not.
    func news(for task: ClickUpTask) -> ClickUpNews? {
        var latest: ClickUpNews?
        if let info = comments[task.id], let author = info.latestOtherAuthor, let date = info.latestOtherDate {
            latest = ClickUpNews(taskID: task.id, kind: .comment(author: author), date: date)
        }
        if let change = changes[task.id], change.date > (latest?.date ?? .distantPast) {
            latest = ClickUpNews(taskID: task.id, kind: .changed(change), date: change.date)
        }
        if let seen = firstSeen[task.id], seen > newsBaseline.addingTimeInterval(60),
           let creator = task.creatorID, creator != userID,
           seen > (latest?.date ?? .distantPast) {
            latest = ClickUpNews(taskID: task.id, kind: .assigned(by: task.creatorName), date: seen)
        }
        return latest
    }

    private func markNewsSeen() {
        let fresh = unseenNews
        guard !fresh.isEmpty else { return }
        highlightedIDs.formUnion(fresh.map(\.taskID))
        var seen = seenUntil
        for item in fresh { seen[item.taskID] = item.date }
        seenUntil = seen
    }

    /// Notes each task whose status or due date differs from the last read.
    /// A change not yet seen keeps the other field's earlier change with it.
    private func recordChanges(from old: [ClickUpTask], to new: [ClickUpTask]) {
        guard !old.isEmpty else { return }
        let previous = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = Set(new.map(\.id))
        var updated = changes.filter { ids.contains($0.key) }
        for task in new {
            guard let before = previous[task.id] else { continue }
            let statusChanged = before.statusKey != task.statusKey
            let dueChanged = before.dueDate != task.dueDate
            guard statusChanged || dueChanged else { continue }
            var change = ClickUpFieldChange(date: max(task.updatedAt, before.updatedAt))
            if let earlier = updated[task.id], earlier.date > (seenUntil[task.id] ?? .distantPast) {
                change.status = earlier.status
                change.dueChanged = earlier.dueChanged
                change.due = earlier.due
            }
            if statusChanged { change.status = task.status }
            if dueChanged {
                change.dueChanged = true
                change.due = task.dueDate
            }
            updated[task.id] = change
        }
        if updated != changes { changes = updated }
    }

    private func recordFirstSeen(_ fetched: [ClickUpTask]) {
        let ids = Set(fetched.map(\.id))
        var seen = firstSeen.filter { ids.contains($0.key) }
        let now = Date()
        for task in fetched where seen[task.id] == nil { seen[task.id] = now }
        if seen != firstSeen { firstSeen = seen }
    }

    /// A token was saved or removed in Settings.
    func tokenChanged() {
        clear()
        status = .idle
        refresh()
    }

    /// The sign-in window came back without a token.
    func signInFailed(_ message: String) {
        status = .failed(String(localized: "Sign-in failed: \(message)"))
    }

    /// Without a working token nothing here is current.
    private func clear() {
        tasks = []
        listStatuses = [:]
        trackedTime = [:]
        lastTrackedTimeFetch = nil
        lastStatusesFetch = nil
        statusListIDs = []
        highlightedIDs = []
        snapshot = []
        lastUpdated = nil
    }

    /// Overdue and soonest due first, then the rest by latest activity.
    private static func sorted(_ tasks: [ClickUpTask]) -> [ClickUpTask] {
        tasks.sorted { a, b in
            switch (a.dueDate, b.dueDate) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default:
                let pa = a.priority ?? .low, pb = b.priority ?? .low
                if pa != pb { return pa < pb }
                return a.updatedAt > b.updatedAt
            }
        }
    }

    // MARK: Persistence

    /// The last list, shown straight away at launch.
    private var snapshot: [ClickUpTask] = [] {
        didSet {
            if let data = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(data, forKey: Self.snapshotKey)
            }
        }
    }

    private func loadSnapshot() {
        comments = load(Self.commentsKey) ?? [:]
        firstSeen = load(Self.firstSeenKey) ?? [:]
        seenUntil = load(Self.seenKey) ?? [:]
        changes = load(Self.changesKey) ?? [:]
        guard let saved: [ClickUpTask] = load(Self.snapshotKey) else { return }
        snapshot = saved
        tasks = saved
    }

    private func persist<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func load<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

// MARK: - API

/// ClickUp's REST API, v2: who the token belongs to, their workspaces and
/// spaces, and the open tasks assigned to them in each workspace.
struct ClickUpAPI {
    enum Failure: LocalizedError {
        case unauthorized
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .unauthorized: return String(localized: "ClickUp didn't accept the token.")
            case .http(let code): return String(localized: "ClickUp answered with error \(code).")
            }
        }
    }

    let token: String
    private static let base = URL(string: "https://api.clickup.com/api/v2/")!
    /// ClickUp returns 100 tasks a page; this many pages is plenty.
    private static let maxPages = 10

    /// The user's id, their workspaces' ids, and their open tasks.
    func assignedTasks() async throws -> (userID: Int, teams: [String], tasks: [ClickUpTask]) {
        let user: UserResponse = try await get("user")
        let teams: TeamsResponse = try await get("team")
        var all: [ClickUpTask] = []
        for team in teams.teams {
            let spaces: SpacesResponse = try await get("team/\(team.id)/space", query: [URLQueryItem(name: "archived", value: "false")])
            let spaceNames = Dictionary(spaces.spaces.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            for page in 0..<Self.maxPages {
                let response: TasksResponse = try await get("team/\(team.id)/task", query: [
                    URLQueryItem(name: "assignees[]", value: String(user.user.id)),
                    URLQueryItem(name: "include_closed", value: "false"),
                    URLQueryItem(name: "subtasks", value: "true"),
                    URLQueryItem(name: "order_by", value: "updated"),
                    URLQueryItem(name: "page", value: String(page)),
                ])
                all += response.tasks.compactMap { $0.task(spaceNames: spaceNames) }
                if response.last_page ?? (response.tasks.count < 100) { break }
            }
        }
        // Statuses in ClickUp's "done" group (code review, deployed...) stay:
        // workspaces use that group for work still in flight. The status
        // filter hides what the user doesn't want.
        return (user.user.id, teams.teams.map(\.id), all.filter { $0.statusType != "closed" })
    }

    /// Time the user tracked, all time, summed by task id; a running timer
    /// counts up to now. Nil when ClickUp didn't answer.
    func trackedTime(by userID: Int, teams: [String]) async -> [String: TimeInterval]? {
        var totals: [String: TimeInterval] = [:]
        let now = Date()
        for team in teams {
            guard let response: TimeEntriesResponse = try? await get("team/\(team)/time_entries", query: [
                URLQueryItem(name: "assignee", value: String(userID)),
                URLQueryItem(name: "start_date", value: "0"),
                URLQueryItem(name: "end_date", value: String(Int64(now.timeIntervalSince1970 * 1000) + 60_000)),
            ]) else { return nil }
            for entry in response.data {
                guard let taskID = entry.task?.id, let ms = Double(entry.duration) else { continue }
                var seconds = ms / 1000
                if seconds < 0, let start = Double(entry.start) {
                    seconds = now.timeIntervalSince1970 - start / 1000
                }
                totals[taskID, default: 0] += max(0, seconds)
            }
        }
        return totals
    }

    /// Comments on these tasks, a few requests at a time. A task whose
    /// comments fail to load is left out.
    func comments(for tasks: [ClickUpTask], excluding userID: Int) async -> [String: ClickUpCommentInfo] {
        var result: [String: ClickUpCommentInfo] = [:]
        let batchSize = 6
        for start in stride(from: 0, to: tasks.count, by: batchSize) {
            let batch = tasks[start..<min(start + batchSize, tasks.count)]
            await withTaskGroup(of: (String, ClickUpCommentInfo)?.self) { group in
                for task in batch {
                    group.addTask { await commentInfo(for: task, excluding: userID).map { (task.id, $0) } }
                }
                for await entry in group {
                    if let (id, info) = entry { result[id] = info }
                }
            }
        }
        return result
    }

    /// ClickUp sends comments newest first, 25 at a time.
    private func commentInfo(for task: ClickUpTask, excluding userID: Int) async -> ClickUpCommentInfo? {
        var count = 0
        var latestOther: CommentsResponse.Comment?
        var query: [URLQueryItem] = []
        for _ in 0..<8 {
            guard let page: CommentsResponse = try? await get("task/\(task.id)/comment", query: query) else {
                return nil
            }
            count += page.comments.count + page.comments.reduce(0) { $0 + ($1.reply_count ?? 0) }
            if latestOther == nil {
                latestOther = page.comments.first { $0.user?.id != userID }
            }
            guard page.comments.count >= 25, let oldest = page.comments.last else { break }
            query = [URLQueryItem(name: "start", value: oldest.date), URLQueryItem(name: "start_id", value: oldest.id)]
        }
        return ClickUpCommentInfo(
            taskUpdatedAt: task.updatedAt,
            count: count,
            latestOtherAuthor: latestOther?.user?.username,
            latestOtherDate: latestOther.flatMap { Double($0.date) }.map { Date(timeIntervalSince1970: $0 / 1000) }
        )
    }

    /// Each list's statuses, open ones first in workflow order. Closed
    /// statuses are left out: closed tasks are never fetched. A list that
    /// fails to load is just missing from the result.
    func statuses(ofLists ids: Set<String>) async -> [String: [ClickUpStatus]] {
        await withTaskGroup(of: (String, [ClickUpStatus])?.self) { group in
            for id in ids {
                group.addTask {
                    guard let list: ListResponse = try? await get("list/\(id)") else { return nil }
                    let statuses = (list.statuses ?? [])
                        .filter { $0.type != "closed" }
                        .enumerated()
                        .map { index, status in
                            ClickUpStatus(
                                name: status.status,
                                color: status.color ?? "#87909e",
                                type: status.type ?? "custom",
                                order: status.orderindex ?? index
                            )
                        }
                    return (id, statuses)
                }
            }
            var result: [String: [ClickUpStatus]] = [:]
            for await entry in group {
                if let (id, statuses) = entry { result[id] = statuses }
            }
            return result
        }
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        var components = URLComponents(url: Self.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.setValue(token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 {
            // Personal tokens go bare; OAuth tokens are tried bare, then as Bearer.
            if !token.hasPrefix("pk_"), !token.hasPrefix("Bearer ") {
                return try await ClickUpAPI(token: "Bearer " + token).get(path, query: query)
            }
            throw Failure.unauthorized
        }
        guard (200..<300).contains(code) else { throw Failure.http(code) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: Payloads

    private struct UserResponse: Decodable {
        struct User: Decodable { let id: Int }
        let user: User
    }

    private struct TeamsResponse: Decodable {
        struct Team: Decodable { let id: String }
        let teams: [Team]
    }

    private struct SpacesResponse: Decodable {
        struct Space: Decodable { let id: String; let name: String }
        let spaces: [Space]
    }

    private struct TimeEntriesResponse: Decodable {
        struct Entry: Decodable {
            struct TaskRef: Decodable { let id: String }
            let task: TaskRef?
            let duration: String
            let start: String

            enum CodingKeys: String, CodingKey { case task, duration, start }

            /// An entry not on a task has no task object; don't let it fail the rest.
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                task = try? container.decode(TaskRef.self, forKey: .task)
                duration = (try? container.decode(String.self, forKey: .duration)) ?? "0"
                start = (try? container.decode(String.self, forKey: .start)) ?? "0"
            }
        }
        let data: [Entry]
    }

    private struct CommentsResponse: Decodable {
        struct Comment: Decodable {
            struct User: Decodable { let id: Int?; let username: String? }
            let id: String
            let user: User?
            let date: String
            let reply_count: Int?
        }
        let comments: [Comment]
    }

    private struct ListResponse: Decodable {
        struct Status: Decodable { let status: String; let color: String?; let type: String?; let orderindex: Int? }
        let statuses: [Status]?
    }

    struct TasksResponse: Decodable {
        let tasks: [RawTask]
        let last_page: Bool?
    }

    struct RawTask: Decodable {
        struct Status: Decodable { let status: String; let color: String?; let type: String? }
        struct Priority: Decodable { let id: String?; let priority: String? }
        struct Named: Decodable { let id: String?; let name: String? }
        struct Space: Decodable { let id: String }
        struct Creator: Decodable { let id: Int?; let username: String? }

        let id: String
        let creator: Creator?
        let name: String
        let url: String?
        let status: Status
        let priority: Priority?
        let due_date: String?
        let date_updated: String?
        let date_created: String?
        let list: Named?
        let space: Space?

        func task(spaceNames: [String: String]) -> ClickUpTask? {
            guard let link = URL(string: url ?? "https://app.clickup.com/t/\(id)") else { return nil }
            let spaceID = space?.id ?? ""
            return ClickUpTask(
                id: id,
                name: name,
                url: link,
                status: status.status,
                statusColor: status.color ?? "#87909e",
                statusType: status.type ?? "custom",
                spaceID: spaceID,
                spaceName: spaceNames[spaceID] ?? "",
                listName: list?.name ?? "",
                listID: list?.id,
                dueDate: Self.date(due_date),
                priority: Self.priority(priority),
                updatedAt: Self.date(date_updated) ?? .distantPast,
                creatorID: creator?.id,
                creatorName: creator?.username,
                createdAt: Self.date(date_created)
            )
        }

        /// ClickUp sends dates as Unix milliseconds in a string.
        private static func date(_ value: String?) -> Date? {
            guard let value, let ms = Double(value) else { return nil }
            return Date(timeIntervalSince1970: ms / 1000)
        }

        private static func priority(_ value: Priority?) -> ClickUpTask.Priority? {
            if let id = value?.id, let number = Int(id) { return ClickUpTask.Priority(rawValue: number) }
            switch value?.priority?.lowercased() {
            case "urgent": return .urgent
            case "high": return .high
            case "normal": return .normal
            case "low": return .low
            default: return nil
            }
        }
    }
}

// MARK: - Token

/// The user's ClickUp personal API token. Kept in the Keychain, never in Defaults.
enum ClickUpTokenStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.thawne1506.notchisland.clickup",
        kSecAttrAccount as String: "personal-token",
        kSecAttrSynchronizable as String: false,
    ]

    static var hasToken: Bool { read() != nil }

    /// What the Keychain held when last read or written. Read it once per
    /// launch: every Keychain read can ask the user for permission when the
    /// build's signature changed, and the page refreshes every two minutes.
    private static var cached: String??

    static func read() -> String? {
        if let cached { return cached }
        let value = readKeychain()
        cached = .some(value)
        return value
    }

    private static func readKeychain() -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else { return nil }
        return token
    }

    static func save(_ token: String) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let added = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
            guard added == errSecSuccess else { throw StoreError(status: added) }
        } else if status != errSecSuccess {
            throw StoreError(status: status)
        }
        cached = .some(token)
    }

    static func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StoreError(status: status) }
        cached = .some(nil)
    }

    private struct StoreError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { String(localized: "Couldn't store the ClickUp token (Keychain status \(status)).") }
    }
}
