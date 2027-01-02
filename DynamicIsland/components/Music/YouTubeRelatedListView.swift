//
//  YouTubeRelatedListView.swift
//  DynamicIsland
//
//  What YouTube plays next (the rest of the playlist, or Autoplay's pick)
//  and the videos it suggests, shown in the lyrics panel while a YouTube
//  video plays in a browser. Clicking one plays it in that tab.
//

import SwiftUI

struct YouTubeRelatedListView: View {
    @ObservedObject var manager: YouTubeRelatedManager
    /// The panel's accent, taken from the artwork like the lyrics' tint.
    let accent: Color

    var body: some View {
        switch manager.state {
        case .loaded(let related):
            if manager.section == .playlist, let playlist = manager.playlist, !playlist.videos.isEmpty {
                playlistList(playlist)
            } else if related.isEmpty {
                placeholder("rectangle.stack", "No related videos")
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(related) { video in
                            YouTubeRelatedRow(video: video, accent: accent, isPlaying: false) {
                                Task { await manager.play(video) }
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.never)
            }
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            placeholder("wifi.exclamationmark", "Couldn't load suggestions")
        case .inactive:
            EmptyView()
        }
    }

    /// The whole playlist, played entries included, like YouTube's own
    /// panel: the one playing is marked and kept in view, scrolled to as
    /// the panel opens and whenever the playlist moves on.
    private func playlistList(_ playlist: YouTubePlaylist) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    Label {
                        Text(playlist.title)
                            .lineLimit(1)
                    } icon: {
                        Image(systemName: playlist.isMix ? "music.note.list" : "list.bullet.rectangle")
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.horizontal, 6)
                    .padding(.bottom, 2)
                    .help(playlist.title)
                    .opacity(playlist.title.isEmpty ? 0 : 1)

                    if manager.playlistMayDiffer {
                        Text("YouTube makes each account its own mix, so yours may list other videos.")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.4))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 6)
                            .padding(.bottom, 2)
                    }

                    ForEach(Array(playlist.videos.enumerated()), id: \.offset) { index, video in
                        YouTubeRelatedRow(video: video, accent: accent, isPlaying: index == playlist.currentIndex) {
                            Task { await manager.playPlaylistEntry(at: index) }
                        }
                        .id(index)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)
            .onAppear { scroll(proxy, to: playlist.currentIndex, animated: false) }
            .onChange(of: playlist.currentIndex) { _, index in scroll(proxy, to: index, animated: true) }
            .onChange(of: playlist.videos.count) { _, _ in scroll(proxy, to: playlist.currentIndex, animated: false) }
        }
    }

    /// Brings the playing entry into view near the top, with the one before
    /// it still showing above.
    private func scroll(_ proxy: ScrollViewProxy, to index: Int?, animated: Bool) {
        guard let index else { return }
        let target = max(0, index - 1)
        // A moment's wait: on first appearance the rows aren't laid out yet.
        DispatchQueue.main.async {
            if animated {
                withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(target, anchor: .top) }
            } else {
                proxy.scrollTo(target, anchor: .top)
            }
        }
    }

    private func placeholder(_ symbol: String, _ message: LocalizedStringKey) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 18))
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white.opacity(0.5))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct YouTubeRelatedRow: View {
    let video: YouTubeRelatedVideo
    let accent: Color
    /// The playlist's entry playing now: highlighted, with a moving
    /// waveform on its thumbnail, as Apple Music marks the song playing.
    let isPlaying: Bool
    let action: () -> Void
    @State private var isHovering = false

    private var details: String {
        [video.views.map { String(localized: "\($0) views") }, video.published]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                thumbnail
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(video.channel)
                        .font(.system(size: 10.5))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                    if !details.isEmpty {
                        Text(details)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.white.opacity(isPlaying ? 0.14 : isHovering ? 0.1 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(video.title)
        .accessibilityLabel(Text("\(video.title), \(video.channel)"))
        .accessibilityAddTraits(isPlaying ? .isSelected : [])
        .accessibilityHint(Text("Plays this video in the browser tab"))
    }

    private var thumbnail: some View {
        AsyncImage(url: video.thumbnailURL) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                Color.white.opacity(0.08)
            }
        }
        .frame(width: 64, height: 36)
        .overlay {
            if isPlaying {
                ZStack {
                    Color.black.opacity(0.55)
                    // Pulses rather than lighting bar by bar: always legible.
                    Image(systemName: "waveform")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .symbolEffect(.pulse, options: .repeating)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if !isPlaying, let duration = video.duration {
                Text(duration)
                    .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .padding(2)
            }
        }
    }
}
