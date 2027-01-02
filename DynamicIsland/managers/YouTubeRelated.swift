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

/// The playlist or mix a YouTube video plays from, whole: the videos
/// already played stay, as on YouTube's own panel.
struct YouTubePlaylist: Equatable, Sendable {
    let id: String
    let title: String
    let videos: [YouTubeRelatedVideo]
    /// Each video's place in the playlist, as YouTube counts it in
    /// `&index=` (from 1), so a click plays that very entry.
    let positions: [Int]
    /// Where the playing video is in `videos`; nil when it isn't listed.
    let currentIndex: Int?

    /// A mix ("RD…") is made by YouTube for each account.
    var isMix: Bool { id.hasPrefix("RD") }
}

/// The playing video's counts, short as YouTube writes them ("1.8B").
/// Any of them may be missing (likes or comments turned off).
struct YouTubeVideoStats: Equatable, Sendable {
    let views: String?
    let likes: String?
    let comments: String?

    var isEmpty: Bool { views == nil && likes == nil && comments == nil }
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

    /// The watch page of `videoID` inside the playlist `playlistID`, so
    /// YouTube keeps playing the playlist after it. Without a valid
    /// playlist ID, the video alone.
    static func watchURL(for videoID: String, playlistID: String?, position: Int? = nil) -> URL {
        guard let playlistID, isPlaylistID(playlistID) else { return watchURL(for: videoID) }
        let index = position.map { $0 > 0 ? "&index=\($0)" : "" } ?? ""
        return URL(string: "https://www.youtube.com/watch?v=\(videoID)&list=\(playlistID)\(index)")!
    }

    /// The playlist or mix a watch page plays from (`list=`), nil without one.
    static func playlistID(fromURL string: String) -> String? {
        guard videoID(fromURL: string) != nil,
              let value = URLComponents(string: string)?.queryItems?.first(where: { $0.name == "list" })?.value,
              isPlaylistID(value) else { return nil }
        return value
    }

    /// Playlist IDs ("PL…", mixes "RD…", "UU…", "WL") use the same
    /// characters as video IDs, in various lengths. Checked before one goes
    /// into a URL or a script.
    static func isPlaylistID(_ value: String) -> Bool {
        (2...64).contains(value.count) && value.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII || scalar == "-" || scalar == "_"
        }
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

    /// The playlist the video plays from, in the same reply, nil without
    /// one. The anonymous reply's mix is YouTube's own; the signed-in
    /// user's differs (see `pagePlaylistJavaScript`).
    static func playlist(from data: Data) -> YouTubePlaylist? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let playlist = dig(root, "contents", "twoColumnWatchNextResults", "playlist", "playlist") as? [String: Any],
              let items = playlist["contents"] as? [[String: Any]] else { return nil }
        var videos: [YouTubeRelatedVideo] = []
        var positions: [Int] = []
        var current: Int?
        let renderers = items.compactMap { $0["playlistPanelVideoRenderer"] as? [String: Any] }
        for (offset, renderer) in renderers.enumerated() {
            guard let video = playlistVideo(renderer) else { continue }
            if renderer["selected"] as? Bool == true, current == nil { current = videos.count }
            let index = dig(renderer, "navigationEndpoint", "watchEndpoint", "index") as? Int
            videos.append(video)
            positions.append(index.map { $0 + 1 } ?? offset + 1)
        }
        if current == nil, let index = playlist["currentIndex"] as? Int {
            current = positions.firstIndex(of: index + 1)
        }
        return YouTubePlaylist(
            id: playlist["playlistId"] as? String ?? "",
            title: playlist["title"] as? String ?? text(playlist["title"]) ?? text(playlist["titleText"]) ?? "",
            videos: videos,
            positions: positions,
            currentIndex: current
        )
    }

    // MARK: The page's own playlist

    /// Reads the playlist panel of the watch page, every entry, as
    /// `{title, items: [{id, i, s, t, c, d}]}` (`i` its `&index=`, `s` true
    /// for the one playing), or "" without a panel. A mix ("RD…") is made
    /// for the signed-in account, so only the page knows the one the user
    /// hears; an anonymous request gets another. The page may hold the
    /// panel twice (beside and below the player): the fuller one is read.
    static let pagePlaylistJavaScript = """
    (() => {
      let best = null;
      for (const panel of document.querySelectorAll('ytd-playlist-panel-renderer')) {
        const items = panel.querySelectorAll('ytd-playlist-panel-video-renderer');
        if (items.length && (!best || items.length > best.items.length)) best = { panel, items };
      }
      if (!best) return '';
      const text = (root, selector) => ((root.querySelector(selector) || {}).textContent || '').trim();
      const out = [];
      for (const item of best.items) {
        const link = item.querySelector('a#wc-endpoint') || item.querySelector('a[href*="watch"]');
        const href = (link && link.getAttribute('href')) || '';
        const match = href.match(/[?&]v=([A-Za-z0-9_-]{11})/);
        if (!match) continue;
        const index = href.match(/[?&]index=([0-9]+)/);
        out.push({ id: match[1], i: index ? Number(index[1]) : 0, s: item.hasAttribute('selected'),
                   t: text(item, '#video-title'), c: text(item, '#byline'),
                   d: text(item, '.ytBadgeShapeText, .ytdThumbnailOverlayTimeStatusRendererText, ytd-thumbnail-overlay-time-status-renderer #text, .yt-badge-shape__text, .badge-shape-wiz__text') });
      }
      return JSON.stringify({ title: text(best.panel, 'h3'), items: out });
    })()
    """

    /// What `pagePlaylistJavaScript` returned, nil when the page had no
    /// playlist panel.
    static func pagePlaylist(fromJSON json: String, playlistID: String) -> YouTubePlaylist? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let items = object["items"] as? [[String: Any]], !items.isEmpty else { return nil }
        var videos: [YouTubeRelatedVideo] = []
        var positions: [Int] = []
        var current: Int?
        for (offset, item) in items.enumerated() {
            guard let id = item["id"] as? String, isVideoID(id),
                  let title = (item["t"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else { continue }
            let duration = (item["d"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if item["s"] as? Bool == true, current == nil { current = videos.count }
            let index = (item["i"] as? Int).flatMap { $0 > 0 ? $0 : nil }
            videos.append(YouTubeRelatedVideo(
                id: id,
                title: title,
                channel: (item["c"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                views: nil,
                published: nil,
                duration: duration?.isEmpty == false ? duration : nil,
                thumbnailURL: URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")
            ))
            positions.append(index ?? offset + 1)
        }
        guard !videos.isEmpty else { return nil }
        return YouTubePlaylist(
            id: playlistID,
            title: (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            videos: videos,
            positions: positions,
            currentIndex: current
        )
    }

    /// A link on the page as accessibility shows it: its address and the
    /// texts inside it (a playlist row holds the title, then the channel).
    struct PageLink: Equatable, Sendable {
        let url: String
        let texts: [String]
    }

    /// The playlist from its rows read through accessibility, where a
    /// browser won't run JavaScript (Dia): each row links to
    /// `watch?v=…&list=<playlistID>&index=N`. The playing entry is the one
    /// at `playingPosition` (the tab's own `&index=`) when it shows
    /// `videoID`, else the first showing it; nil when none does (the page
    /// shows another list). Lengths come from `known` (the fetched lists),
    /// since the page reads them out in words ("4 minutes, 39 seconds").
    static func playlist(fromPageLinks links: [PageLink], videoID: String, playlistID: String,
                         playingPosition: Int?, title: String, known: [YouTubeRelatedVideo]) -> YouTubePlaylist? {
        var rows: [Int: (id: String, texts: [String])] = [:]
        for link in links {
            guard let items = URLComponents(string: link.url)?.queryItems,
                  items.first(where: { $0.name == "list" })?.value == playlistID,
                  let id = items.first(where: { $0.name == "v" })?.value, isVideoID(id),
                  let index = items.first(where: { $0.name == "index" })?.value.flatMap(Int.init) else { continue }
            let texts = link.texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            // The thumbnail and the row link to the same place; the row has the texts.
            if let existing = rows[index], existing.texts.count >= texts.count { continue }
            rows[index] = (id, texts)
        }
        let lengths = Dictionary(known.map { ($0.id, $0.duration) }, uniquingKeysWith: { first, _ in first })
        var videos: [YouTubeRelatedVideo] = []
        var positions: [Int] = []
        for index in rows.keys.sorted() {
            let row = rows[index]!
            guard let rowTitle = row.texts.first else { continue }
            videos.append(YouTubeRelatedVideo(
                id: row.id,
                title: rowTitle,
                channel: row.texts.count > 1 ? row.texts[row.texts.count - 1] : "",
                views: nil,
                published: nil,
                duration: lengths[row.id] ?? nil,
                thumbnailURL: URL(string: "https://i.ytimg.com/vi/\(row.id)/mqdefault.jpg")
            ))
            positions.append(index)
        }
        let atPosition = playingPosition.flatMap { position in
            positions.firstIndex(of: position).flatMap { videos[$0].id == videoID ? $0 : nil }
        }
        guard let current = atPosition ?? videos.firstIndex(where: { $0.id == videoID }) else { return nil }
        return YouTubePlaylist(id: playlistID, title: title, videos: videos, positions: positions, currentIndex: current)
    }

    /// One video of a playlist's panel.
    private static func playlistVideo(_ renderer: [String: Any]) -> YouTubeRelatedVideo? {
        guard let id = renderer["videoId"] as? String, isVideoID(id),
              let title = text(renderer["title"]) else { return nil }
        let overlays = renderer["thumbnailOverlays"] as? [[String: Any]] ?? []
        return YouTubeRelatedVideo(
            id: id,
            title: title,
            channel: text(renderer["shortBylineText"]) ?? text(renderer["longBylineText"]) ?? "",
            views: nil,
            published: nil,
            duration: text(renderer["lengthText"])
                ?? overlays.lazy.compactMap { text(dig($0, "thumbnailOverlayTimeStatusRenderer", "text")) }.first,
            thumbnailURL: bestThumbnail(dig(renderer, "thumbnail", "thumbnails") as? [[String: Any]] ?? [])
        )
    }

    /// The watched video's own counts in the same reply. YouTube sends one
    /// of two shapes: older replies put the likes on the like button and a
    /// short view count ("1.8B") beside the title; newer ones leave the
    /// button empty (filled in later by the page) and have only "453M views".
    /// Both have the exact view count and, in the description's header, the
    /// likes ("20M") just before the views. Comments are on the comments
    /// panel's header. Nil when none of them is there.
    static func videoStats(from data: Data) -> YouTubeVideoStats? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let contents = dig(root, "contents", "twoColumnWatchNextResults", "results", "results", "contents") as? [[String: Any]] ?? []
        let primary = contents.lazy.compactMap { $0["videoPrimaryInfoRenderer"] as? [String: Any] }.first ?? [:]

        // Views: the exact count, written short here, so it reads "453M"
        // whatever the reply's shape, without YouTube's word "views".
        let viewCount = dig(primary, "viewCount", "videoViewCountRenderer") as? [String: Any] ?? [:]
        // `originalViewCount` is often a placeholder "0"; the full count,
        // "23,612 views" or "23 612 zhlédnutí", is read by its digits.
        let original = (viewCount["originalViewCount"] as? String).flatMap(Int.init)
            ?? (viewCount["originalViewCount"] as? Int)
        let exactViews = [original, digits(text(viewCount["viewCount"]))]
            .lazy.compactMap { $0 }.first { $0 > 0 }
        let views = exactViews.map(compactCount)
            ?? text(viewCount["extraShortViewCount"])
            // "453M views": the number alone.
            ?? text(viewCount["shortViewCount"])?.split(separator: " ").first.map(String.init)

        let panels = root["engagementPanels"] as? [[String: Any]] ?? []

        // Likes: on the like button in the older shape ("Like" stands in for
        // the count when the channel hides it)…
        let buttons = dig(primary, "videoActions", "menuRenderer", "topLevelButtons") as? [[String: Any]] ?? []
        let buttonLikes = buttons.lazy.compactMap { button -> String? in
            guard let entity = dig(button, "segmentedLikeDislikeButtonViewModel", "likeCountEntity") as? [String: Any] else { return nil }
            return dig(entity, "likeCountIfIndifferent", "content") as? String
        }.first
        // …and in the description's header in both: the plain factoid before
        // the views one (after it comes the date), found by place, not by its
        // label, which is in the user's language.
        let headerLikes = panels.lazy.compactMap { panel -> String? in
            let items = dig(panel, "engagementPanelSectionListRenderer", "content",
                            "structuredDescriptionContentRenderer", "items") as? [[String: Any]] ?? []
            guard let factoids = items.lazy.compactMap({ dig($0, "videoDescriptionHeaderRenderer", "factoid") as? [[String: Any]] }).first,
                  let viewsAt = factoids.firstIndex(where: { $0["viewCountFactoidRenderer"] != nil }) else { return nil }
            return factoids[..<viewsAt].lazy.compactMap { text(dig($0, "factoidRenderer", "value")) }.first
        }.first
        let likes = [buttonLikes, headerLikes].lazy
            .compactMap { $0 }
            .first { $0.rangeOfCharacter(from: .decimalDigits) != nil }

        let comments = panels.lazy.compactMap { panel -> String? in
            guard let section = panel["engagementPanelSectionListRenderer"] as? [String: Any],
                  section["panelIdentifier"] as? String == "engagement-panel-comments-section" else { return nil }
            return text(dig(section, "header", "engagementPanelTitleHeaderRenderer", "contextualInfo"))
        }.first

        let stats = YouTubeVideoStats(views: views, likes: likes, comments: comments)
        return stats.isEmpty ? nil : stats
    }

    /// The number written in `text` with any grouping ("23,612 views" is
    /// 23612); nil when it has no digits ("No views").
    private static func digits(_ text: String?) -> Int? {
        guard let text else { return nil }
        return Int(String(text.unicodeScalars.filter(CharacterSet.decimalDigits.contains).map(Character.init)))
    }

    /// "453M", "1.8B", "12K", the way YouTube writes counts.
    /// Cut, not rounded, as YouTube does: 1,852,283,136 is "1.8B", not "1.9B";
    /// one decimal only below 10 of a unit.
    static func compactCount(_ value: Int) -> String {
        let units: [(Int, String)] = [(1_000_000_000, "B"), (1_000_000, "M"), (1_000, "K")]
        guard let (size, suffix) = units.first(where: { value >= $0.0 }) else { return String(value) }
        let whole = value / size
        if whole >= 10 { return "\(whole)\(suffix)" }
        let tenth = value % size / (size / 10)
        return tenth == 0 ? "\(whole)\(suffix)" : "\(whole).\(tenth)\(suffix)"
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
        var playlistID: String? { YouTubeRelated.playlistID(fromURL: url) }
        /// The entry of the playlist playing (`&index=`, from 1).
        var playlistPosition: Int? {
            URLComponents(string: url)?.queryItems?.first(where: { $0.name == "index" })?.value.flatMap(Int.init)
        }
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

    /// The tab playing `playingTitle`: the YouTube tab whose title contains
    /// it. Nil when none does, even with a single YouTube tab open: the song
    /// may come from another tab (Spotify's web player, named after the
    /// playlist rather than the song) while the video sits paused.
    static func playingTab(in tabs: [Tab], playingTitle: String) -> Tab? {
        let wanted = normalized(playingTitle)
        guard !wanted.isEmpty else { return nil }
        return tabs.first { $0.videoID != nil && normalized($0.title).contains(wanted) }
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A script pointing the tab that shows `currentVideoID` at `newVideoID`.
    /// Finds the tab again rather than keeping its position, which changes
    /// as windows and tabs move. Returns true when a tab was switched.
    /// Both IDs must pass `isVideoID`, which keeps them safe to embed; a
    /// `playlistID` that doesn't pass `isPlaylistID` is left out.
    static func switchTabScript(bundleIdentifier: String, currentVideoID: String, newVideoID: String,
                                playlistID: String? = nil, position: Int? = nil) -> String? {
        guard isVideoID(currentVideoID), isVideoID(newVideoID) else { return nil }
        return """
        tell application id "\(bundleIdentifier)"
            repeat with w in windows
                try
                    set urls to URL of every tab of w
                    repeat with i from 1 to count of urls
                        set u to item i of urls
                        if u is not missing value and u contains "\(currentVideoID)" then
                            set URL of tab i of w to "\(watchURL(for: newVideoID, playlistID: playlistID, position: position).absoluteString)"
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
