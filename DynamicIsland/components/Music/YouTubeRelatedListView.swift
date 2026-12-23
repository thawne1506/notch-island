//
//  YouTubeRelatedListView.swift
//  DynamicIsland
//
//  The videos YouTube suggests next, shown in the lyrics panel while a
//  YouTube video plays in a browser. Clicking one plays it in that tab.
//

import SwiftUI

struct YouTubeRelatedListView: View {
    @ObservedObject var manager: YouTubeRelatedManager
    /// The panel's accent, taken from the artwork like the lyrics' tint.
    let accent: Color

    var body: some View {
        switch manager.state {
        case .loaded(let videos):
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(videos) { video in
                        YouTubeRelatedRow(video: video, accent: accent) {
                            Task { await manager.play(video) }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            VStack(spacing: 6) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 18))
                Text("Couldn't load suggestions")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .inactive:
            EmptyView()
        }
    }
}

private struct YouTubeRelatedRow: View {
    let video: YouTubeRelatedVideo
    let accent: Color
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
                    .fill(.white.opacity(isHovering ? 0.1 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(video.title)
        .accessibilityLabel(Text("\(video.title), \(video.channel)"))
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
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if let duration = video.duration {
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
