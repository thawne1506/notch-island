//
//  SyncedLyricsList.swift
//  DynamicIsland
//
//  The scrolling, swept lyrics list shared by the notch's lyrics tab and the
//  expanded lock screen player, so the two cannot drift apart in how they
//  decide what a row is or which one is current.
//

import AppKit
import SwiftUI

/// A row in the lyrics list: either a sung line or a stretch of music with no
/// words, which is shown as a note rather than as blank space.
enum LyricRow: Identifiable {
    case line(index: Int, text: String)
    case instrumental(index: Int)

    /// The index into `syncedLyrics` this row is driven by, which is also what
    /// the scroll position and the current-line highlight key off.
    var index: Int {
        switch self {
        case let .line(index, _), let .instrumental(index): return index
        }
    }

    var id: Int { index }
}

enum SyncedLyricsRows {
    /// Gaps shorter than this are breaths between lines, not instrumental
    /// breaks, and showing a note for them would flicker.
    ///
    /// Read from `MusicManager` rather than restated here. The manager decides
    /// whether playback is *in* a break and this decides which rows are drawn
    /// as one; two copies of the number would let the notes on screen and the
    /// state behind them disagree about what counts as a break.
    static var instrumentalGapThreshold: TimeInterval { MusicManager.instrumentalBreakThreshold }

    /// Builds the display rows, inserting an instrumental marker wherever the
    /// track goes long enough without words.
    ///
    /// LRC marks where singing stops with a bare timestamp, so a gap is the
    /// stretch between such a marker and the next line. The run-up to the first
    /// line is treated the same way, which is what covers a song's intro.
    static func rows(for lines: [LyricLine], duration: TimeInterval) -> [LyricRow] {
        var rows: [LyricRow] = []

        // An intro long enough to sit through gets a marker of its own, keyed to
        // -1 -- the index the current line holds before the first line starts.
        // Decided from the first timestamp alone: keying it off "nothing added
        // yet" missed the case where the first entry is itself a qualifying gap
        // marker, which claims the first row and leaves the intro without one.
        if let first = lines.first, first.timestamp >= instrumentalGapThreshold {
            rows.append(.instrumental(index: -1))
        }

        for (index, lyric) in lines.enumerated() {
            let isBlank = lyric.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

            if isBlank {
                let end = index + 1 < lines.count ? lines[index + 1].timestamp : duration
                if end - lyric.timestamp >= instrumentalGapThreshold {
                    rows.append(.instrumental(index: index))
                }
                continue
            }

            rows.append(.line(index: index, text: lyric.text))
        }

        return rows
    }

    /// The sweep pieces of every line that carries its own word timing, by
    /// line index, measured against the same window the sweep's progress is.
    static func timedPieces(for lines: [LyricLine], duration: TimeInterval) -> [Int: [LyricSweepPiece]] {
        var pieces: [Int: [LyricSweepPiece]] = [:]
        for index in lines.indices where lines[index].words != nil {
            pieces[index] = LyricSweepPieces.timed(lineAt: index, in: lines, duration: duration)
        }
        return pieces
    }
}

/// Fixed slots around the existing synchronization index. Missing neighbors stay
/// blank, and gap markers never consume a sung context slot.
enum PinnedLyricsContextRows {
    struct Slot: Equatable {
        let text: String
        let isCurrent: Bool
    }

    static func slots(lines: [LyricLine], duration: TimeInterval, currentIndex: Int,
                      context: PinnedLyricContext) -> [Slot] {
        let rows = SyncedLyricsRows.rows(for: lines, duration: duration)
        // Parallel text at one timestamp belongs to one context slot. Keep the
        // first sung row in source order without guessing its language or
        // removing translations and romanization from the full lyrics panel.
        var timestamps = Set<TimeInterval>()
        let sung = rows.compactMap { row -> (index: Int, timestamp: TimeInterval, text: String)? in
            guard case let .line(index, text) = row,
                  lines[index].isTimed, LyricTextSemantics.isLyric(text),
                  timestamps.insert(lines[index].timestamp).inserted else { return nil }
            return (index, lines[index].timestamp, text)
        }
        let timestamp = lines.indices.contains(currentIndex) ? lines[currentIndex].timestamp : nil
        let radius = context.rawValue / 2
        let previous = Array(sung.filter { row in
            timestamp.map { row.timestamp < $0 } ?? (row.index < currentIndex)
        }.suffix(radius))
        let next = Array(sung.filter { row in
            timestamp.map { row.timestamp > $0 } ?? (row.index > currentIndex)
        }.prefix(radius))
        let current = sung.first { $0.timestamp == timestamp }?.text
        let inGap = rows.contains {
            if case let .instrumental(index) = $0 { return index == currentIndex }
            return false
        }
        let blank = Slot(text: "", isCurrent: false)
        var slots = Array(repeating: blank, count: radius - previous.count)
        slots += previous.map { Slot(text: $0.text, isCurrent: false) }
        slots.append(Slot(text: current ?? (inGap ? "♪" : ""), isCurrent: true))
        slots += next.map { Slot(text: $0.text, isCurrent: false) }
        slots += Array(repeating: blank, count: radius - next.count)
        return slots
    }
}

/// The colours and metrics a host gives the list, so the notch and the lock
/// screen can look like themselves while sharing the behaviour.
struct SyncedLyricsStyle {
    var fontSize: CGFloat = 14
    var currentFontSize: CGFloat?
    var lineSpacing: CGFloat = 8
    var lineLimit: Int = 2
    /// The note glyphs read as decoration rather than as words, so they stay
    /// smaller than the surrounding text.
    var instrumentalFontSize: CGFloat = 12
    var horizontalPadding: CGFloat = 12
    var verticalPadding: CGFloat = 4
    /// Colour a line has already been sung in.
    var sung: Color = .white
    /// Colour the remainder of the current line is drawn in.
    var unsung: Color
    /// Colour every line that is not the current one is drawn in.
    var idle: Color
    /// The host's own accent, at full strength. The gradient highlight runs
    /// from it into `sung` and back, so it needs the colour undimmed rather
    /// than the faded `unsung` the sweep leaves behind it.
    var tint: Color = .white
    /// Shown when the track has no synced lyrics at all.
    var placeholder: String = String(localized: "Show lyrics here")
    /// Weight of every line that is not the current one.
    var idleWeight: Font.Weight = .regular
    /// Weight of the current line.
    var currentWeight: Font.Weight = .semibold
    /// Blur added per row of distance from the current line, capped at
    /// `maxBlur`. 0 keeps every line sharp.
    var blurPerRow: CGFloat = 0
    var maxBlur: CGFloat = 0
    /// Opacity taken away per row of distance from the current line, floored
    /// at `minOpacity`. 0 keeps every line at full opacity.
    var fadePerRow: Double = 0
    var minOpacity: Double = 1
    /// Fades the list out at its top and bottom edges.
    var fadesEdges: Bool = false
    /// Apple Music-style browsing: scrolling the list stops it following the
    /// song for a moment and sharpens every line, and clicking a line plays
    /// from there.
    var isInteractive: Bool = false
}

/// Holds the scroll-wheel monitor, which has to outlive any one body pass.
private final class LyricsScrollMonitor {
    var token: Any?

    func install(_ handler: @escaping (NSEvent) -> Void) {
        remove()
        token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            handler(event)
            return event
        }
    }

    func remove() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }

    deinit { remove() }
}

struct SyncedLyricsList: View {
    @ObservedObject var musicManager = MusicManager.shared
    let style: SyncedLyricsStyle

    @State private var lyrics: [LyricRow] = []
    /// Each word-timed line's sweep pieces by line index, worked out when the
    /// rows are rather than on every frame of the sweep.
    @State private var timedPieces: [Int: [LyricSweepPiece]] = [:]

    /// Set while the reader scrolls through the lyrics: the list stops
    /// following the song and every line is drawn sharp, as in Apple Music.
    @State private var isBrowsing = false
    @State private var browseEndTask: Task<Void, Never>?
    @State private var isHoveringList = false
    @State private var hoveredRow: Int?
    @State private var scrollMonitor = LyricsScrollMonitor()

    /// How long after the last scroll the list goes back to the current line.
    private let browseTimeout: Duration = .seconds(3)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                if lyrics.isEmpty {
                    Text(musicManager.currentLyrics.isEmpty ? style.placeholder : musicManager.currentLyrics)
                        .font(.system(size: style.fontSize, weight: .medium))
                        .foregroundStyle(style.idle)
                        .padding(.horizontal, style.horizontalPadding)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    // Redraw at 30fps while playing so the highlight tracks the music
                    // without stepping line by line, matching the lyric sweep rate.
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !musicManager.isPlaying)) { timeline in
                        let current = musicManager.currentLyricIndex
                        let progress = musicManager.currentLyricSweepProgress(at: timeline.date)
                        let currentPosition = currentRowPosition(for: current)

                        LazyVStack(alignment: .leading, spacing: style.lineSpacing) {
                            ForEach(Array(lyrics.enumerated()), id: \.element.id) { position, row in
                                // Browsing shows every line sharp, so the reader can pick one.
                                let distance = isBrowsing ? 0 : abs(position - currentPosition)
                                // Padding inside the width claim, not outside
                                // it: the other order made each row the full
                                // column wide *plus* its own insets, so long
                                // lines ran off the panel instead of wrapping.
                                lyricRow(row, isCurrent: row.index == current, progress: progress)
                                    .padding(.horizontal, style.horizontalPadding)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .blur(radius: min(style.maxBlur, CGFloat(distance) * style.blurPerRow))
                                    .opacity(max(style.minOpacity, 1 - Double(distance) * style.fadePerRow))
                                    .animation(.smooth(duration: 0.4), value: distance)
                                    .modifier(TappableLyricRow(
                                        isEnabled: style.isInteractive,
                                        isHovered: hoveredRow == row.index,
                                        onHover: { inside in
                                            if inside {
                                                hoveredRow = row.index
                                            } else if hoveredRow == row.index {
                                                hoveredRow = nil
                                            }
                                        },
                                        onTap: { play(from: row) }
                                    ))
                                    .id(row.index)
                            }
                        }
                        .padding(.vertical, style.verticalPadding)
                    }
                }
            }
            .scrollIndicators(.never)
            .mask {
                if style.fadesEdges {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.15),
                            .init(color: .black, location: 0.85),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    Rectangle()
                }
            }
            .onHover { isHoveringList = $0 }
            .onAppear {
                if style.isInteractive {
                    scrollMonitor.install { event in
                        guard isHoveringList,
                              event.scrollingDeltaY != 0 || event.phase == .began else { return }
                        beginBrowsing(proxy)
                    }
                }
                rebuildRows(for: musicManager.syncedLyrics, duration: musicManager.songDuration)
                // Nothing to animate away from: the list has only just appeared.
                DispatchQueue.main.async {
                    scroll(proxy, to: musicManager.currentLyricIndex, animated: false)
                }
            }
            .onDisappear {
                scrollMonitor.remove()
                browseEndTask?.cancel()
                isBrowsing = false
            }
            .onChange(of: musicManager.currentLyricIndex) { _, index in
                // Left where the reader scrolled it until they are done.
                guard !isBrowsing else { return }
                scroll(proxy, to: index, animated: true)
            }
            .onChange(of: playRequest) { _, request in
                guard request != nil else { return }
                endBrowsing(proxy)
            }
            // Inside the reader, not outside it. Out there these two had no
            // proxy to scroll with, so a new track rebuilt the rows underneath
            // a list still parked wherever the last one had scrolled it to.
            .onChange(of: musicManager.syncedLyrics) { _, newLyrics in
                rebuildRows(for: newLyrics, duration: musicManager.songDuration)
                // The rows have to exist before anything can be scrolled to
                // them, and they are only built on the line above.
                DispatchQueue.main.async {
                    scroll(proxy, to: musicManager.currentLyricIndex, animated: false)
                }
            }
            .onChange(of: musicManager.songDuration) { _, duration in
                // Duration closes the last line's window, so a trailing outro is only
                // marked once it is known -- and it can arrive after the lyrics do.
                // It also closes the last line's sweep window.
                rebuildRows(for: musicManager.syncedLyrics, duration: duration)
            }
        }
    }

    /// Where the current line sits among the drawn rows, for the distance
    /// effects. A current index with no row of its own (a short breath between
    /// lines) counts from the last row before it; before the first line, from
    /// the top.
    private func currentRowPosition(for index: Int) -> Int {
        if let exact = lyrics.firstIndex(where: { $0.index == index }) { return exact }
        return lyrics.lastIndex(where: { $0.index < index }) ?? 0
    }

    /// Bumped by a click on a line, so the reader's proxy can go back to
    /// following the song from inside the scroll view.
    @State private var playRequest: UUID?

    private func beginBrowsing(_ proxy: ScrollViewProxy) {
        if !isBrowsing {
            withAnimation(.smooth(duration: 0.25)) { isBrowsing = true }
        }
        browseEndTask?.cancel()
        browseEndTask = Task { @MainActor in
            try? await Task.sleep(for: browseTimeout)
            guard !Task.isCancelled else { return }
            // Still pointing at a line: the reader may be about to click it.
            if hoveredRow != nil {
                beginBrowsing(proxy)
                return
            }
            endBrowsing(proxy)
        }
    }

    private func endBrowsing(_ proxy: ScrollViewProxy) {
        browseEndTask?.cancel()
        browseEndTask = nil
        withAnimation(.smooth(duration: 0.3)) { isBrowsing = false }
        scroll(proxy, to: musicManager.currentLyricIndex, animated: true)
    }

    /// Plays from the start of the clicked line, as Apple Music does.
    private func play(from row: LyricRow) {
        let lines = musicManager.syncedLyrics
        let time: TimeInterval
        if row.index < 0 {
            time = 0
        } else if lines.indices.contains(row.index) {
            time = lines[row.index].timestamp
        } else {
            return
        }
        musicManager.seek(to: max(0, time))
        if !musicManager.isPlaying {
            musicManager.play()
        }
        playRequest = UUID()
    }

    private func rebuildRows(for lines: [LyricLine], duration: TimeInterval) {
        lyrics = SyncedLyricsRows.rows(for: lines, duration: duration)
        timedPieces = SyncedLyricsRows.timedPieces(for: lines, duration: duration)
    }

    /// Brings the row for `index` into view.
    ///
    /// Not every index has a row of its own. A blank LRC marker too short to
    /// count as an instrumental break has none, and neither does -1 -- the
    /// index a track sits at before its first line -- unless the track opens
    /// with an intro long enough to be marked with notes.
    ///
    /// Mid-track a missing row means staying put, because the words on screen
    /// are still the right ones. Before the first line it means going to the
    /// top, and that is the case that was broken: the guard simply gave up, so
    /// whether a new song rewound the list came down to whether it happened to
    /// open with a long enough intro to have earned a marker.
    private func scroll(_ proxy: ScrollViewProxy, to index: Int, animated: Bool) {
        let target: Int?
        if lyrics.contains(where: { $0.index == index }) {
            target = index
        } else if index < 0 {
            target = lyrics.first?.index
        } else {
            target = nil
        }

        guard let target else { return }

        guard animated else {
            proxy.scrollTo(target, anchor: .center)
            return
        }
        withAnimation(.smooth(duration: 0.3)) {
            proxy.scrollTo(target, anchor: .center)
        }
    }

    @ViewBuilder
    private func lyricRow(_ row: LyricRow, isCurrent: Bool, progress: Double) -> some View {
        let size = isCurrent ? (style.currentFontSize ?? style.fontSize) : style.fontSize

        switch row {
        case let .line(index, text):
            // Word by word rather than one sweep across the whole block: a line
            // that wraps used to light its second row level with its first,
            // since a gradient over a two-line Text runs straight down both.
            SweptLyricText(
                text: text,
                fontSize: size,
                weight: isCurrent ? style.currentWeight : style.idleWeight,
                progress: progress,
                isCurrent: isCurrent,
                sung: style.sung,
                unsung: style.unsung,
                idle: style.idle,
                tint: style.tint,
                timedPieces: timedPieces[index]
            )

        case .instrumental:
            swept(isCurrent: isCurrent, progress: progress) {
                InstrumentalBreakNotes(
                    fontSize: style.instrumentalFontSize,
                    weight: isCurrent ? .semibold : .regular
                )
            }
        }
    }

    @ViewBuilder
    private func swept<Content: View>(
        isCurrent: Bool,
        progress: Double,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .lyricSweep(
                progress: progress,
                isCurrent: isCurrent,
                sung: style.sung,
                unsung: style.unsung,
                idle: style.idle
            )
    }
}


/// A lyric line that lights up under the pointer and plays from its start when
/// clicked, like a line in Apple Music's lyrics view.
private struct TappableLyricRow: ViewModifier {
    let isEnabled: Bool
    let isHovered: Bool
    let onHover: (Bool) -> Void
    let onTap: () -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .padding(.vertical, 4)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(isHovered ? 0.1 : 0))
                        .padding(.horizontal, 6)
                }
                .contentShape(Rectangle())
                .onHover { inside in
                    onHover(inside)
                    // set, not push/pop: a row scrolled away under the pointer
                    // never reports its exit, and the stack would be left unbalanced.
                    (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
                }
                .onTapGesture(perform: onTap)
                .animation(.easeOut(duration: 0.15), value: isHovered)
        } else {
            content
        }
    }
}
