//
//  YouTubeMusicQueue.swift
//  DynamicIsland
//
//  YouTube Music's queue ("Up next") while it plays in a browser, for the
//  Up Next list beside the player, as Apple Music's. Read from the page
//  itself, the signed-in user's own queue: through JavaScript from Apple
//  Events where the browser allows it, else through Accessibility (Dia).
//  A track is played by clicking it in the page where JavaScript runs;
//  otherwise it is looked up by name on YouTube Music (anonymously) and the
//  tab is pointed at it within the same radio or playlist.
//

import AppKit
import ApplicationServices
import Defaults
import Foundation

/// One track of the queue.
struct YouTubeMusicTrack: Equatable, Sendable {
    let title: String
    let artist: String
    /// As the page shows it ("3:18").
    let duration: String?
    /// Known when the page was read through JavaScript.
    let videoID: String?
    let thumbnailURL: URL?
}

/// The queue as the page shows it.
struct YouTubeMusicQueueSnapshot: Equatable, Sendable {
    /// What it plays from ("Falling In Love radio").
    let source: String
    let tracks: [YouTubeMusicTrack]
    /// The track playing; nil when the page marks none.
    let currentIndex: Int?
}

/// Pure helpers: the page's addresses, its queue, the search.
enum YouTubeMusicQueue {
    /// A YouTube Music player page.
    static func isPlayerPage(_ url: String) -> Bool {
        guard let components = URLComponents(string: url) else { return false }
        return components.host?.lowercased() == "music.youtube.com" && components.path == "/watch"
    }

    /// The radio or playlist the page plays (`list=`).
    static func listID(fromURL url: String) -> String? {
        guard let value = URLComponents(string: url)?.queryItems?.first(where: { $0.name == "list" })?.value,
              YouTubeRelated.isPlaylistID(value) else { return nil }
        return value
    }

    /// A YouTube Music player page for `videoID` in `listID`.
    static func playerURL(videoID: String, listID: String?) -> URL? {
        guard YouTubeRelated.isVideoID(videoID) else { return nil }
        var address = "https://music.youtube.com/watch?v=\(videoID)"
        if let listID, YouTubeRelated.isPlaylistID(listID) { address += "&list=\(listID)" }
        return URL(string: address)
    }

    // MARK: JavaScript

    /// Reads the queue as `{title, items: [{t, a, d, id, s, img}]}`, or "".
    /// A track shown in two versions (song and video) has the second
    /// hidden under `#counterpart-renderer`: only the one shown is read.
    static let readJavaScript = """
    (() => {
      const queue = document.querySelector('ytmusic-player-queue');
      if (!queue) return '';
      const items = [...queue.querySelectorAll('ytmusic-player-queue-item')]
        .filter(item => !item.closest('#counterpart-renderer'));
      const text = (root, selector) => ((root.querySelector(selector) || {}).textContent || '').trim();
      const out = items.map(item => {
        const data = item.data || (item.__data && item.__data.data) || {};
        const img = item.querySelector('img');
        const state = item.getAttribute('play-button-state');
        return { t: text(item, '.song-title'), a: text(item, '.byline'), d: text(item, '.duration'),
                 id: data.videoId || '', s: item.hasAttribute('selected') || state === 'playing' || state === 'paused',
                 img: (img && img.src) || '' };
      });
      const header = document.querySelector('ytmusic-queue-header-renderer');
      return JSON.stringify({ title: header ? text(header, '.subtitle') : '', items: out });
    })()
    """

    /// Clicks the queue's track at `index` (as `readJavaScript` counts them).
    static func playJavaScript(index: Int) -> String {
        """
        (() => {
          const queue = document.querySelector('ytmusic-player-queue');
          if (!queue) return 'false';
          const items = [...queue.querySelectorAll('ytmusic-player-queue-item')]
            .filter(item => !item.closest('#counterpart-renderer'));
          const item = items[\(max(0, index))];
          if (!item) return 'false';
          (item.querySelector('ytmusic-play-button-renderer') || item.querySelector('.song-title') || item).click();
          return 'true';
        })()
        """
    }

    static func queue(fromJSON json: String) -> YouTubeMusicQueueSnapshot? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let items = object["items"] as? [[String: Any]] else { return nil }
        var tracks: [YouTubeMusicTrack] = []
        var current: Int?
        for item in items {
            guard let title = (item["t"] as? String).map(trimmed), !title.isEmpty else { continue }
            if item["s"] as? Bool == true, current == nil { current = tracks.count }
            let duration = (item["d"] as? String).map(trimmed)
            let id = (item["id"] as? String).flatMap { YouTubeRelated.isVideoID($0) ? $0 : nil }
            let image = (item["img"] as? String).flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil }
            tracks.append(YouTubeMusicTrack(title: title, artist: (item["a"] as? String).map(trimmed) ?? "",
                                            duration: duration?.isEmpty == false ? duration : nil,
                                            videoID: id, thumbnailURL: image))
        }
        guard !tracks.isEmpty else { return nil }
        return YouTubeMusicQueueSnapshot(source: (object["title"] as? String).map(trimmed) ?? "",
                                         tracks: tracks, currentIndex: current)
    }

    // MARK: Accessibility

    /// A queue row as accessibility shows it. `playLabel` is its thumbnail
    /// button's, "Play <title>" on every row but the one playing, which
    /// reads "Pause <title>" (in the page's language).
    struct AXRow: Equatable, Sendable {
        let title: String
        let artist: String
        let duration: String?
        let playLabel: String
    }

    /// The queue from its rows. The playing row is the one whose button's
    /// verb no other row shares; failing that, the first titled like
    /// `playingTitle`.
    static func queue(fromRows rows: [AXRow], source: String, playingTitle: String) -> YouTubeMusicQueueSnapshot? {
        let rows = rows.filter { !$0.title.isEmpty }
        guard !rows.isEmpty else { return nil }
        let verbs = rows.map { row -> String in
            let label = row.playLabel
            guard label.hasSuffix(row.title) else { return label }
            return trimmed(String(label.dropLast(row.title.count)))
        }
        var counts: [String: Int] = [:]
        verbs.forEach { counts[$0, default: 0] += 1 }
        var current: Int?
        if rows.count > 2, counts.count == 2,
           let lone = counts.first(where: { $0.value == 1 })?.key, !lone.isEmpty {
            current = verbs.firstIndex(of: lone)
        }
        if current == nil {
            let wanted = folded(playingTitle)
            current = rows.firstIndex { folded($0.title) == wanted }
        }
        let tracks = rows.map {
            YouTubeMusicTrack(title: $0.title, artist: $0.artist, duration: $0.duration, videoID: nil, thumbnailURL: nil)
        }
        return YouTubeMusicQueueSnapshot(source: source, tracks: tracks, currentIndex: current)
    }

    // MARK: Search

    /// The song search's body (YouTube Music's web client, songs only).
    static func searchBody(query: String) -> [String: Any] {
        let locale = Locale.current
        return [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": "1.20251201.01.00",
                    "hl": locale.language.languageCode?.identifier ?? "en",
                    "gl": locale.region?.identifier ?? "US"
                ]
            ],
            "query": query,
            "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA=="
        ]
    }

    /// A track found by the song search: its video and artwork.
    struct SearchMatch: Equatable, Sendable {
        let videoID: String
        let thumbnailURL: URL?
    }

    /// The search result that is `track`: the same title and length, else
    /// the same title, else nil (rather than play or show a remix).
    static func match(inSearch data: Data, for track: YouTubeMusicTrack) -> SearchMatch? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var results: [(id: String, title: String, details: String, thumbnail: URL?)] = []
        func walk(_ value: Any) {
            if let object = value as? [String: Any] {
                if let item = object["musicResponsiveListItemRenderer"] as? [String: Any],
                   let id = (item["playlistItemData"] as? [String: Any])?["videoId"] as? String,
                   YouTubeRelated.isVideoID(id) {
                    let columns = (item["flexColumns"] as? [[String: Any]] ?? []).map { column -> String in
                        let runs = ((column["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]
                            as? [String: Any])?["runs"] as? [[String: Any]] ?? []
                        return runs.compactMap { $0["text"] as? String }.joined()
                    }
                    let thumbnails = ((((item["thumbnail"] as? [String: Any])?["musicThumbnailRenderer"]
                        as? [String: Any])?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]) ?? []
                    let thumbnail = (thumbnails.last?["url"] as? String)
                        .flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil }
                    results.append((id, columns.first ?? "", columns.dropFirst().first ?? "", thumbnail))
                    return
                }
                object.values.forEach(walk)
            } else if let array = value as? [Any] {
                array.forEach(walk)
            }
        }
        walk(root)
        let title = folded(track.title)
        let sameTitle = results.filter { folded($0.title) == title }
        let exact = track.duration.flatMap { duration in
            sameTitle.first(where: { $0.details.hasSuffix(" " + duration) || $0.details == duration })
        }
        guard let found = exact ?? sameTitle.first else { return nil }
        return SearchMatch(videoID: found.id, thumbnailURL: found.thumbnail)
    }

    /// The key a track's search result is kept under.
    static func searchKey(_ track: YouTubeMusicTrack) -> String {
        folded(track.title) + "\u{1F}" + folded(track.artist)
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func folded(_ text: String) -> String {
        trimmed(text).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

/// Reads the queue while the player's panel shows and plays a track from it.
@MainActor
final class YouTubeMusicQueueManager: ObservableObject {
    static let shared = YouTubeMusicQueueManager()

    /// Nil when YouTube Music isn't what plays.
    @Published private(set) var queue: YouTubeMusicQueueSnapshot?
    /// Up Next shows in place of the lyrics; kept while the app runs.
    @Published var showsQueue = false
    /// Tracks looked up by name, for the artwork (and video) the page
    /// doesn't give through Accessibility; by `YouTubeMusicQueue.searchKey`.
    @Published private(set) var found: [String: YouTubeMusicQueue.SearchMatch] = [:]
    private var looking: Set<String> = []

    private var bundleIdentifier: String?
    private var kind: YouTubeRelated.BrowserKind?
    private var pageURL: String?
    /// The page answered JavaScript, so a track is played by a click in it.
    private var readByJavaScript = false

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    private init() {}

    /// Reads the queue if `bundleIdentifier` plays YouTube Music and its
    /// queue holds `playingTitle`.
    func refresh(bundleIdentifier: String?, playingTitle: String) async {
        guard let bundleIdentifier,
              let kind = YouTubeRelated.browserKind(for: bundleIdentifier),
              !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty,
              let tabs = try? await AppleScriptHelper.execute(
                YouTubeRelated.listTabsScript(bundleIdentifier: bundleIdentifier, kind: kind))?.stringValue,
              let page = YouTubeRelated.parseTabs(tabs).first(where: { YouTubeMusicQueue.isPlayerPage($0.url) })
        else {
            clear()
            return
        }
        guard !Task.isCancelled else { return }

        var snapshot: YouTubeMusicQueueSnapshot?
        var byJavaScript = false
        let script = StreamingTitle.netflixJavaScriptScript(
            bundleIdentifier: bundleIdentifier, kind: kind,
            javaScript: YouTubeMusicQueue.readJavaScript, urlFragment: "music.youtube.com/watch")
        if let json = try? await AppleScriptHelper.execute(script)?.stringValue, !json.isEmpty {
            snapshot = YouTubeMusicQueue.queue(fromJSON: json)
            byJavaScript = snapshot != nil
        }
        if snapshot == nil {
            let read = await Self.readRows(bundleIdentifier: bundleIdentifier)
            snapshot = YouTubeMusicQueue.queue(fromRows: read.rows, source: read.source, playingTitle: playingTitle)
        }
        guard !Task.isCancelled else { return }

        // Something else may play while YouTube Music sits open.
        let wanted = YouTubeMusicQueue.folded(playingTitle)
        guard let snapshot, snapshot.tracks.contains(where: { YouTubeMusicQueue.folded($0.title) == wanted }) else {
            clear()
            return
        }
        self.bundleIdentifier = bundleIdentifier
        self.kind = kind
        pageURL = page.url
        readByJavaScript = byJavaScript
        if queue != snapshot { queue = snapshot }
    }

    private func clear() {
        if queue != nil { queue = nil }
        bundleIdentifier = nil
        kind = nil
        pageURL = nil
        readByJavaScript = false
    }

    /// Plays the queue's track at `index`: a click in the page, or the
    /// track looked up by name and opened in the same tab and radio.
    func play(at index: Int) async {
        guard let queue, queue.tracks.indices.contains(index), index != queue.currentIndex,
              let bundleIdentifier, let kind else { return }
        let track = queue.tracks[index]
        MusicManager.shared.beginTrackChangeFromElsewhere()

        if readByJavaScript {
            let script = StreamingTitle.netflixJavaScriptScript(
                bundleIdentifier: bundleIdentifier, kind: kind,
                javaScript: YouTubeMusicQueue.playJavaScript(index: index), urlFragment: "music.youtube.com/watch")
            if (try? await AppleScriptHelper.execute(script)?.stringValue) == "true" { return }
        }

        // Without JavaScript (Dia): focus the row's play button through
        // Accessibility and press Return, which plays it inside the page.
        // Pointing the tab elsewhere reloads it, and YouTube Music then asks
        // "Leave music.youtube.com?".
        if await Self.pressRow(bundleIdentifier: bundleIdentifier, index: index, title: track.title) { return }

        let id: String?
        if let known = track.videoID ?? found[YouTubeMusicQueue.searchKey(track)]?.videoID {
            id = known
        } else {
            id = await lookUp(track)?.videoID
        }
        guard let id, let url = YouTubeMusicQueue.playerURL(videoID: id, listID: pageURL.flatMap(YouTubeMusicQueue.listID)),
              let pageURL else { return }
        let escapedPage = StreamingTitle.appleScriptString(pageURL)
        let escapedURL = StreamingTitle.appleScriptString(url.absoluteString)
        let script = """
        tell application id "\(bundleIdentifier)"
            repeat with w in windows
                try
                    set urls to URL of every tab of w
                    repeat with i from 1 to count of urls
                        if item i of urls is \(escapedPage) then
                            set URL of tab i of w to \(escapedURL)
                            return true
                        end if
                    end repeat
                end try
            end repeat
            return false
        end tell
        """
        _ = try? await AppleScriptHelper.execute(script)
    }

    /// The artwork of `track`, the page not giving it: looked up once, as
    /// its row comes into view.
    func artwork(for track: YouTubeMusicTrack) -> URL? {
        track.thumbnailURL ?? found[YouTubeMusicQueue.searchKey(track)]?.thumbnailURL
    }

    func resolve(_ track: YouTubeMusicTrack) async {
        let key = YouTubeMusicQueue.searchKey(track)
        guard track.thumbnailURL == nil, found[key] == nil, !looking.contains(key) else { return }
        looking.insert(key)
        defer { looking.remove(key) }
        if let match = await lookUp(track) {
            found[key] = match
            // Kept for the session, a few hundred tracks at most.
            if found.count > 500 { found.removeAll() }
        }
    }

    /// The track, found by a song search for its title and artist.
    private func lookUp(_ track: YouTubeMusicTrack) async -> YouTubeMusicQueue.SearchMatch? {
        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/search?prettyPrint=false") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.httpBody = try? JSONSerialization.data(
            withJSONObject: YouTubeMusicQueue.searchBody(query: "\(track.title) \(track.artist)"))
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return YouTubeMusicQueue.match(inSearch: data, for: track)
    }

    // MARK: Accessibility

    /// Plays the queue's row at `index` by focusing its play button and
    /// sending Return to the browser. Chromium offers no press action on
    /// the page's elements and ignores mouse clicks posted to its process,
    /// but honours a key on the focused element, in the background too.
    /// The key goes only once the browser reports that button focused, so
    /// it can't land in a field of another window.
    nonisolated private static func pressRow(bundleIdentifier: String, index: Int, title: String) async -> Bool {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first
        else { return false }
        let pid = app.processIdentifier
        return await Task.detached(priority: .userInitiated) {
            let root = AXUIElementCreateApplication(pid)
            func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
                var value: AnyObject?
                AXUIElementCopyAttributeValue(element, name as CFString, &value)
                return value
            }
            func children(_ element: AXUIElement) -> [AXUIElement] {
                value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            }
            func classes(_ element: AXUIElement) -> [String] {
                value(element, "AXDOMClassList") as? [String] ?? []
            }
            var contents: AXUIElement?
            var visited = 0
            func find(_ element: AXUIElement, depth: Int) {
                visited += 1
                guard contents == nil, depth < 70, visited < 40_000 else { return }
                if value(element, "AXDOMIdentifier") as? String == "contents",
                   classes(element).contains("ytmusic-player-queue") {
                    contents = element
                    return
                }
                children(element).forEach { find($0, depth: depth + 1) }
            }
            (value(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).forEach { find($0, depth: 0) }
            guard let contents else { return false }
            let items = children(contents)
            guard !items.isEmpty else { return false }

            func playButton(_ element: AXUIElement, depth: Int) -> AXUIElement? {
                guard depth < 12 else { return nil }
                if value(element, kAXRoleAttribute) as? String == kAXButtonRole,
                   classes(element).contains("ytmusic-item-thumbnail-overlay-renderer") {
                    return element
                }
                for child in children(element) {
                    if let found = playButton(child, depth: depth + 1) { return found }
                }
                return nil
            }
            // The row must still be the track clicked: the queue may have
            // moved since the notch read it. Its place first, then by title.
            let wanted = YouTubeMusicQueue.folded(title)
            func matches(_ button: AXUIElement) -> Bool {
                guard let label = value(button, kAXDescriptionAttribute) as? String else { return false }
                return YouTubeMusicQueue.folded(label).hasSuffix(wanted)
            }
            let order = (items.indices.contains(index) ? [index] : []) + items.indices.filter { $0 != index }
            guard let button = order.lazy.compactMap({ playButton(items[$0], depth: 0) }).first(where: matches)
            else { return false }

            guard AXUIElementSetAttributeValue(button, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
            else { return false }
            try? await Task.sleep(for: .milliseconds(150))
            guard let focused = value(root, kAXFocusedUIElementAttribute),
                  CFGetTypeID(focused) == AXUIElementGetTypeID(),
                  CFEqual(focused, button)
            else { return false }
            let returnKey: CGKeyCode = 36
            for isDown in [true, false] {
                CGEvent(keyboardEventSource: nil, virtualKey: returnKey, keyDown: isDown)?.postToPid(pid)
                try? await Task.sleep(for: .milliseconds(40))
            }
            return true
        }.value
    }

    /// The queue's rows and what it plays from, on the YouTube Music page
    /// the browser's windows show.
    nonisolated private static func readRows(bundleIdentifier: String) async -> (rows: [YouTubeMusicQueue.AXRow], source: String) {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first
        else { return ([], "") }
        let pid = app.processIdentifier
        return await Task.detached(priority: .utility) {
            let root = AXUIElementCreateApplication(pid)
            // Chromium builds its accessibility tree only when asked.
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
                var value: AnyObject?
                AXUIElementCopyAttributeValue(element, name as CFString, &value)
                return value
            }
            func children(_ element: AXUIElement) -> [AXUIElement] {
                value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            }
            func classes(_ element: AXUIElement) -> [String] {
                value(element, "AXDOMClassList") as? [String] ?? []
            }
            func texts(_ element: AXUIElement, depth: Int = 0) -> [String] {
                guard depth < 10 else { return [] }
                if value(element, kAXRoleAttribute) as? String == kAXStaticTextRole {
                    return [(value(element, kAXValueAttribute) as? String) ?? ""]
                }
                return children(element).flatMap { texts($0, depth: depth + 1) }
            }

            var contents: AXUIElement?
            var source = ""
            var visited = 0
            func find(_ element: AXUIElement, depth: Int) {
                visited += 1
                guard contents == nil, depth < 70, visited < 40_000 else { return }
                let names = classes(element)
                if names.contains("subtitle"), names.contains("ytmusic-queue-header-renderer") {
                    source = texts(element).joined(separator: " ")
                }
                if value(element, "AXDOMIdentifier") as? String == "contents", names.contains("ytmusic-player-queue") {
                    contents = element
                    return
                }
                children(element).forEach { find($0, depth: depth + 1) }
            }
            (value(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).forEach { find($0, depth: 0) }
            guard let contents else { return ([], source) }

            let rows = children(contents).map { item -> YouTubeMusicQueue.AXRow in
                var title = "", artist = "", duration: String?, label = ""
                func collect(_ element: AXUIElement, depth: Int) {
                    guard depth < 12 else { return }
                    let names = classes(element)
                    if names.contains("song-title") { title = texts(element).joined() ; return }
                    if names.contains("byline") { artist = texts(element).joined(); return }
                    if names.contains("duration") { duration = texts(element).joined(); return }
                    if value(element, kAXRoleAttribute) as? String == kAXButtonRole,
                       names.contains("ytmusic-item-thumbnail-overlay-renderer") {
                        label = (value(element, kAXDescriptionAttribute) as? String) ?? ""
                        return
                    }
                    children(element).forEach { collect($0, depth: depth + 1) }
                }
                collect(item, depth: 0)
                let cleanDuration = duration?.trimmingCharacters(in: .whitespacesAndNewlines)
                return YouTubeMusicQueue.AXRow(
                    title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                    artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
                    duration: cleanDuration?.isEmpty == false ? cleanDuration : nil,
                    playLabel: label.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return (rows, source.trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }
}
