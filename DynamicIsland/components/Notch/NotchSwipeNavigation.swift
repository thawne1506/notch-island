/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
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

import AppKit
import SwiftUI

/// Which way the fingers moved on the trackpad, whatever the user's
/// natural-scrolling setting.
enum NotchSwipeDirection {
    case left, right, up, down
}

/// Views that scroll sideways themselves (the shelf, the calendar's day strip,
/// the filter picker, the timer ruler) claim horizontal swipes while the
/// pointer is over them, so a swipe there scrolls them instead of changing tab.
@MainActor
final class HorizontalSwipeClaims {
    static let shared = HorizontalSwipeClaims()
    private var tokens = Set<UUID>()

    var isClaimed: Bool { !tokens.isEmpty }

    func set(_ claimed: Bool, token: UUID) {
        if claimed { tokens.insert(token) } else { tokens.remove(token) }
    }
}

private struct HorizontalSwipeClaim: ViewModifier {
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onHover { HorizontalSwipeClaims.shared.set($0, token: token) }
            .onDisappear { HorizontalSwipeClaims.shared.set(false, token: token) }
    }
}

extension View {
    /// Keeps the notch's swipe-to-change-tab off this view, which scrolls sideways.
    func claimsHorizontalSwipe() -> some View {
        modifier(HorizontalSwipeClaim())
    }
}

/// Reports one two-finger trackpad swipe over the view it backs, once per swipe.
///
/// The swipe is locked to the axis it starts along, so a vertical swipe with
/// a little sideways drift never also counts as a horizontal one. Mouse wheels
/// (no gesture phase) and the momentum after the fingers lift are ignored.
struct NotchSwipeNavigator: NSViewRepresentable {
    /// Returns whether the swipe was used.
    let onSwipe: (NotchSwipeDirection) -> Bool
    /// Two fingers resting on the trackpad over the view, still, for
    /// `holdDuration`.
    var onHold: (() -> Void)? = nil

    func makeNSView(context: Context) -> NSView {
        let view = NotchPassthroughView()
        context.coordinator.install(on: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onSwipe = onSwipe
        context.coordinator.onHold = onHold
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(onSwipe: onSwipe)
        coordinator.onHold = onHold
        return coordinator
    }

    @MainActor final class Coordinator {
        var onSwipe: (NotchSwipeDirection) -> Bool
        var onHold: (() -> Void)?
        private weak var view: NSView?
        private var holdTask: Task<Void, Never>?
        private let holdDuration: Duration = .seconds(2)
        private var localMonitor: Any?
        private var globalMonitor: Any?
        private var lastTimestamp: TimeInterval = 0

        private enum Axis { case horizontal, vertical }
        private var axis: Axis?
        private var dx: CGFloat = 0
        private var dy: CGFloat = 0
        private var fired = false
        private var tracking = false

        /// Points of travel before the swipe picks an axis.
        private let axisDecisionDistance: CGFloat = 8
        /// Points of travel along the axis before the swipe counts.
        private let triggerDistance: CGFloat = 50

        init(onSwipe: @escaping (NotchSwipeDirection) -> Bool) {
            self.onSwipe = onSwipe
        }

        func install(on view: NSView) {
            remove()
            self.view = view
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.handle(event)
                return event
            }
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.handle(event)
            }
        }

        func remove() {
            if let localMonitor { NSEvent.removeMonitor(localMonitor) }
            if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
            localMonitor = nil
            globalMonitor = nil
            reset()
        }

        private func reset() {
            holdTask?.cancel()
            holdTask = nil
            axis = nil
            dx = 0
            dy = 0
            fired = false
            tracking = false
        }

        private func handle(_ event: NSEvent) {
            // The same event can reach both monitors.
            guard event.timestamp != lastTimestamp else { return }
            lastTimestamp = event.timestamp

            // A mouse wheel has no phase; only trackpad swipes navigate.
            guard event.momentumPhase.isEmpty else { return }
            let phase = event.phase
            guard !phase.isEmpty else { return }

            if phase.contains(.ended) || phase.contains(.cancelled) {
                reset()
                return
            }
            if phase.contains(.began) || phase.contains(.mayBegin) {
                reset()
                tracking = isPointerOverView(event)
                // Fingers that touch down and rest send `mayBegin` and nothing
                // more until they move (`began`) or lift (`cancelled`).
                if phase.contains(.mayBegin), tracking, let onHold {
                    holdTask = Task { @MainActor [holdDuration] in
                        try? await Task.sleep(for: holdDuration)
                        guard !Task.isCancelled else { return }
                        onHold()
                    }
                }
                return
            }
            // Moving fingers are a swipe, not a hold.
            holdTask?.cancel()
            holdTask = nil
            guard tracking, !fired, phase.contains(.changed) else { return }

            // With natural scrolling the deltas already follow the fingers;
            // without it they run the other way.
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            dx += event.scrollingDeltaX * sign
            dy += event.scrollingDeltaY * sign

            if axis == nil {
                guard max(abs(dx), abs(dy)) >= axisDecisionDistance else { return }
                axis = abs(dx) > abs(dy) ? .horizontal : .vertical
            }

            let travel = axis == .horizontal ? dx : dy
            guard abs(travel) >= triggerDistance else { return }

            let direction: NotchSwipeDirection
            switch axis {
            case .horizontal: direction = travel > 0 ? .right : .left
            default: direction = travel > 0 ? .down : .up
            }
            // One action per swipe, used or not: a swipe that did nothing
            // (no tab further that way) must not fire again as it continues.
            fired = true
            _ = onSwipe(direction)
        }

        private func isPointerOverView(_ event: NSEvent) -> Bool {
            guard let view, let window = view.window, window.isVisible else { return false }
            let screenPoint: NSPoint
            if let eventWindow = event.window {
                screenPoint = eventWindow.convertPoint(toScreen: event.locationInWindow)
            } else {
                screenPoint = NSEvent.mouseLocation
            }
            let local = view.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
            return view.bounds.contains(local)
        }
    }
}

/// A page's icon: an SF Symbol, or an image from the asset catalog for a
/// brand mark SF Symbols does not have.
enum NotchPageIcon: Equatable {
    case symbol(String)
    case asset(String)

    @ViewBuilder
    func image(size: CGFloat) -> some View {
        switch self {
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
        case .asset(let name):
            Image(name)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        }
    }
}

/// A short column of page icons in its own column beside the Home pages. Each
/// icon is a button too, for a mouse with no trackpad.
struct NotchPageDots: View {
    /// Each page's id and icon, top to bottom.
    let pages: [(id: String, icon: NotchPageIcon)]
    @Binding var selection: Int
    /// While arranging, the icons drag into a new order and a click finishes.
    var isArranging = false
    var reorder: ([String]) -> Void = { _ in }
    var finishArranging: () -> Void = {}
    /// Pages that get a dot for news (GitHub, ClickUp).
    var newsPages: Set<String> = []
    @StateObject private var drag = NotchArrangeDrag()

    var body: some View {
        let ids = pages.map(\.id)
        VStack(spacing: 4) {
            ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                Button {
                    if isArranging {
                        finishArranging()
                    } else {
                        withAnimation(DynamicIslandViewModel.homePageAnimation) { selection = index }
                    }
                } label: {
                    page.icon.image(size: index == selection ? 12 : 10)
                        .foregroundStyle(Color.white.opacity(index == selection || isArranging ? 0.95 : 0.35))
                        .frame(width: 15, height: 15)
                        .overlay(alignment: .topTrailing) {
                            if newsPages.contains(page.id) {
                                NotchNewsDot([page.id], size: 5).offset(x: 1, y: -1)
                            }
                        }
                        .padding(1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .notchTooltip(isArranging ? nil : Self.title(for: page.id), edge: .leading)
                .accessibilityAddTraits(index == selection ? .isSelected : [])
                .notchArrangeable(
                    id: page.id,
                    space: "notch-pages",
                    isArranging: isArranging,
                    outline: CGSize(width: 19, height: 19),
                    drag: drag
                )
            }
        }
        .notchArrangeList(
            ids: ids,
            axis: .vertical,
            space: "notch-pages",
            isArranging: isArranging,
            drag: drag,
            reorder: reorder
        )
        .animation(.smooth(duration: 0.3), value: selection)
    }

    /// The page's name, for its tooltip and VoiceOver.
    static func title(for id: String) -> String {
        switch id {
        case "music": return String(localized: "Music")
        case "calendar": return String(localized: "Calendar")
        case "weather": return String(localized: "Weather")
        case "github": return String(localized: "GitHub")
        case "clickup": return String(localized: "ClickUp")
        default: return id.capitalized
        }
    }
}
