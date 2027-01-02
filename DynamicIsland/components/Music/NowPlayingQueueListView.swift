//
//  NowPlayingQueueListView.swift
//  DynamicIsland
//
//  The songs that play after the current one, shown in the lyrics panel
//  when its Up Next button is on. Clicking one plays it, as in the app's own
//  Up Next list.
//

import AppKit
import SwiftUI

struct NowPlayingQueueListView: View {
    @ObservedObject var manager: NowPlayingQueueManager
    /// The panel's accent, taken from the artwork like the lyrics' tint.
    let accent: Color
    /// The playing song's title when a click lands, to check the new queue.
    let playingTitle: () -> String

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(manager.upcoming) { item in
                    NowPlayingQueueRow(item: item, accent: accent) {
                        Task { await manager.play(item, thenRefreshFor: playingTitle) }
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 8)
        }
        .scrollIndicators(.never)
    }
}

private struct NowPlayingQueueRow: View {
    let item: NowPlayingQueueItem
    let accent: Color
    let action: () -> Void
    @State private var isHovering = false

    private var subtitle: String {
        [item.artist, item.album].filter { !$0.isEmpty }.joined(separator: " — ")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                artwork
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let duration = item.duration, duration > 0 {
                    Text(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.white.opacity(isHovering ? 0.1 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .notchTooltip(item.title)
        .accessibilityLabel(Text("\(item.title), \(subtitle)"))
        .accessibilityHint(Text("Plays this song now"))
    }

    private var artwork: some View {
        Group {
            if let data = item.artwork, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(0.08))
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
