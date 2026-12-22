//
//  NotchArrangeMode.swift
//  DynamicIsland
//
//  Arranging the open notch: holding two fingers on the trackpad for two
//  seconds lets the tabs and Home's pages be dragged into a new order, kept
//  for next time. A click on the notch ends it; a click outside also closes
//  the notch.
//

import AppKit
import Defaults
import SwiftUI

/// Orders `items` by the ids in `order`; items it doesn't name (new ones)
/// follow, in their own order.
func notchArranged<Item>(_ items: [Item], order: [String], id: (Item) -> String) -> [Item] {
    let rank = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
    let known = items.filter { rank[id($0)] != nil }.sorted { rank[id($0)]! < rank[id($1)]! }
    let unknown = items.filter { rank[id($0)] == nil }
    return known + unknown
}

/// The saved order after a drag: what is on screen, then the ids saved
/// before that aren't on screen now (a tab turned off), so they keep a place.
func notchMergedOrder(visible: [String], previous: [String]) -> [String] {
    visible + previous.filter { !visible.contains($0) }
}

/// One list being dragged into order: the item held, and where it is.
///
/// The drag is read by the list, which stays still, rather than by the item,
/// which moves: an item measuring a pointer from where it had just been
/// moved to made it wobble.
@MainActor
final class NotchArrangeDrag: ObservableObject {
    @Published private(set) var draggingID: String?
    @Published private(set) var offset: CGSize = .zero

    /// Each item's frame where the layout puts it, in the list's space.
    private var frames: [String: CGRect] = [:]
    /// Where the pointer holds the item, from its centre.
    private var grab: CGSize = .zero
    /// Where the held item's centre should be.
    private var target: CGPoint = .zero

    func setFrame(_ frame: CGRect, for id: String) {
        frames[id] = frame
        // The layout moved the held item after a swap: keep it under the pointer.
        if id == draggingID { offset = target - frame.center }
    }

    /// Follows the pointer, in the list's space; returns the ids in their new
    /// order when the held item has gone well into another one.
    func drag(to location: CGPoint, from start: CGPoint, ids: [String], axis: Axis) -> [String]? {
        if draggingID == nil {
            // The item the button went down on, or the nearest along the list.
            let along: (CGRect) -> CGFloat = { axis == .horizontal ? abs($0.midX - start.x) : abs($0.midY - start.y) }
            guard let id = ids.filter({ frames[$0] != nil }).min(by: { along(frames[$0]!) < along(frames[$1]!) }),
                  let frame = frames[id] else { return nil }
            draggingID = id
            grab = CGSize(width: start.x - frame.midX, height: start.y - frame.midY)
        }
        guard let id = draggingID, let frame = frames[id] else { return nil }

        // Only along the list, so a hand that drifts doesn't lift it off the row.
        target = axis == .horizontal
            ? CGPoint(x: location.x - grab.width, y: frame.midY)
            : CGPoint(x: frame.midX, y: location.y - grab.height)
        offset = target - frame.center

        guard let over = ids.first(where: { other in
            guard other != id, let f = frames[other] else { return false }
            return axis == .horizontal
                ? abs(target.x - f.midX) < f.width * 0.3
                : abs(target.y - f.midY) < f.height * 0.3
        }), let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: over),
              let overFrame = frames[over] else { return nil }

        // Where the held item lands, worked out now rather than when the
        // layout reports it a frame later, so it never leaves the pointer.
        var landing = frame
        if axis == .horizontal {
            landing.origin.x = to > from ? overFrame.maxX - frame.width : overFrame.minX
        } else {
            landing.origin.y = to > from ? overFrame.maxY - frame.height : overFrame.minY
        }
        frames[id] = landing
        offset = target - landing.center

        var reordered = ids
        reordered.remove(at: from)
        reordered.insert(id, at: to)
        return reordered
    }

    func end() {
        draggingID = nil
        offset = .zero
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

private extension CGPoint {
    static func - (lhs: CGPoint, rhs: CGPoint) -> CGSize {
        CGSize(width: lhs.x - rhs.x, height: lhs.y - rhs.y)
    }
}

/// Makes one item of a list draggable into a new order while the notch is
/// being arranged, jiggling like icons do on iOS.
struct NotchArrangeable: ViewModifier {
    let id: String
    let space: String
    let isArranging: Bool
    /// The dashed outline's size, centred on the item.
    let outline: CGSize
    @ObservedObject var drag: NotchArrangeDrag

    private var isHeld: Bool { drag.draggingID == id }

    /// Each item's jiggle starts at its own point, as on iOS.
    private var phase: Double { Double(abs(id.hashValue % 100)) / 100 * 2 * .pi }

    func body(content: Content) -> some View {
        // The jiggle is worked out from the clock rather than run as a
        // repeating animation: a repeating animation keeps going on whatever
        // it touched, so the held item went on shaking.
        TimelineView(.animation(paused: !isArranging || isHeld)) { context in
            let angle = isArranging && !isHeld
                ? sin(context.date.timeIntervalSinceReferenceDate * 2 * .pi * 3.6 + phase) * 2.2
                : 0
            arranged(content, angle: angle)
        }
        // Measured outside the offset, tilt and scale, so it reads where the
        // layout puts the item. Measured inside them, the frame moved with the
        // offset it was used to work out, and the held item shook.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frame in
            drag.setFrame(frame, for: id)
        }
        // On the list's own child, where it decides what draws on top.
        .zIndex(isHeld ? 1 : 0)
    }

    private func arranged(_ content: Content, angle: Double) -> some View {
        content
            // A dashed outline marks what can be moved, as long as arranging lasts.
            .overlay {
                if isArranging {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(isHeld ? 0.9 : 0.5),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])
                        )
                        .frame(width: outline.width, height: outline.height)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .rotationEffect(.degrees(angle))
            .scaleEffect(isHeld ? 1.15 : 1)
            .offset(isHeld ? drag.offset : .zero)
            // The held item follows the pointer exactly: its own move to a new
            // slot isn't animated, only the others making room are.
            .transaction { if isHeld { $0.animation = nil } }
    }
}

extension View {
    /// One item of an arrangeable list: jiggles, shows its outline, and
    /// follows the pointer while held.
    func notchArrangeable(id: String, space: String, isArranging: Bool, outline: CGSize, drag: NotchArrangeDrag) -> some View {
        modifier(NotchArrangeable(id: id, space: space, isArranging: isArranging, outline: outline, drag: drag))
    }

    /// The list itself, named `space`: reads the drag while arranging.
    func notchArrangeList(
        ids: [String],
        axis: Axis,
        space: String,
        isArranging: Bool,
        drag: NotchArrangeDrag,
        reorder: @escaping ([String]) -> Void
    ) -> some View {
        coordinateSpace(.named(space))
            .highPriorityGesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .local)
                    .onChanged { value in
                        guard isArranging else { return }
                        if let reordered = drag.drag(to: value.location, from: value.startLocation, ids: ids, axis: axis) {
                            withAnimation(.smooth(duration: 0.25)) { reorder(reordered) }
                        }
                    }
                    .onEnded { _ in
                        withAnimation(.smooth(duration: 0.25)) { drag.end() }
                    },
                including: isArranging ? .all : .subviews
            )
    }

    /// Reports this view's frame in the window while arranging, so the
    /// click-to-finish layer over the notch leaves it free to drag.
    func notchArrangeHitArea(_ key: String, vm: DynamicIslandViewModel) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if vm.arrangeDragAreas[key] != frame { vm.arrangeDragAreas[key] = frame }
        }
        .onDisappear { vm.arrangeDragAreas[key] = nil }
    }
}

/// Over the whole notch while arranging, except where things can be dragged:
/// a click on it finishes arranging.
struct NotchArrangeFinishLayer: View {
    @ObservedObject var vm: DynamicIslandViewModel

    var body: some View {
        if vm.isArrangingLayout {
            GeometryReader { geometry in
                let origin = geometry.frame(in: .global).origin
                let shape = Path { path in
                    path.addRect(CGRect(origin: .zero, size: geometry.size))
                    for area in vm.arrangeDragAreas.values {
                        path.addRect(area.offsetBy(dx: -origin.x, dy: -origin.y))
                    }
                }
                Color.clear
                    .contentShape(shape, eoFill: true)
                    .onTapGesture { vm.finishArranging() }
            }
        }
    }
}

/// Reports a click held still on the view for `duration`, the other way to
/// start arranging. The release that follows is swallowed, so it doesn't also
/// press whatever button was under the pointer.
struct NotchLongPressDetector: NSViewRepresentable {
    var duration: Duration = .seconds(2)
    let onLongPress: () -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NotchPassthroughView()
        context.coordinator.install(on: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onLongPress = onLongPress
        context.coordinator.duration = duration
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onLongPress: onLongPress, duration: duration)
    }

    @MainActor final class Coordinator {
        var onLongPress: () -> Void
        var duration: Duration
        private weak var view: NSView?
        private var monitor: Any?
        private var pressTask: Task<Void, Never>?
        private var swallowNextUp = false

        /// Points the pointer may wander while the click is held.
        private let slop: CGFloat = 4

        init(onLongPress: @escaping () -> Void, duration: Duration) {
            self.onLongPress = onLongPress
            self.duration = duration
        }

        func install(on view: NSView) {
            remove()
            self.view = view
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            cancel()
        }

        private func cancel() {
            pressTask?.cancel()
            pressTask = nil
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            switch event.type {
            // A two-finger press on the trackpad is a right click: either counts.
            case .leftMouseDown, .rightMouseDown:
                cancel()
                swallowNextUp = false
                guard let view, event.window === view.window,
                      view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return event }
                let start = NSEvent.mouseLocation
                let button = event.type == .rightMouseDown ? 2 : 1
                // Watches the button itself rather than waiting for events:
                // the trackpad's release can reach the app before the finger
                // actually lifts, and a held click sends nothing while still.
                pressTask = Task { @MainActor [weak self, duration, button] in
                    let clock = ContinuousClock()
                    let deadline = clock.now.advanced(by: duration)
                    while clock.now < deadline {
                        try? await Task.sleep(for: .milliseconds(50))
                        guard !Task.isCancelled else { return }
                        let held = NSEvent.pressedMouseButtons & button != 0
                        let here = NSEvent.mouseLocation
                        guard held, hypot(here.x - start.x, here.y - start.y) <= (self?.slop ?? 4) else { return }
                    }
                    guard let self, !Task.isCancelled else { return }
                    self.pressTask = nil
                    self.swallowNextUp = true
                    self.onLongPress()
                }
            case .leftMouseUp, .rightMouseUp:
                if swallowNextUp {
                    swallowNextUp = false
                    return nil
                }
            default:
                break
            }
            return event
        }
    }
}

/// Marks out an area for an event monitor without taking any of the pointer:
/// hover, clicks and scrolls go on to the notch as if it weren't there.
final class NotchPassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
