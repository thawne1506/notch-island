//
//  NotchClickUpPage.swift
//  DynamicIsland
//
//  The Home tab's ClickUp page: open tasks assigned to the user, filtered by
//  space and status, in the style of a native macOS list.
//

import AppKit
import Defaults
import SwiftUI

/// Secondary text on the notch's black, which stays dark whatever the
/// system appearance: `.secondary` would follow Light mode and vanish.
private let notchSecondaryText = Color.white.opacity(0.6)

struct NotchClickUpPage: View {
    @ObservedObject private var clickup = ClickUpTaskManager.shared
    @EnvironmentObject private var vm: DynamicIslandViewModel
    /// The space in view, by id; empty for all of them.
    @Default(.clickupSpaceFilter) private var spaceFilter
    /// The list in view within that space, by id; empty for all of them.
    @Default(.clickupListFilter) private var listFilter
    /// The statuses in view, lowercased; empty for all of them.
    @Default(.clickupStatusFilter) private var statusFilter
    @Default(.clickupDefaultSort) private var defaultSortKey
    @Default(.clickupDefaultSortAscending) private var defaultSortAscending
    @ObservedObject private var sortSession = NotchSortSession.shared
    @State private var pageIndex = 0
    /// The header's width: below `compactHeaderWidth` the task count goes
    /// and the pager shortens, once the filters are down to their icons.
    @State private var headerWidth: CGFloat = 0
    private static let compactHeaderWidth: CGFloat = 360
    private var isHeaderCompact: Bool { headerWidth > 0 && headerWidth < Self.compactHeaderWidth }
    @State private var menuToken = UUID()
    @State private var isSpacePickerPresented = false
    @State private var isStatusPickerPresented = false
    @State private var isListPickerPresented = false
    @State private var isSortPickerPresented = false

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
        .onChange(of: spaceFilter) { _, _ in pageIndex = 0 }
        .onChange(of: listFilter) { _, _ in pageIndex = 0 }
        .onChange(of: statusFilter) { _, _ in pageIndex = 0 }
        .onChange(of: sort) { _, _ in pageIndex = 0 }
        .onChange(of: rows.count) { _, _ in pageIndex = min(pageIndex, pageCount - 1) }
        .onChange(of: isSpacePickerPresented || isListPickerPresented || isStatusPickerPresented || isSortPickerPresented) { _, presented in
            // Keeps the notch open while a picker is up, like the other popovers.
            vm.setMediaOutputPopoverActive(presented, token: menuToken)
        }
        .onDisappear {
            vm.setMediaOutputPopoverActive(false, token: menuToken)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 6) {
            Image("ClickUp")
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 15, height: 15)

            if isConnected {
                HStack(spacing: 5) {
                    spacePicker
                    listPicker
                    statusPicker
                }
                .padding(.leading, 2)

                if !rows.isEmpty && !isHeaderCompact {
                    Text("\(rows.count)")
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(notchSecondaryText)
                        .padding(.leading, 2)
                        .fixedSize()
                }

                Spacer(minLength: 8)

                if pageCount > 1 {
                    pager
                        .fixedSize()
                }
            } else {
                Text(verbatim: "ClickUp")
                    .font(.system(size: 15, weight: .semibold))

                Spacer(minLength: 8)
            }

            if isConnected {
                sortButton
            }

            Button {
                clickup.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(notchSecondaryText)
                    .rotationEffect(.degrees(clickup.status == .loading ? 360 : 0))
                    .animation(
                        clickup.status == .loading
                            ? .linear(duration: 1).repeatForever(autoreverses: false)
                            : .default,
                        value: clickup.status == .loading
                    )
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Refresh")
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headerWidth = $0 }
    }

    /// One filter, drawn like a small pop-up button: what it shows, then a
    /// chevron. Tinted while it narrows the list.
    private func filterChip<Leading: View>(
        title: String,
        isActive: Bool,
        help: String,
        action: @escaping () -> Void,
        @ViewBuilder leading: () -> Leading
    ) -> some View {
        let chevron = Image(systemName: "chevron.down")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(notchSecondaryText)
        return Button(action: action) {
            // On a notch too narrow for every title, the chip keeps just its
            // icon; the tooltip still names what it filters.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    leading()
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 130, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                    chevron
                }
                HStack(spacing: 4) {
                    leading()
                    chevron
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.1))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(help): \(title)")
    }

    private static let sortPage = "clickup"

    private var defaultSort: NotchSort {
        NotchSort(key: defaultSortKey, ascending: defaultSortAscending)
    }

    /// The order in view: the saved default until it is changed here.
    private var sort: NotchSort {
        sortSession.sort(for: Self.sortPage, default: defaultSort)
    }

    /// Orders the tasks by deadline, creation, last update or priority,
    /// either way round.
    private var sortButton: some View {
        NotchSortButton(
            options: ClickUpSortOrder.allCases.map { ($0.rawValue, $0.title) },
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

    private var spacePicker: some View {
        filterChip(
            title: spaceTitle,
            isActive: !currentSpace.isEmpty,
            help: String(localized: "Space"),
            action: { isSpacePickerPresented.toggle() }
        ) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 10, weight: .semibold))
        }
        .popover(isPresented: $isSpacePickerPresented, arrowEdge: .bottom) {
            ClickUpOptionPicker(
                title: String(localized: "Space"),
                allTitle: String(localized: "All Spaces"),
                total: clickup.tasks.count,
                sections: [ClickUpOptionPicker.Section(
                    title: nil,
                    options: spaces.map { .init(id: $0.id, name: $0.name, count: count(inSpace: $0.id), color: nil) }
                )],
                selection: currentSpace
            ) { choice in
                if choice != currentSpace { listFilter = "" }
                spaceFilter = choice
                isSpacePickerPresented = false
            }
        }
    }

    private var listPicker: some View {
        filterChip(
            title: listTitle,
            isActive: !currentList.isEmpty,
            help: String(localized: "List"),
            action: { isListPickerPresented.toggle() }
        ) {
            Image(systemName: "list.bullet")
                .font(.system(size: 10, weight: .semibold))
        }
        .popover(isPresented: $isListPickerPresented, arrowEdge: .bottom) {
            ClickUpOptionPicker(
                title: String(localized: "List"),
                allTitle: String(localized: "All Lists"),
                total: tasksInScope(list: "").count,
                // One section per space; just the picked space's lists when one is picked.
                sections: spaces
                    .filter { currentSpace.isEmpty || $0.id == currentSpace }
                    .map { space in
                        ClickUpOptionPicker.Section(
                            title: currentSpace.isEmpty ? space.name : nil,
                            options: lists(inSpace: space.id).map {
                                .init(id: space.id + "/" + $0.id, name: $0.name, count: $0.count, color: nil)
                            }
                        )
                    },
                selection: currentList.isEmpty ? "" : currentSpace + "/" + currentList
            ) { choice in
                let parts = choice.split(separator: "/", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    spaceFilter = parts[0]
                    listFilter = parts[1]
                } else {
                    listFilter = ""
                }
                isListPickerPresented = false
            }
        }
    }

    /// The statuses in view: their colour dots, or "All Statuses".
    private var statusPicker: some View {
        let shown = shownStatuses
        let title: String = {
            switch shown.count {
            case 0: return String(localized: "All Statuses")
            case 1: return shown[0].name.capitalized
            default: return String(localized: "\(shown.count) Statuses")
            }
        }()
        return filterChip(
            title: title,
            isActive: !shown.isEmpty,
            help: String(localized: "Status"),
            action: { isStatusPickerPresented.toggle() }
        ) {
            if shown.isEmpty {
                Image(systemName: "circle.dashed")
                    .font(.system(size: 10, weight: .semibold))
            } else {
                HStack(spacing: -3) {
                    ForEach(shown.prefix(4)) { status in
                        Circle()
                            .fill(Color(clickUpHex: status.color))
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.black, lineWidth: 1))
                    }
                }
            }
        }
        .popover(isPresented: $isStatusPickerPresented, arrowEdge: .bottom) {
            ClickUpStatusPicker(
                statuses: statuses.map { ($0, count(inStatus: $0.id)) },
                total: tasksInSpace.count,
                selection: Set(statusFilter)
            ) { selection in
                statusFilter = selection.sorted()
            }
        }
    }

    /// "‹ 1 of 3 ›", like Preview's page controls.
    private var pager: some View {
        HStack(spacing: 2) {
            pagerButton(symbol: "chevron.left", enabled: pageIndex > 0) {
                pageIndex -= 1
            }
            Text(isHeaderCompact ? "\(pageIndex + 1)/\(pageCount)" : String(localized: "\(pageIndex + 1) of \(pageCount)"))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(notchSecondaryText)
                .lineLimit(1)
                .frame(minWidth: isHeaderCompact ? 24 : 38)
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

    /// False without a working token: the list and its controls would only
    /// show stale data.
    private var isConnected: Bool {
        clickup.status != .noToken && clickup.status != .unauthorized
    }

    // MARK: Filtering

    private var listTitle: String {
        guard !currentList.isEmpty,
              let name = clickup.tasks.first(where: { $0.listID == currentList })?.listName else {
            return String(localized: "All Lists")
        }
        return name
    }

    private var spaceTitle: String {
        if currentSpace.isEmpty { return String(localized: "All Spaces") }
        return spaces.first { $0.id == currentSpace }?.name ?? String(localized: "All Spaces")
    }

    /// The picked space, if it still has tasks; empty otherwise.
    private var currentSpace: String {
        spaces.contains(where: { $0.id == spaceFilter }) ? spaceFilter : ""
    }

    /// The picked list, if it still has tasks in the picked space.
    private var currentList: String {
        guard !currentSpace.isEmpty, !listFilter.isEmpty,
              clickup.tasks.contains(where: { $0.spaceID == currentSpace && $0.listID == listFilter }) else { return "" }
        return listFilter
    }

    /// Lists in a space that hold a task assigned to the user, by name.
    private func lists(inSpace id: String) -> [(id: String, name: String, count: Int)] {
        var counts: [String: (name: String, count: Int)] = [:]
        for task in clickup.tasks where task.spaceID == id {
            guard let listID = task.listID else { continue }
            counts[listID, default: (task.listName, 0)].count += 1
        }
        return counts
            .map { (id: $0.key, name: $0.value.name, count: $0.value.count) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Every space with a task assigned to the user, for the menu.
    private var spaces: [(id: String, name: String)] {
        var seen: [String: String] = [:]
        for task in clickup.tasks where seen[task.spaceID] == nil {
            seen[task.spaceID] = task.spaceName.isEmpty ? String(localized: "Other") : task.spaceName
        }
        return seen.map { (id: $0.key, name: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func count(inSpace id: String) -> Int {
        clickup.tasks.filter { $0.spaceID == id }.count
    }

    /// Tasks in the picked space, before the status filter.
    private var tasksInSpace: [ClickUpTask] {
        tasksInScope(list: currentList)
    }

    /// Tasks in the picked space, and in `list` when it is not empty.
    private func tasksInScope(list: String) -> [ClickUpTask] {
        guard !currentSpace.isEmpty else { return clickup.tasks }
        return clickup.tasks.filter { $0.spaceID == currentSpace && (list.isEmpty || $0.listID == list) }
    }

    /// Every status of the lists in view, in ClickUp's order of work, even
    /// those no task is in: from each list's own statuses, merged by name.
    private var statuses: [ClickUpStatus] {
        let listIDs = Set(tasksInSpace.compactMap(\.listID))
        var merged: [String: ClickUpStatus] = [:]
        for id in listIDs.sorted() {
            for status in clickup.listStatuses[id] ?? [] where merged[status.id] == nil {
                merged[status.id] = status
            }
        }
        // Statuses of tasks whose list didn't load still get a row.
        for task in tasksInSpace where merged[task.statusKey] == nil {
            merged[task.statusKey] = ClickUpStatus(
                name: task.status, color: task.statusColor, type: task.statusType, order: Int.max
            )
        }
        return merged.values.sorted { a, b in
            let ra = Self.statusRank(a.type), rb = Self.statusRank(b.type)
            if ra != rb { return ra < rb }
            if a.order != b.order { return a.order < b.order }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private static func statusRank(_ type: String) -> Int {
        switch type {
        case "open": return 0
        case "custom": return 1
        default: return 2
        }
    }

    private func count(inStatus key: String) -> Int {
        tasksInSpace.filter { $0.statusKey == key }.count
    }

    /// Picked statuses that tasks in this space are in.
    private var shownStatuses: [ClickUpStatus] {
        statuses.filter { statusFilter.contains($0.id) }
    }

    private var rows: [ClickUpTask] {
        let inSpace = tasksInSpace
        // A picked status no task is in any more would empty the list: ignore it.
        let shown: [ClickUpTask]
        if shownStatuses.isEmpty {
            shown = inSpace
        } else {
            let keys = Set(statusFilter)
            shown = inSpace.filter { keys.contains($0.statusKey) }
        }
        return (ClickUpSortOrder(rawValue: sort.key) ?? .due).sorted(shown, ascending: sort.ascending)
    }

    private var pageCount: Int {
        max(1, (rows.count + Self.pageSize - 1) / Self.pageSize)
    }

    private var pageRows: [ClickUpTask] {
        let start = min(pageIndex, pageCount - 1) * Self.pageSize
        return Array(rows.dropFirst(start).prefix(Self.pageSize))
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch clickup.status {
        case .noToken:
            placeholder(
                symbol: "person.crop.circle",
                title: String(localized: "Not signed in to ClickUp"),
                detail: String(localized: "Sign in to see the tasks assigned to you."),
                showsSignIn: true
            )
        case .unauthorized:
            placeholder(
                symbol: "person.crop.circle.badge.exclamationmark",
                title: String(localized: "ClickUp sign-in expired"),
                detail: String(localized: "Sign in again to keep seeing your tasks."),
                showsSignIn: true
            )
        case .failed(let message) where clickup.tasks.isEmpty:
            placeholder(
                symbol: "exclamationmark.triangle",
                title: String(localized: "Couldn't load tasks"),
                detail: message
            )
        case .loading where clickup.tasks.isEmpty, .idle where clickup.tasks.isEmpty:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            if rows.isEmpty {
                placeholder(
                    symbol: "checkmark.circle",
                    title: String(localized: "No Tasks"),
                    detail: clickup.tasks.isEmpty ? String(localized: "Nothing is assigned to you.") : ""
                )
            } else {
                list
            }
        }
    }

    private var list: some View {
        let shown = pageRows
        return VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, task in
                ClickUpTaskRow(
                    task: task,
                    news: clickup.highlightedIDs.contains(task.id) ? clickup.news(for: task) : nil,
                    trackedTime: clickup.trackedTime[task.id] ?? 0,
                    commentCount: clickup.comments[task.id]?.count ?? 0,
                    showsSpace: currentSpace.isEmpty,
                    showsList: currentList.isEmpty
                )
                if index < shown.count - 1 {
                    Divider()
                        .overlay(Color.white.opacity(0.08))
                        .padding(.leading, 18)
                }
            }
        }
        .id(pageIndex)
        .transition(.opacity)
    }

    private func placeholder(symbol: String, title: String, detail: String, showsSignIn: Bool = false) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(notchSecondaryText)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            if !detail.isEmpty {
                Text(.init(detail))
                    .font(.system(size: 11))
                    .foregroundStyle(notchSecondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsSignIn {
                Button("Sign in to ClickUp…") {
                    ClickUpSignIn.shared.start()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .environment(\.colorScheme, .dark)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: 340)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Pickers

/// A single choice from a list of options, in sections, laid out like the
/// GitHub page's repository picker: a checkmark beside the one in view and
/// a count beside each.
private struct ClickUpOptionPicker: View {
    struct Option { let id: String; let name: String; let count: Int; let color: Color? }
    struct Section { let title: String?; let options: [Option] }

    let title: String
    let allTitle: String
    let total: Int
    let sections: [Section]
    let selection: String
    let choose: (String) -> Void
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.callout.weight(.semibold))

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    row(Option(id: "", name: allTitle, count: total, color: nil))
                    ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                        if !section.options.isEmpty {
                            Divider().padding(.vertical, 4)
                            if let heading = section.title {
                                Text(heading)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.bottom, 2)
                            }
                            ForEach(section.options, id: \.id) { row($0) }
                        }
                    }
                }
            }
            .frame(maxHeight: 360)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 260)
        .padding(14)
    }

    private func row(_ option: Option) -> some View {
        Button {
            choose(option.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(selection == option.id ? 1 : 0)
                    .frame(width: 14)
                Text(option.name)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text("\(option.count)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovered == option.id ? Color.primary.opacity(0.08) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? option.id : (hovered == option.id ? nil : hovered) }
    }
}

/// The ways the ClickUp page can order tasks.
enum ClickUpSortOrder: String, CaseIterable, Identifiable {
    case due, updated, created, priority

    var id: String { rawValue }

    var title: String {
        switch self {
        case .due: return String(localized: "Due Date")
        case .updated: return String(localized: "Last Updated")
        case .created: return String(localized: "Date Created")
        case .priority: return String(localized: "Priority")
        }
    }

    /// Ascending is earliest first for dates, lowest first for priority.
    /// Ties keep the manager's order (overdue first, then by priority and
    /// activity); tasks without the value go last.
    func sorted(_ tasks: [ClickUpTask], ascending: Bool) -> [ClickUpTask] {
        switch self {
        case .due: return notchSorted(tasks, ascending: ascending) { $0.dueDate }
        case .updated: return notchSorted(tasks, ascending: ascending) { $0.updatedAt }
        case .created: return notchSorted(tasks, ascending: ascending) { $0.createdAt }
        // Urgent is 1 and low 4, so the lowest priority has the largest number.
        case .priority: return notchSorted(tasks, ascending: ascending) { $0.priority.map { -$0.rawValue } }
        }
    }
}

/// The status list: tick any number of statuses, or All Statuses.
private struct ClickUpStatusPicker: View {
    let statuses: [(status: ClickUpStatus, count: Int)]
    let total: Int
    @State var selection: Set<String>
    let change: (Set<String>) -> Void
    @State private var hovered: String?

    init(statuses: [(status: ClickUpStatus, count: Int)], total: Int, selection: Set<String>, change: @escaping (Set<String>) -> Void) {
        self.statuses = statuses
        self.total = total
        // Statuses picked in another space don't apply here.
        let available = Set(statuses.map(\.status.id))
        _selection = State(initialValue: selection.intersection(available))
        self.change = change
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Status")
                .font(.callout.weight(.semibold))

            VStack(spacing: 2) {
                row(id: "", title: String(localized: "All Statuses"), color: nil, count: total, isOn: selection.isEmpty) {
                    selection = []
                }
                if !statuses.isEmpty {
                    Divider().padding(.vertical, 4)
                }
                ForEach(statuses, id: \.status.id) { entry in
                    row(
                        id: entry.status.id,
                        title: entry.status.name.capitalized,
                        color: Color(clickUpHex: entry.status.color),
                        count: entry.count,
                        isOn: selection.contains(entry.status.id)
                    ) {
                        if selection.contains(entry.status.id) {
                            selection.remove(entry.status.id)
                        } else {
                            selection.insert(entry.status.id)
                        }
                        // Every status ticked is the same as none.
                        if selection.count == statuses.count { selection = [] }
                    }
                }
            }
        }
        .frame(width: 240)
        .padding(14)
        .onChange(of: selection) { _, newValue in change(newValue) }
    }

    private func row(id: String, title: String, color: Color?, count: Int, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(isOn ? 1 : 0)
                    .frame(width: 14)
                if let color {
                    Circle()
                        .fill(color)
                        .frame(width: 9, height: 9)
                }
                Text(title)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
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
                    .fill(hovered == id ? Color.primary.opacity(0.08) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? id : (hovered == id ? nil : hovered) }
    }
}

// MARK: - Row

private struct ClickUpTaskRow: View {
    let task: ClickUpTask
    /// What someone else did on the task, while the row is marked as news.
    let news: ClickUpNews?
    /// Time the user tracked on it, in seconds.
    let trackedTime: TimeInterval
    let commentCount: Int
    /// Off when one space is picked: its name would repeat on every row.
    var showsSpace = true
    /// Off when one list is picked, for the same reason.
    var showsList = true
    @State private var isHovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(task.url)
        } label: {
            HStack(alignment: .center, spacing: 6) {
                // Mail's unread dot, while someone else's update is news.
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 7, height: 7)
                    .opacity(news == nil ? 0 : 1)
                    .frame(width: 8)

                VStack(alignment: .leading, spacing: 2) {
                    Text(task.name)
                        .font(.system(size: 13, weight: news == nil ? .medium : .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    HStack(spacing: 4) {
                        Text(task.status.uppercased())
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(statusColor.opacity(0.3)))
                            .foregroundStyle(.white.opacity(0.9))
                        Text(news.map { place.isEmpty ? $0.summary : "\($0.summary) · \(place)" } ?? place)
                            .font(.system(size: 11))
                            .foregroundStyle(news == nil ? notchSecondaryText : Color.white.opacity(0.85))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                trailing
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
        .help(task.url.absoluteString)
    }

    private var statusColor: Color { Color(clickUpHex: task.statusColor) }

    private var place: String {
        let parts = [showsSpace ? task.spaceName : "", showsList ? task.listName : ""].filter { !$0.isEmpty }
        return parts.joined(separator: " › ")
    }

    private var trailing: some View {
        HStack(spacing: 8) {
            if commentCount > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "bubble.left")
                    Text("\(commentCount)")
                        .monospacedDigit()
                }
                .foregroundStyle(notchSecondaryText)
                .help(String(localized: "\(commentCount) comments"))
            }
            if trackedTime >= 60 {
                HStack(spacing: 2) {
                    Image(systemName: "clock")
                    Text(Self.durationText(trackedTime))
                        .monospacedDigit()
                }
                .foregroundStyle(notchSecondaryText)
                .help(String(localized: "Time you tracked"))
            }
            if let priority = task.priority, priority != .normal {
                Image(systemName: "flag.fill")
                    .foregroundStyle(Self.color(for: priority))
                    .help(Self.name(for: priority))
            }
            if let due = task.dueDate {
                HStack(spacing: 3) {
                    Image(systemName: "calendar")
                    Text(Self.dueText(due))
                        .monospacedDigit()
                }
                .foregroundStyle(Self.dueColor(due))
            }
        }
        .font(.system(size: 11, weight: .medium))
    }

    /// "45m", "3h", "12h 30m".
    private static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest)m" }
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }

    /// ClickUp's flag colours.
    private static func color(for priority: ClickUpTask.Priority) -> Color {
        switch priority {
        case .urgent: return .red
        case .high: return .yellow
        case .normal: return .blue
        case .low: return .gray
        }
    }

    private static func name(for priority: ClickUpTask.Priority) -> String {
        switch priority {
        case .urgent: return String(localized: "Urgent")
        case .high: return String(localized: "High")
        case .normal: return String(localized: "Normal")
        case .low: return String(localized: "Low")
        }
    }

    private static func dueText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInTomorrow(date) { return String(localized: "Tomorrow") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: Date())
        return date.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }

    /// Red when overdue, orange on the day, grey otherwise.
    private static func dueColor(_ date: Date) -> Color {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return .orange }
        if date < calendar.startOfDay(for: Date()) { return .red }
        return notchSecondaryText
    }
}

extension Color {
    /// A ClickUp colour, "#rrggbb"; grey when it doesn't parse.
    init(clickUpHex hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
            self = Color(red: 0.53, green: 0.56, blue: 0.62)
            return
        }
        self = Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

// MARK: - Closed notch badge

/// Beside the closed notch while others have updated the user's tasks: the
/// ClickUp mark and how many tasks have news. Opening the page clears it.
struct ClickUpNotchBadge: View {
    @ObservedObject private var clickup = ClickUpTaskManager.shared

    var body: some View {
        let count = clickup.unseenCount
        HStack(spacing: 4) {
            Image("ClickUp")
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
        .contentTransition(.numericText())
        .animation(.spring(duration: 0.35, bounce: 0.3), value: count)
        .accessibilityLabel(Text("\(count) ClickUp tasks with updates"))
    }
}
