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

import SwiftUI

struct HoverButton: View {
    var icon: String
    var iconColor: Color = .white
    var scale: Image.Scale = .medium
    var pressEffect: PressEffect? = nil
    var contentTransition: ContentTransition = .symbolEffect
    /// When set, the button draws an animated skip glyph instead of `icon`:
    /// the chevrons march in this direction the way Apple's do, and the button
    /// itself stays put.
    var skipDirection: SkipTrackGlyph.Direction? = nil
    /// Optical corrections for a symbol whose ink is bigger or sits lower in
    /// its box than its neighbours', so a row of buttons reads as one line.
    /// Nil keeps the text-style size; negative moves the glyph up.
    var iconPointSize: CGFloat? = nil
    var iconOffsetY: CGFloat = 0
    /// What VoiceOver reads and the tooltip says. Nil names the button
    /// after its icon (`defaultLabel`).
    var label: String? = nil
    var action: () -> Void
    
    @State private var isHovering = false
    @State private var pressOffset: CGFloat = 0
    @State private var wiggleAngle: Double = 0
    @State private var wiggleToken: Int = 0
    @State private var skipToken: Int = 0

    var body: some View {
        let size = CGFloat(scale == .large ? 40 : 30)
        
        Button(action: {
            triggerPressEffect()
            action()
        }) {
            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .frame(width: size, height: size)
                .overlay {
                    Capsule()
                        .fill(isHovering ? Color.gray.opacity(0.2) : .clear)
                        .frame(width: size, height: size)
                        .overlay {
                            if let skipDirection {
                                SkipTrackGlyph(
                                    direction: skipDirection,
                                    size: glyphPointSize,
                                    trigger: skipToken
                                )
                                .foregroundStyle(iconColor)
                            } else {
                                let baseImage = Image(systemName: icon)
                                    .foregroundColor(iconColor)
                                    .contentTransition(contentTransition)
                                    .font(iconPointSize.map { .system(size: $0) } ?? (scale == .large ? .largeTitle : .body))
                                    .offset(y: iconOffsetY)

                                if case .wiggle = pressEffect {
                                    if #available(macOS 15.0, *) {
                                        baseImage
                                            .symbolEffect(
                                                .wiggle.byLayer,
                                                options: .nonRepeating,
                                                value: wiggleToken
                                            )
                                    } else {
                                        baseImage
                                    }
                                } else {
                                    baseImage
                                }
                            }
                        }
                }
        }
        .buttonStyle(PlainButtonStyle())
        .modifier(HoverButtonLabel(text: label ?? Self.defaultLabel(icon: icon, skipDirection: skipDirection)))
        .offset(x: pressOffset)
        .rotationEffect(.degrees(wiggleAngle))
        .onHover { hovering in
            withAnimation(.smooth(duration: 0.3)) {
                isHovering = hovering
            }
        }
    }

    /// Point sizes for the two text styles this button draws at, resolved once
    /// rather than on every body evaluation.
    private static let largeGlyphPointSize = NSFont.preferredFont(forTextStyle: .largeTitle).pointSize
    private static let regularGlyphPointSize = NSFont.preferredFont(forTextStyle: .body).pointSize

    /// Point size the skip glyph is drawn at, matched to the text style the
    /// symbol would otherwise use so it sits like the icon it replaces.
    private var glyphPointSize: CGFloat {
        scale == .large ? HoverButton.largeGlyphPointSize : HoverButton.regularGlyphPointSize
    }

    private func triggerPressEffect() {
        // Fires independently of pressEffect: skip buttons don't use one.
        if skipDirection != nil {
            skipToken += 1
        }

        guard let effect = pressEffect else { return }

        switch effect {
        case .nudge(let amount):
            withAnimation(.spring(response: 0.2, dampingFraction: 0.55)) {
                pressOffset = amount
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                    pressOffset = 0
                }
            }
        case .wiggle(let direction):
            guard #available(macOS 14.0, *) else { return }
            wiggleToken += 1
            let angle: Double = direction == .clockwise ? 10 : -10

            withAnimation(.spring(response: 0.18, dampingFraction: 0.5)) {
                wiggleAngle = angle
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                    wiggleAngle = 0
                }
            }
        }
    }

    /// Names the buttons the player draws, by their symbol.
    static func defaultLabel(icon: String, skipDirection: SkipTrackGlyph.Direction?) -> String? {
        if let skipDirection {
            return skipDirection == .forward ? String(localized: "Next") : String(localized: "Previous")
        }
        switch icon {
        case "play.fill": return String(localized: "Play")
        case "pause.fill": return String(localized: "Pause")
        case "stop.fill": return String(localized: "Stop")
        case "forward.fill": return String(localized: "Next")
        case "backward.fill": return String(localized: "Previous")
        case "gobackward.10": return String(localized: "Back 10 Seconds")
        case "goforward.10": return String(localized: "Forward 10 Seconds")
        case "shuffle": return String(localized: "Shuffle")
        case "repeat", "repeat.1": return String(localized: "Repeat")
        case "quote.bubble", "quote.bubble.fill": return String(localized: "Lyrics")
        case "heart", "heart.fill": return String(localized: "Love")
        case "moon.zzz", "moon.zzz.fill": return String(localized: "Sleep Timer")
        case "airplayaudio": return String(localized: "Sound Output")
        default: return nil
        }
    }

    enum PressEffect {
        case nudge(CGFloat)
        case wiggle(WiggleDirection)
    }

    enum WiggleDirection {
        case clockwise
        case counterClockwise
    }
}

/// A tooltip and a VoiceOver label, when the button has a name.
private struct HoverButtonLabel: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        content.notchTooltip(text)
    }
}
