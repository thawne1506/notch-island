//
//  YouTubeMusicQueueListView.swift
//  DynamicIsland
//
//  YouTube Music's queue beside the player, in the shape of Apple Music's
//  Up Next: what it plays from, then every track, the one playing marked
//  and scrolled into view.
//

import SwiftUI

struct YouTubeMusicQueueListView: View {
    @ObservedObject var manager: YouTubeMusicQueueManager
    let accent: Color

    var body: some View {
        if let queue = manager.queue {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if !queue.source.isEmpty {
                            Label(queue.source, systemImage: "dot.radiowaves.left.and.right")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                                .padding(.bottom, 4)
                        }
                        ForEach(Array(queue.tracks.enumerated()), id: \.offset) { index, track in
                            YouTubeMusicQueueRow(track: track, artwork: manager.artwork(for: track), accent: accent,
                                                 isPlaying: index == queue.currentIndex) {
                                Task { await manager.play(at: index) }
                            }
                            .id(index)
                            // Artwork for rows as they come into view.
                            .task { await manager.resolve(track) }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.never)
                .onAppear { scroll(proxy, to: queue.currentIndex, animated: false) }
                .onChange(of: queue.currentIndex) { _, index in scroll(proxy, to: index, animated: true) }
                .onChange(of: queue.tracks.count) { _, _ in scroll(proxy, to: manager.queue?.currentIndex, animated: false) }
            }
        }
    }

    /// Brings the playing track to the top, the one before it still showing.
    private func scroll(_ proxy: ScrollViewProxy, to index: Int?, animated: Bool) {
        guard let index else { return }
        let target = max(0, index - 1)
        if animated {
            withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(target, anchor: .top) }
        } else {
            proxy.scrollTo(target, anchor: .top)
        }
    }
}

private struct YouTubeMusicQueueRow: View {
    let track: YouTubeMusicTrack
    let artwork: URL?
    let accent: Color
    let isPlaying: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                artworkView
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !track.artist.isEmpty {
                        Text(track.artist)
                            .font(.system(size: 10.5))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let duration = track.duration, !isPlaying {
                    Text(duration)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.white.opacity(isPlaying ? 0.14 : isHovering ? 0.1 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The playing row stays lit (a click on it does nothing: `play(at:)` skips it).
        .onHover { isHovering = $0 }
        .notchTooltip(track.title)
        .accessibilityLabel(Text("\(track.title), \(track.artist)"))
        .accessibilityHint(Text("Plays this song now"))
        .accessibilityAddTraits(isPlaying ? .isSelected : [])
    }

    private var placeholder: some View {
        Image(systemName: "music.note")
            .font(.system(size: 13))
            .foregroundStyle(.white.opacity(0.4))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.08))
    }

    private var artworkView: some View {
        ZStack {
            AsyncImage(url: artwork, transaction: Transaction(animation: .smooth(duration: 0.25))) { phase in
                if let image = phase.image {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    placeholder
                }
            }
            if isPlaying {
                Color.black.opacity(0.55)
                Image(systemName: "waveform")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolEffect(.pulse, options: .repeating)
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
