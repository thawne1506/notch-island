/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * Originally from boring.notch project
 * Modified and adapted for Atoll (DynamicIsland)
 * See NOTICE for details.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import AtollExtensionKit
import SwiftUI
import Defaults
import AppKit

struct TabModel: Identifiable {
    let id: String
    let label: String
    let icon: String
    let view: NotchViews
    let experienceID: String?
    let accentColor: Color?

    init(label: String, icon: String, view: NotchViews, experienceID: String? = nil, accentColor: Color? = nil) {
        // Not the label: the Notes tab is called "Clipboard" while notes are off,
        // and the saved tab order must keep following it.
        self.id = experienceID.map { "extension-\($0)" } ?? "system-\(view)"
        self.label = label
        self.icon = icon
        self.view = view
        self.experienceID = experienceID
        self.accentColor = accentColor
    }
}

struct TabSelectionView: View {
    @ObservedObject var coordinator = DynamicIslandViewCoordinator.shared
    @ObservedObject private var extensionNotchExperienceManager = ExtensionNotchExperienceManager.shared
    @StateObject private var quickShareService = QuickShareService.shared
    @Default(.quickShareProvider) private var quickShareProvider
    @Default(.enableMessagesFeature) private var enableMessagesFeature
    @State private var showQuickSharePopover = false
    @Default(.enableTimerFeature) var enableTimerFeature
    @Default(.enableStatsFeature) var enableStatsFeature
    @Default(.enableColorPickerFeature) var enableColorPickerFeature
    @Default(.timerDisplayMode) var timerDisplayMode
    @Default(.enableThirdPartyExtensions) private var enableThirdPartyExtensions
    @Default(.enableExtensionNotchExperiences) private var enableExtensionNotchExperiences
    @Default(.enableExtensionNotchTabs) private var enableExtensionNotchTabs
    // Observed so the tab list refreshes when the Home tab's content toggles change.
    @Default(.showCalendar) private var showCalendar
    @Default(.showMirror) private var showMirror
    @Default(.enableCameraTab) private var enableCameraTab
    @ObservedObject private var webcamManager = WebcamManager.shared
    @Default(.showStandardMediaControls) private var showStandardMediaControls
    @Default(.enableMinimalisticUI) private var enableMinimalisticUI
    @Default(.tabBarPosition) private var tabBarPosition
    @Default(.tabSwitchOnHover) private var tabSwitchOnHover
    @Default(.enableGestures) private var enableGestures
    @Default(.swipeBetweenTabs) private var swipeBetweenTabs
    @Default(.gestureSensitivity) private var gestureSensitivity
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @Namespace var animation
    /// The order the tabs were dragged into, by id.
    @Default(.notchTabOrder) private var tabOrder
    @StateObject private var arrangeDrag = NotchArrangeDrag()
    /// The order while dragging, set inside the swap's animation: the saved
    /// order reaches the view later, outside it, so tabs jumped into place.
    @State private var liveTabOrder: [String]?

    /// Which tab the pointer is currently resting on, when hover switching is on.
    @State private var hoveredTabID: String?

    /// Whether hover switching may act yet. The tab bar is built when the notch
    /// opens, and the notch opens under a pointer that is already sitting there,
    /// so the first hover it reports belongs to the pointer that opened the notch
    /// rather than to a choice. Acting on that switches tabs on its own.
    @State private var hoverArmed = false

    /// Long enough that a pointer crossing the rail on its way elsewhere does not
    /// drag the selection with it, short enough that a deliberate hover still
    /// feels immediate.
    private let hoverDwell = Duration.milliseconds(150)

    /// Time the notch is given to finish opening before a hover counts as intent.
    private let hoverArmingDelay = Duration.milliseconds(500)

    /// A swipe moves one tab per gesture; set once it has, cleared when the fingers lift.
    @State private var swipeHandled = false

    /// The tab step a swipe asked for, applied in `onChange` so it reads the current tabs.
    @State private var requestedSwipeStep: Int?
    
    /// The tabs in the order they were arranged in.
    /// Whose news a tab's dot shows: Home holds the GitHub and ClickUp pages.
    private static func newsSources(for view: NotchViews) -> Set<String>? {
        switch view {
        case .home: return ["github", "clickup"]
        case .messages: return [NotchNotificationSource.messagesID]
        default: return nil
        }
    }

    private var tabs: [TabModel] {
        notchArranged(builtInTabs, order: liveTabOrder ?? tabOrder, id: \.id)
    }

    private var builtInTabs: [TabModel] {
        var tabsArray: [TabModel] = []

        if coordinator.availableStandardTabs.contains(.home) {
            tabsArray.append(TabModel(label: "Home", icon: "house.fill", view: .home))
        }

        if coordinator.availableStandardTabs.contains(.shelf) {
            tabsArray.append(TabModel(label: "Shelf", icon: "tray.fill", view: .shelf))
        }
        
        if coordinator.availableStandardTabs.contains(.timer) {
            tabsArray.append(TabModel(label: "Timer", icon: "timer", view: .timer))
        }

        // Camera lives in the header's trailing buttons, beside the clipboard.

        // Stats tab only shown when stats feature is enabled
        if coordinator.availableStandardTabs.contains(.stats) {
            tabsArray.append(TabModel(label: "Stats", icon: "chart.xyaxis.line", view: .stats))
        }

        // Usage tab only shown when LLM usage feature is enabled
        if coordinator.availableStandardTabs.contains(.llmUsage) {
            tabsArray.append(TabModel(label: "Usage", icon: "chart.bar.doc.horizontal", view: .llmUsage))
        }

        if coordinator.availableStandardTabs.contains(.notes) {
            let label = Defaults[.enableNotes] ? "Notes" : "Clipboard"
            let icon = Defaults[.enableNotes] ? "note.text" : "doc.on.clipboard"
            tabsArray.append(TabModel(label: label, icon: icon, view: .notes))
        }
        if coordinator.availableStandardTabs.contains(.terminal) {
            tabsArray.append(TabModel(label: "Terminal", icon: "apple.terminal", view: .terminal))
        }
        if enableMessagesFeature && !Defaults[.enableMinimalisticUI] {
            tabsArray.append(TabModel(label: "Messages", icon: "bubble.left.and.bubble.right.fill", view: .messages))
        }
        if extensionTabsEnabled {
            for payload in extensionTabPayloads {
                guard let tab = payload.descriptor.tab else { continue }
                let accent = payload.descriptor.accentColor.swiftUIColor
                let iconName = tab.iconSymbolName ?? "puzzlepiece.extension"
                tabsArray.append(
                    TabModel(
                        label: tab.title,
                        icon: iconName,
                        view: .extensionExperience,
                        experienceID: payload.descriptor.id,
                        accentColor: accent
                    )
                )
            }
        }
        return tabsArray
    }
    @ViewBuilder
    var body: some View {
        if tabBarPosition == .left {
            tabStack(vertical: true)
        } else {
            // Clipping a column to a capsule would cut the first and last icon,
            // so the shape stays with the row it was drawn for.
            // Not while arranging: the outlines and the lifted tab reach past it.
            // A little wider than the row, so the last tab's news dot isn't
            // cut by the capsule's round end.
            tabStack(vertical: false)
                .clipShape(vm.isArrangingLayout ? AnyShape(Rectangle().inset(by: -20)) : AnyShape(Capsule().inset(by: -5)))
        }
    }

    private func tabStack(vertical: Bool) -> some View {
        // A layout rather than two stacks, so switching position moves the
        // icons instead of tearing the view down and building it again.
        let layout = vertical
            ? AnyLayout(VStackLayout(spacing: 4))
            : AnyLayout(TabRowLayout())

        let stack = layout {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { idx, tab in
                let isSelected = isSelected(tab)
                let activeAccent = tab.accentColor ?? .white

                // Render the tab button
                TabButton(label: tab.label, icon: tab.icon, selected: isSelected) {
                    select(tab)
                }
                .frame(width: vertical ? 30 : nil, height: 26)
                .overlay(alignment: .topTrailing) {
                    // News waiting on one of the tab's pages. Set inside the
                    // tab's own frame: on a tall icon (Messages) the icon's
                    // corner reached past the header's top and cut the dot.
                    if let news = Self.newsSources(for: tab.view) {
                        NotchNewsDot(news).offset(x: 1, y: 3)
                    }
                }
                .foregroundStyle(isSelected ? activeAccent : .gray)
                .background {
                    if isSelected {
                        Capsule()
                            .fill((tab.accentColor ?? Color(nsColor: .secondarySystemFill)).opacity(0.25))
                            .shadow(color: (tab.accentColor ?? .clear).opacity(0.4), radius: 8)
                            .matchedGeometryEffect(id: "capsule", in: animation)
                    } else if !vm.isArrangingLayout {
                        // Not while arranging: every tab sharing the one id
                        // made the tabs being moved jump and fade.
                        Capsule()
                            .fill(Color.clear)
                            .matchedGeometryEffect(id: "capsule", in: animation)
                            .hidden()
                    }
                }
                .notchArrangeable(
                    id: tab.id,
                    space: "notch-tabs",
                    isArranging: vm.isArrangingLayout,
                    outline: CGSize(width: 28, height: 22),
                    drag: arrangeDrag
                )
                .onHover { inside in
                    guard tabSwitchOnHover, !vm.isArrangingLayout else { return }
                    if inside {
                        hoveredTabID = tab.id
                    } else if hoveredTabID == tab.id {
                        hoveredTabID = nil
                    }
                }
            }
        }
        .notchArrangeList(
            ids: tabs.map(\.id),
            axis: vertical ? .vertical : .horizontal,
            space: "notch-tabs",
            isArranging: vm.isArrangingLayout,
            drag: arrangeDrag
        ) { reordered in
            let merged = notchMergedOrder(visible: reordered, previous: tabOrder)
            liveTabOrder = merged
            tabOrder = merged
        }
        .onChange(of: vm.isArrangingLayout) { _, arranging in
            if !arranging { liveTabOrder = nil }
        }
        .notchArrangeHitArea("tabs", vm: vm)

        return Group {
            if vertical {
                // Enough tabs to outrun the open notch's height would otherwise
                // be clipped; scrolling keeps the last of them reachable, and
                // stays inert while they all fit.
                ScrollView(.vertical, showsIndicators: false) { stack }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(width: 30)
            } else {
                stack
            }
        }
        .onAppear {
            ensureValidSelection(with: tabs)
        }
        .onChange(of: coordinator.tabSwipeRequest) { _, request in
            guard let request else { return }
            coordinator.tabSwipeRequest = nil
            selectAdjacentTab(step: request.step)
        }
        .onChange(of: requestedSwipeStep) { _, step in
            guard let step else { return }
            requestedSwipeStep = nil
            selectAdjacentTab(step: step)
        }
        // Arms hover switching once, a beat after the bar appears.
        .task {
            hoverArmed = false
            try? await Task.sleep(for: hoverArmingDelay)
            guard !Task.isCancelled else { return }
            hoverArmed = true
        }
        // Moving on to another icon cancels the pending switch along with the
        // task, so only the icon actually rested on ever wins.
        .task(id: hoveredTabID) {
            guard tabSwitchOnHover,
                  hoverArmed,
                  !vm.isArrangingLayout,
                  let hoveredTabID,
                  let tab = tabs.first(where: { $0.id == hoveredTabID }),
                  !isSelected(tab)
            else { return }

            try? await Task.sleep(for: hoverDwell)
            guard !Task.isCancelled else { return }
            select(tab)
        }
        // Only over the tab bar, so swipes over the content still skip tracks
        // or scroll the shelf and calendar.
        .background {
            if tabSwipeEnabled {
                Color.clear
                    .scrollPanGesture(direction: .left) { translation, phase in
                        handleTabSwipe(step: -1, translation: translation, phase: phase)
                    }
                    .scrollPanGesture(direction: .right) { translation, phase in
                        handleTabSwipe(step: 1, translation: translation, phase: phase)
                    }
            }
        }
        .onHover { inside in
            vm.isHoveringSwipeableTabBar = inside && tabSwipeEnabled
        }
        .onChange(of: tabSwipeEnabled) { _, enabled in
            if !enabled { vm.isHoveringSwipeableTabBar = false }
        }
        .onDisappear {
            vm.isHoveringSwipeableTabBar = false
        }
    }

    private var tabSwipeEnabled: Bool {
        enableGestures && swipeBetweenTabs
    }

    /// Fingers moving right go to the tab on the right, left to the one on the left.
    private func handleTabSwipe(step: Int, translation: CGFloat, phase: NSEvent.Phase) {
        if phase == .ended {
            swipeHandled = false
            return
        }
        guard !swipeHandled, translation > gestureSensitivity else { return }
        swipeHandled = true
        requestedSwipeStep = step
    }

    private func selectAdjacentTab(step: Int) {
        guard !vm.isArrangingLayout else { return }
        let tabs = tabs
        guard let index = tabs.firstIndex(where: { isSelected($0) }) else { return }
        let target = index + step
        guard tabs.indices.contains(target) else { return }
        select(tabs[target])
    }

    private func select(_ tab: TabModel) {
        // While arranging, a click on a tab finishes instead.
        if vm.isArrangingLayout {
            vm.finishArranging()
            return
        }
        if tab.view == .extensionExperience {
            coordinator.selectedExtensionExperienceID = tab.experienceID
        }
        // Slide the way the icons sit in the bar, not a fixed internal order,
        // so the next tab always comes in from the side it is on.
        let tabs = tabs
        let from = tabs.firstIndex(where: { isSelected($0) })
        let to = tabs.firstIndex(where: { $0.id == tab.id })
        guard let from, let to, from != to else {
            coordinator.currentView = tab.view
            return
        }
        // The direction goes in one update ahead of the switch: the outgoing
        // tab leaves with the transition it was last drawn with, so it has
        // to have been drawn with this one.
        coordinator.tabSwitchForward = to > from
        coordinator.tabDirectionPreset = true
        coordinator.beginTabSwitch()
        DispatchQueue.main.async {
            // The page-turn spring, so the notch resizes in step with the
            // slide instead of jumping to the new tab's size.
            withAnimation(DynamicIslandViewModel.homePageAnimation) {
                coordinator.currentView = tab.view
            }
        }
    }

    private var extensionTabsEnabled: Bool {
        enableThirdPartyExtensions && enableExtensionNotchExperiences && enableExtensionNotchTabs
    }

    private var extensionTabPayloads: [ExtensionNotchExperiencePayload] {
        extensionNotchExperienceManager.activeExperiences.filter { $0.descriptor.tab != nil }
    }

    private func isSelected(_ tab: TabModel) -> Bool {
        if tab.view == .extensionExperience {
            return coordinator.currentView == .extensionExperience
                && coordinator.selectedExtensionExperienceID == tab.experienceID
        }
        return coordinator.currentView == tab.view
    }

    private func ensureValidSelection(with tabs: [TabModel]) {
        guard !tabs.isEmpty else { return }
        if tabs.contains(where: { isSelected($0) }) {
            return
        }
        guard let first = tabs.first else { return }
        if first.view == .extensionExperience {
            coordinator.selectedExtensionExperienceID = first.experienceID
        } else {
            coordinator.selectedExtensionExperienceID = nil
        }
        coordinator.currentView = first.view
    }
}

#Preview {
    DynamicIslandHeader().environmentObject(DynamicIslandViewModel())
}

/// The tab row: 24pt between icons where there is room, closing up to 12pt
/// on a notch too narrow for that, so the last tabs stay inside it.
struct TabRowLayout: Layout {
    var preferredSpacing: CGFloat = 24
    var minimumSpacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let spacing = Self.spacing(
            available: proposal.width,
            iconsWidth: sizes.reduce(0) { $0 + $1.width },
            count: sizes.count,
            preferred: preferredSpacing,
            minimum: minimumSpacing
        )
        let width = sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let spacing = Self.spacing(
            available: bounds.width,
            iconsWidth: sizes.reduce(0) { $0 + $1.width },
            count: sizes.count,
            preferred: preferredSpacing,
            minimum: minimumSpacing
        )
        var x = bounds.minX
        for (subview, size) in zip(subviews, sizes) {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
            x += size.width + spacing
        }
    }

    /// The widest gap, between `minimum` and `preferred`, that keeps every
    /// icon within `available`; `preferred` when the width is unknown.
    static func spacing(available: CGFloat?, iconsWidth: CGFloat, count: Int, preferred: CGFloat, minimum: CGFloat) -> CGFloat {
        guard count > 1, let available, available.isFinite else { return preferred }
        let fitting = ((available - iconsWidth) / CGFloat(count - 1)).rounded(.down)
        return min(preferred, max(minimum, fitting))
    }
}
