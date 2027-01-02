//
//  StreamingTitleDetailsView.swift
//  DynamicIsland
//
//  The lyrics panel's content while a film or an episode plays on Netflix
//  or Disney+: laid out like the TV app's "About" and "Information"
//  sections, a title block first, then the credits as captioned fields.
//

import SwiftUI

struct StreamingTitleDetailsView: View {
    let info: StreamingTitleInfo
    let accent: Color

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                header

                // The credits first, where they show without scrolling; the
                // synopsis after them.
                if hasCredits {
                    credits
                }

                if let synopsis = info.synopsis, !synopsis.isEmpty {
                    SynopsisText(text: synopsis, accent: accent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id("\(info.service.rawValue)|\(info.title)|\(info.episode ?? "")")
    }

    // MARK: Title block

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(info.title)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)

            if let episode = info.episode {
                Text(episode)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(accent)
                    .lineLimit(2)
            }

            if !metadataLine.isEmpty || info.rating != nil {
                HStack(spacing: 6) {
                    if !metadataLine.isEmpty {
                        Text(metadataLine)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                    if let rating = info.rating, !rating.isEmpty {
                        ratingBadge(rating)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    /// "2016 · Horror · 5 Seasons", as the TV app sets it under a title.
    private var metadataLine: String {
        var parts: [String] = []
        if let year = info.year { parts.append(year) }
        if let genre = info.genres.first { parts.append(genre) }
        if let seasons = info.seasons, seasons > 0 {
            parts.append(seasons == 1
                ? String(localized: "1 Season")
                : String(localized: "\(seasons) Seasons"))
        } else if !info.isSeries {
            parts.append(String(localized: "Film"))
        }
        return parts.joined(separator: " · ")
    }

    /// The age rating in an outlined box, like the TV app's badges.
    private func ratingBadge(_ rating: String) -> some View {
        Text(rating)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white.opacity(0.7))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(.white.opacity(0.45), lineWidth: 0.8)
            )
    }

    // MARK: Credits

    private var hasCredits: Bool {
        !info.cast.isEmpty || !info.directors.isEmpty || !info.creators.isEmpty
            || !info.genres.isEmpty || info.year != nil
    }

    private var credits: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !info.cast.isEmpty {
                field("Starring", info.cast.prefix(6).joined(separator: ", "))
            }
            if !info.directors.isEmpty {
                field(info.directors.count == 1 ? "Director" : "Directors",
                      info.directors.joined(separator: ", "))
            }
            if !info.creators.isEmpty {
                field(info.creators.count == 1 ? "Creator" : "Creators",
                      info.creators.prefix(4).joined(separator: ", "))
            }
            // Short values side by side, as the TV app's information grid.
            if !info.genres.isEmpty || info.year != nil {
                HStack(alignment: .top, spacing: 16) {
                    if !info.genres.isEmpty {
                        field("Genre", info.genres.prefix(3).joined(separator: ", "))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let year = info.year {
                        field("Released", year)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func field(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.5))
            Text(value)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A synopsis cut to a few lines, with "more" to read all of it and "less"
/// to fold it again, as the TV app and the App Store show a description.
/// The button shows only when the text is actually cut.
private struct SynopsisText: View {
    let text: String
    let accent: Color
    private let collapsedLines = 4

    @State private var isExpanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var collapsedHeight: CGFloat = 0

    private var isTruncated: Bool { fullHeight > collapsedHeight + 1 }

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(text)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(isExpanded ? nil : collapsedLines)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Both heights measured off screen, at the same width, to
                // know whether anything is cut.
                .background(alignment: .top) {
                    ZStack {
                        measured(lines: nil) { fullHeight = $0 }
                        measured(lines: collapsedLines) { collapsedHeight = $0 }
                    }
                    .hidden()
                }

            if isTruncated {
                Button(isExpanded ? "less" : "more") {
                    withAnimation(.smooth(duration: 0.25)) { isExpanded.toggle() }
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.semibold))
                .foregroundStyle(accent)
                .accessibilityLabel(isExpanded ? Text("Show Less") : Text("Show More"))
            }
        }
        .onChange(of: text) { _, _ in isExpanded = false }
    }

    private func measured(lines: Int?, update: @escaping (CGFloat) -> Void) -> some View {
        Text(text)
            .font(.callout)
            .lineLimit(lines)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { update(proxy.size.height) }
                    .onChange(of: proxy.size.height) { _, height in update(height) }
            })
    }
}
