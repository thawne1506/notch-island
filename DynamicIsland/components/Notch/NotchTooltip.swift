//
//  NotchTooltip.swift
//  DynamicIsland
//
//  Names an icon-only button when the pointer rests on it. AppKit's own
//  tooltips (`.help`) never show in the notch: its panel doesn't make the
//  app active, and macOS shows tooltips only for the active app. So the
//  notch draws its own, in a layer above everything else in it
//  (`NotchTooltipLayer`), styled like the system's.
//

import AppKit
import SwiftUI

@MainActor
final class NotchTooltipCenter: ObservableObject {
    static let shared = NotchTooltipCenter()

    struct Tip: Equatable {
        let id: UUID
        let text: String
        /// Which side of the button the tip sits on.
        let edge: Edge
    }

    @Published private(set) var tip: Tip?
    private var pending: Task<Void, Never>?
    private var pendingID: UUID?

    /// About as long as macOS waits before a tooltip.
    private let delay = Duration.milliseconds(600)

    private init() {}

    func hover(_ tip: Tip) {
        pending?.cancel()
        pendingID = tip.id
        // Moving from one button to the next shows the next name at once,
        // as macOS does once a tooltip is up.
        if self.tip != nil {
            self.tip = tip
            return
        }
        pending = Task { [delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.12)) { self.tip = tip }
        }
    }

    func leave(_ id: UUID) {
        if pendingID == id {
            pending?.cancel()
            pending = nil
            pendingID = nil
        }
        if tip?.id == id {
            withAnimation(.easeOut(duration: 0.12)) { tip = nil }
        }
    }
}

/// Where each named button is, resolved by the layer in its own space: an
/// anchor follows the notch's opening animation, a frame read once didn't.
struct NotchTooltipAnchorKey: PreferenceKey {
    static let defaultValue: [UUID: Anchor<CGRect>] = [:]
    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct NotchTooltipModifier: ViewModifier {
    let text: String
    let edge: Edge
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .anchorPreference(key: NotchTooltipAnchorKey.self, value: .bounds) { [id: $0] }
            .onHover { inside in
                if inside {
                    NotchTooltipCenter.shared.hover(.init(id: id, text: text, edge: edge))
                } else {
                    NotchTooltipCenter.shared.leave(id)
                }
            }
            .onDisappear { NotchTooltipCenter.shared.leave(id) }
            .accessibilityLabel(Text(text))
    }
}

extension View {
    /// Shows `text` beside the view while the pointer rests on it, and reads
    /// it to VoiceOver. Nil leaves the view as it is.
    @ViewBuilder
    func notchTooltip(_ text: String?, edge: Edge = .bottom) -> some View {
        if let text, !text.isEmpty {
            modifier(NotchTooltipModifier(text: text, edge: edge))
        } else {
            self
        }
    }
}

/// Draws the tip over the notch's content. Laid over the whole notch
/// (`overlayPreferenceValue`), so a tip can reach past the header into the
/// page below.
struct NotchTooltipLayer: View {
    let anchors: [UUID: Anchor<CGRect>]
    @ObservedObject private var center = NotchTooltipCenter.shared
    private let gap: CGFloat = 6

    /// About the tip's height, to set it just clear of the button.
    private let tipHeight: CGFloat = 20

    var body: some View {
        GeometryReader { proxy in
            if let tip = center.tip, let anchor = anchors[tip.id] {
                let rect = proxy[anchor]
                placed(label(tip.text).fixedSize(), width: Self.width(of: tip.text),
                       edge: tip.edge, rect: rect, in: proxy.size)
                    .transition(.opacity)
                    .id(tip.id)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The tip beside `rect`: centred under or over it, or, to the side,
    /// in the room between it and the layer's edge.
    @ViewBuilder
    private func placed(_ tip: some View, width: CGFloat, edge: Edge, rect: CGRect, in size: CGSize) -> some View {
        switch edge {
        case .bottom:
            tip.position(x: Self.centreX(rect.midX, width: width, in: size.width),
                         y: rect.maxY + gap + tipHeight / 2)
        case .top:
            tip.position(x: Self.centreX(rect.midX, width: width, in: size.width),
                         y: rect.minY - gap - tipHeight / 2)
        case .leading:
            let room = max(0, rect.minX - gap)
            tip.frame(width: room, height: tipHeight, alignment: .trailing)
                .position(x: room / 2, y: rect.midY)
        case .trailing:
            let start = rect.maxX + gap
            let room = max(0, size.width - start)
            tip.frame(width: room, height: tipHeight, alignment: .leading)
                .position(x: start + room / 2, y: rect.midY)
        }
    }

    private static let fontSize: CGFloat = 11
    private static let horizontalPadding: CGFloat = 7
    /// Kept between a tip and the notch's edge.
    private static let edgeMargin: CGFloat = 8

    /// The tip's width, measured in its own face: a tip centred on a
    /// button near the notch's edge ran past it and was cut off.
    static func width(of text: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        return ceil(textWidth) + horizontalPadding * 2
    }

    /// `x` moved as little as needed to keep a tip `width` wide inside
    /// `0...layerWidth`, short of the margin; centred when it can't fit.
    static func centreX(_ x: CGFloat, width: CGFloat, in layerWidth: CGFloat) -> CGFloat {
        let low = width / 2 + edgeMargin
        let high = layerWidth - width / 2 - edgeMargin
        guard low <= high else { return layerWidth / 2 }
        return min(max(x, low), high)
    }

    private func label(_ text: String) -> some View {
        Self.bubble(Text(text))
    }

    /// The tip's look, for other views that place a tip themselves (the
    /// time over the progress bar).
    static func bubble(_ text: Text) -> some View {
        text
            .font(.system(size: Self.fontSize, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(white: 0.18).opacity(0.96))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
    }
}
