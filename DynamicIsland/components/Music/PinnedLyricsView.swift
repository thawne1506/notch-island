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
import Defaults
import SwiftUI

/// Height-only padding plus an overlay: lyrics never report an intrinsic width
/// to the closed notch's stack. Keep this invariant when changing rendering.
struct PinnedLyricsModifier: ViewModifier {
    @ObservedObject private var musicManager = MusicManager.shared
    @Default(.pinnedLyricContext) private var context
    let isVisible: Bool
    let isContentHidden: Bool

    private var tint: Color {
        Defaults[.playerColorTinting]
            ? Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.6)
            : .gray
    }

    func body(content: Content) -> some View {
        let height = PinnedLyricsView.reservedHeight(isEligible: isVisible,
            availability: musicManager.lyricsAvailability, context: context)
        content
            .padding(.bottom, height)
            .overlay(alignment: .bottom) {
                if height > 0 {
                    lyricRows
                        .opacity(isContentHidden ? 0 : 1)
                        .accessibilityHidden(isContentHidden)
                }
            }
            .animation(.smooth(duration: 0.28), value: height)
    }

    private var lyricRows: some View {
        let slots = PinnedLyricsContextRows.slots(lines: musicManager.syncedLyrics,
            duration: musicManager.songDuration, currentIndex: musicManager.currentLyricIndex,
            context: context)
        // The current line's word timing, once per update rather than per
        // frame -- and only when the slot shows that very line.
        let currentText = slots.first { $0.isCurrent }?.text ?? ""
        let currentPieces = LyricSweepPieces.timed(
            lineAt: musicManager.currentLyricIndex,
            in: musicManager.syncedLyrics,
            duration: musicManager.songDuration,
            showing: currentText
        )
        // Measured in the face the row is drawn in, so the edge lands on the
        // glyph being sung. The measurement is cached per text and face.
        let currentTrack = LyricSweepTrack(
            pieces: currentPieces,
            text: currentText,
            fontSize: PinnedLyricsView.fontSize,
            weight: .medium
        )
        return TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !musicManager.isPlaying || isContentHidden)) { timeline in
            VStack(spacing: 0) {
                ForEach(slots.indices, id: \.self) { index in
                    let slot = slots[index]
                    Text(slot.text)
                        .font(.system(size: PinnedLyricsView.fontSize, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .contentTransition(.opacity)
                        .lyricSweep(
                            // One Text, one gradient: put its edge on the
                            // timed word being sung when the line has them.
                            progress: LyricSweepTrack.progress(
                                slot.isCurrent ? currentTrack : nil,
                                pieces: slot.isCurrent ? currentPieces : nil,
                                at: musicManager.currentLyricSweepProgress(at: timeline.date)
                            ),
                            isCurrent: slot.isCurrent,
                            sung: .white,
                            unsung: tint.opacity(0.55),
                            idle: .white.opacity(0.45)
                        )
                        .frame(height: PinnedLyricsView.rowHeight)
                }
            }
            .animation(.smooth(duration: 0.18), value: slots)
        }
        .padding(.horizontal, 10)
        .frame(height: PinnedLyricsView.rowHeight * CGFloat(context.rawValue))
        .padding(.bottom, PinnedLyricsView.gap)
        .clipped()
    }
}

/// The title of the video or film playing, in the pinned lyrics' place and
/// face, one line. Same invariant: height only, the text an overlay.
struct PinnedVideoTitleModifier: ViewModifier {
    let line: String?
    let isContentHidden: Bool

    func body(content: Content) -> some View {
        content
            .padding(.bottom, PinnedLyricsView.videoTitleHeight(line: line))
            .overlay(alignment: .bottom) {
                if let line {
                    ScrollingLine(text: line, fontSize: PinnedLyricsView.fontSize, isPaused: isContentHidden)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(height: PinnedLyricsView.rowHeight)
                        .padding(.horizontal, 10)
                        .padding(.bottom, PinnedLyricsView.gap)
                        .opacity(isContentHidden ? 0 : 1)
                        .accessibilityHidden(isContentHidden)
                }
            }
            .animation(.smooth(duration: 0.28), value: line)
    }
}

/// One line that, when too long for its room, runs left without stopping,
/// like a cinema's marquee: the title, a gap, the title again, round and
/// round. It rests once at the start so the beginning can be read. Short
/// text stays still and centred.
struct ScrollingLine: View {
    let text: String
    let fontSize: CGFloat
    var isPaused = false

    /// When the current text started running.
    @State private var start = Date()

    /// Points a second, about a reading pace.
    static let speed: CGFloat = 28
    /// Between the end of the title and its next copy.
    static let gap: CGFloat = 36
    /// Held still at first, so the start can be read.
    static let firstRest: TimeInterval = 1.5
    private static let fade: CGFloat = 8

    private var textWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    var body: some View {
        GeometryReader { geometry in
            let scrolls = ScrollingLine.overflow(textWidth: textWidth, room: geometry.size.width - Self.fade * 2) > 0
            Group {
                if scrolls {
                    TimelineView(.animation(paused: isPaused)) { timeline in
                        HStack(spacing: Self.gap) {
                            label
                            label
                        }
                        .fixedSize()
                        .padding(.leading, Self.fade)
                        .offset(x: ScrollingLine.offset(
                            elapsed: timeline.date.timeIntervalSince(start) - Self.firstRest,
                            cycle: textWidth + Self.gap))
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
                    .mask(edgeFade)
                } else {
                    label
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
            .onChange(of: text) { _, _ in start = Date() }
        }
        .clipped()
    }

    private var label: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .medium))
            .lineLimit(1)
            .fixedSize()
    }

    /// How far the text runs past its room; 0 when it fits.
    static func overflow(textWidth: CGFloat, room: CGFloat) -> CGFloat {
        room > 0 ? max(0, textWidth - room) : 0
    }

    /// Where the running text sits `elapsed` seconds in: it moves left at
    /// `speed` and, once a whole title and gap (`cycle`) has passed, is
    /// back where it began, the next copy now in the first one's place.
    static func offset(elapsed: TimeInterval, cycle: CGFloat) -> CGFloat {
        guard elapsed > 0, cycle > 0 else { return 0 }
        return -(CGFloat(elapsed) * speed).truncatingRemainder(dividingBy: cycle)
    }

    /// Both ends soften, where the text comes in and goes out.
    private var edgeFade: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: Self.fade)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: Self.fade)
        }
    }
}

extension View {
    func pinnedLyrics(isVisible: Bool, isContentHidden: Bool = false) -> some View {
        modifier(PinnedLyricsModifier(isVisible: isVisible, isContentHidden: isContentHidden))
    }

    func pinnedVideoTitle(_ line: String?, isContentHidden: Bool = false) -> some View {
        modifier(PinnedVideoTitleModifier(line: line, isContentHidden: isContentHidden))
    }
}

enum PinnedLyricsView {
    static let fontSize: CGFloat = 10
    static let gap: CGFloat = 4
    static let rowHeight: CGFloat = {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        return (font.ascender - font.descender + font.leading).rounded(.up) + 1
    }()

    static func videoTitleHeight(line: String?) -> CGFloat {
        line == nil ? 0 : rowHeight + gap
    }

    /// What to show under the closed notch while a video plays in a browser
    /// or a web app: a film's or episode's name when it was looked up,
    /// otherwise the video's own title. Nil for anything else, and while
    /// timed lyrics are there to show instead.
    static func videoTitleLine(streaming: StreamingTitleInfo?, songTitle: String,
                               bundleIdentifier: String?, availability: LyricsAvailability) -> String? {
        guard availability != .timed,
              let bundleIdentifier, StreamingTitle.canPlayStreaming(bundleIdentifier) else { return nil }
        if let streaming, streaming.title == songTitle {
            return streaming.closedNotchLine
        }
        let title = songTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        // Netflix names every title "Netflix" until it's looked up.
        guard !title.isEmpty, !StreamingService.allNames.contains(title) else { return nil }
        return title
    }

    static func shouldReserve(lyricsEnabled: Bool, pinEnabled: Bool,
                              surfaceEligible: Bool, availability: LyricsAvailability) -> Bool {
        lyricsEnabled && pinEnabled && surfaceEligible && availability == .timed
    }

    /// Deliberately takes no current index, current text, or HUD state.
    static func reservedHeight(isEligible: Bool, availability: LyricsAvailability,
                               context: PinnedLyricContext) -> CGFloat {
        isEligible && availability == .timed ? rowHeight * CGFloat(context.rawValue) + gap : 0
    }
}
