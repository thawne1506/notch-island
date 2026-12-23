//
//  YouTubeRelated.swift
//  DynamicIsland
//
//  When a YouTube video plays in a browser, the lyrics panel lists the videos
//  YouTube suggests next, and clicking one switches the playing tab to it.
//
//  The tab is found through AppleScript (the browser's own scripting, so only
//  the Automation permission is needed). The list comes from YouTube's web
//  client endpoint, asked for anonymously with just the video ID: it is the
//  watch page's "related" column without the account's personal picks.
//  YouTube has no public API for related videos any more.
//

import Foundation

/// One suggested video.
struct YouTubeRelatedVideo: Identifiable, Equatable, Sendable {
    /// The 11-character video ID.
    let id: String
    let title: String
    let channel: String
    /// Short view count as YouTube writes it ("2.1M").
    let views: String?
    /// How long ago it was published ("8d ago").
    let published: String?
    /// Length as shown on the thumbnail ("38:35").
    let duration: String?
    let thumbnailURL: URL?

    var watchURL: URL { YouTubeRelated.watchURL(for: id) }
}

/// Pure helpers: URLs, YouTube's reply, the browsers' AppleScript.
enum YouTubeRelated {
    // MARK: Video IDs

    /// The video ID of a youtube.com watch page or a youtu.be link, nil for
    /// anything else (YouTube Music, Shorts, channels, other sites).
    static func videoID(fromURL string: String) -> String? {
        guard let components = URLComponents(string: string),
              let host = components.host?.lowercased() else { return nil }
        let candidate: String?
        switch host {
        case "www.youtube.com", "youtube.com", "m.youtube.com":
            guard components.path == "/watch" else { return nil }
            candidate = components.queryItems?.first(where: { $0.name == "v" })?.value
        case "youtu.be":
            candidate = components.path.split(separator: "/").first.map(String.init)
        default:
            return nil
        }
        guard let candidate, isVideoID(candidate) else { return nil }
        return candidate
    }

    /// YouTube video IDs are 11 characters of `A–Z a–z 0–9 - _`. Checked
    /// before an ID goes into a URL or a script.
    static func isVideoID(_ value: String) -> Bool {
        value.count == 11 && value.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII || scalar == "-" || scalar == "_"
        }
    }

    static func watchURL(for videoID: String) -> URL {
        URL(string: "https://www.youtube.com/watch?v=\(videoID)")!
    }

    // MARK: YouTube's reply

    /// The suggested videos in a `youtubei/v1/next` reply, in YouTube's order,
    /// without playlists, mixes or duplicates.
    static func relatedVideos(from data: Data) -> [YouTubeRelatedVideo] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = dig(root, "contents", "twoColumnWatchNextResults", "secondaryResults",
                                "secondaryResults", "results") as? [[String: Any]] else { return [] }

        var videos: [YouTubeRelatedVideo] = []
        var seen = Set<String>()
        func collect(_ items: [[String: Any]]) {
            for item in items {
                if let section = dig(item, "itemSectionRenderer", "contents") as? [[String: Any]] {
                    collect(section)
                    continue
                }
                let video = item["lockupViewModel"].flatMap { ($0 as? [String: Any]).flatMap(lockupVideo) }
                    ?? item["compactVideoRenderer"].flatMap { ($0 as? [String: Any]).flatMap(compactVideo) }
                if let video, seen.insert(video.id).inserted {
                    videos.append(video)
                }
            }
        }
        collect(results)
        return videos
    }

    /// The current layout (2024 on).
    private static func lockupVideo(_ lockup: [String: Any]) -> YouTubeRelatedVideo? {
        guard lockup["contentType"] as? String == "LOCKUP_CONTENT_TYPE_VIDEO",
              let id = lockup["contentId"] as? String, isVideoID(id),
              let metadata = dig(lockup, "metadata", "lockupMetadataViewModel") as? [String: Any],
              let title = dig(metadata, "title", "content") as? String else { return nil }

        let rows = dig(metadata, "metadata", "contentMetadataViewModel", "metadataRows") as? [[String: Any]] ?? []
        let rowTexts: [[String]] = rows.map { row in
            (row["metadataParts"] as? [[String: Any]] ?? []).compactMap { dig($0, "text", "content") as? String }
        }
        let channel = rowTexts.first?.first ?? ""
        let details = rowTexts.dropFirst().first ?? []

        let thumbnail = dig(lockup, "contentImage", "thumbnailViewModel") as? [String: Any]
        let sources = dig(thumbnail ?? [:], "image", "sources") as? [[String: Any]] ?? []
        let overlays = thumbnail?["overlays"] as? [[String: Any]] ?? []
        let duration = overlays.lazy
            .compactMap { dig($0, "thumbnailBottomOverlayViewModel", "badges") as? [[String: Any]] }
            .flatMap { $0 }
            .compactMap { dig($0, "thumbnailBadgeViewModel", "text") as? String }
            .first

        return YouTubeRelatedVideo(
            id: id,
            title: title,
            channel: channel,
            views: details.count > 1 ? details.first : nil,
            published: details.last,
            duration: duration,
            thumbnailURL: bestThumbnail(sources)
        )
    }

    /// The layout before 2024, still served to some clients.
    private static func compactVideo(_ renderer: [String: Any]) -> YouTubeRelatedVideo? {
        guard let id = renderer["videoId"] as? String, isVideoID(id),
              let title = text(renderer["title"]) else { return nil }
        let sources = dig(renderer, "thumbnail", "thumbnails") as? [[String: Any]] ?? []
        return YouTubeRelatedVideo(
            id: id,
            title: title,
            channel: text(renderer["longBylineText"]) ?? text(renderer["shortBylineText"]) ?? "",
            views: text(renderer["shortViewCountText"]) ?? text(renderer["viewCountText"]),
            published: text(renderer["publishedTimeText"]),
            duration: text(renderer["lengthText"]),
            thumbnailURL: bestThumbnail(sources)
        )
    }

    /// The largest thumbnail, sharp on a Retina screen at the row's size.
    private static func bestThumbnail(_ sources: [[String: Any]]) -> URL? {
        let largest = sources.max { ($0["width"] as? Int ?? 0) < ($1["width"] as? Int ?? 0) }
        guard var url = largest?["url"] as? String else { return nil }
        if url.hasPrefix("//") { url = "https:" + url }
        return URL(string: url)
    }

    /// YouTube's two text shapes: `{simpleText}` and `{runs: [{text}]}`.
    private static func text(_ value: Any?) -> String? {
        guard let object = value as? [String: Any] else { return nil }
        if let simple = object["simpleText"] as? String { return simple }
        let runs = (object["runs"] as? [[String: Any]])?.compactMap { $0["text"] as? String }
        return runs.flatMap { $0.isEmpty ? nil : $0.joined() }
    }

    private static func dig(_ object: [String: Any], _ path: String...) -> Any? {
        var current: Any? = object
        for key in path {
            current = (current as? [String: Any])?[key]
        }
        return current
    }

    // MARK: Browsers

    enum BrowserKind: Equatable {
        /// Safari, and Zigzag which follows its dictionary, name a tab's title `name`.
        case safari
        /// Chrome and the browsers built on it name it `title`.
        case chromium
    }

    /// The browsers whose tabs can be read and changed through AppleScript.
    /// Firefox, and Zen built on it, have no such scripting.
    static func browserKind(for bundleIdentifier: String?) -> BrowserKind? {
        switch bundleIdentifier {
        case "com.apple.Safari", "com.apple.SafariTechnologyPreview", "wang.zigao.zigzag":
            return .safari
        case "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
             "company.thebrowser.Browser", "company.thebrowser.dia", "com.brave.Browser", "com.microsoft.edgemac",
             "com.vivaldi.Vivaldi", "org.chromium.Chromium":
            return .chromium
        default:
            return nil
        }
    }

    /// A browser tab showing a YouTube video.
    struct Tab: Equatable {
        let url: String
        let title: String
        var videoID: String? { YouTubeRelated.videoID(fromURL: url) }
    }

    /// A script listing the browser's YouTube tabs as `url<TAB>title` lines,
    /// front window first. Reads every tab's URL in one call per window, and
    /// a title only for YouTube tabs, to stay quick with many tabs open.
    static func listTabsScript(bundleIdentifier: String, kind: BrowserKind) -> String {
        let titleProperty = kind == .safari ? "name" : "title"
        return """
        tell application id "\(bundleIdentifier)"
            set out to ""
            repeat with w in windows
                try
                    set urls to URL of every tab of w
                    repeat with i from 1 to count of urls
                        set u to item i of urls
                        if u is not missing value and (u contains "youtube.com/watch" or u contains "youtu.be/") then
                            set out to out & u & (character id 9) & (\(titleProperty) of tab i of w) & (character id 10)
                        end if
                    end repeat
                end try
            end repeat
            return out
        end tell
        """
    }

    static func parseTabs(_ output: String) -> [Tab] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard let url = parts.first, !url.isEmpty else { return nil }
            return Tab(url: String(url), title: parts.count > 1 ? String(parts[1]) : "")
        }
    }

    /// The tab playing `playingTitle`: the one whose title contains it (a tab
    /// reads "(2) Title - YouTube"), else the only YouTube tab. Nil when it
    /// can't be told which tab plays, so the panel keeps the lyrics.
    static func playingTab(in tabs: [Tab], playingTitle: String) -> Tab? {
        let videoTabs = tabs.filter { $0.videoID != nil }
        let wanted = normalized(playingTitle)
        if !wanted.isEmpty, let match = videoTabs.first(where: { normalized($0.title).contains(wanted) }) {
            return match
        }
        return videoTabs.count == 1 ? videoTabs.first : nil
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A script pointing the tab that shows `currentVideoID` at `newVideoID`.
    /// Finds the tab again rather than keeping its position, which changes
    /// as windows and tabs move. Returns true when a tab was switched.
    /// Both IDs must pass `isVideoID`, which keeps them safe to embed.
    static func switchTabScript(bundleIdentifier: String, currentVideoID: String, newVideoID: String) -> String? {
        guard isVideoID(currentVideoID), isVideoID(newVideoID) else { return nil }
        return """
        tell application id "\(bundleIdentifier)"
            repeat with w in windows
                try
                    set urls to URL of every tab of w
                    repeat with i from 1 to count of urls
                        set u to item i of urls
                        if u is not missing value and u contains "\(currentVideoID)" then
                            set URL of tab i of w to "\(watchURL(for: newVideoID).absoluteString)"
                            return true
                        end if
                    end repeat
                end try
            end repeat
            return false
        end tell
        """
    }
}
