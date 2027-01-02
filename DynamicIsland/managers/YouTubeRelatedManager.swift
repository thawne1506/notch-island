//
//  YouTubeRelatedManager.swift
//  DynamicIsland
//
//  Finds the YouTube tab that is playing, fetches what YouTube suggests next,
//  and switches the tab when a suggestion is clicked. Runs only while the
//  lyrics panel is on screen (the panel calls `refresh`), never in the
//  background. See `YouTubeRelated` for the parsing and scripts.
//

import AppKit
import Defaults
import Foundation

@MainActor
final class YouTubeRelatedManager: ObservableObject {
    static let shared = YouTubeRelatedManager()

    enum State: Equatable {
        /// Nothing from YouTube is playing: the panel shows lyrics.
        case inactive
        case loading
        case loaded([YouTubeRelatedVideo])
        /// YouTube is playing but its list couldn't be fetched.
        case failed
    }

    @Published private(set) var state: State = .inactive
    /// The video the playing tab shows.
    @Published private(set) var currentVideoID: String?
    /// The playing video's views, likes and comments, shown between the
    /// progress bar's times.
    @Published private(set) var stats: YouTubeVideoStats?
    /// The playlist or mix the video plays from, whole; nil without one.
    @Published private(set) var playlist: YouTubePlaylist?

    /// The panel's two lists, switched with its segmented control while a
    /// playlist plays; without one there is only Related.
    enum Section: Hashable {
        case playlist
        case related
    }

    /// Which list the panel shows; kept while the app runs.
    @Published var section: Section = .playlist
    /// The playlist was read from the page, so a mix is the user's own.
    @Published private(set) var playlistFromPage = false

    /// A mix fetched anonymously: YouTube makes each account its own, so
    /// the page may list other videos (the browser wouldn't let the page
    /// be read: JavaScript from Apple Events off and no Accessibility).
    var playlistMayDiffer: Bool {
        playlist?.isMix == true && !playlistFromPage
    }

    /// The playlist or mix the playing tab plays from, and the entry.
    private var currentPlaylistID: String?
    private var currentPlaylistPosition: Int?
    private var browserBundleIdentifier: String?
    private var cache: [String: Reply] = [:]
    private var cacheOrder: [String] = []
    private static let cacheLimit = 12

    /// No cookies or stored data: the request carries only the video ID.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    /// Whether the panel should show the list instead of lyrics.
    var isActive: Bool { state != .inactive }

    private init() {}

    private struct Reply {
        let videos: [YouTubeRelatedVideo]
        let playlist: YouTubePlaylist?
        let stats: YouTubeVideoStats?
    }

    // MARK: Refresh

    /// Works out whether `bundleIdentifier` plays a YouTube video titled
    /// `title`, and loads its suggestions. Called when the panel appears and
    /// whenever the track changes while it shows.
    func refresh(bundleIdentifier: String?, title: String) async {
        guard Defaults[.showYouTubeRelatedVideos],
              let bundleIdentifier,
              let kind = YouTubeRelated.browserKind(for: bundleIdentifier),
              NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty == false
        else {
            deactivate()
            return
        }

        // AppleScript would launch a browser that isn't running; checked above.
        let script = YouTubeRelated.listTabsScript(bundleIdentifier: bundleIdentifier, kind: kind)
        // Moving to another video, Now Playing may name it a moment before
        // the tab's title does: while YouTube shows, look again a few times
        // before going back to lyrics.
        let attempts = isActive ? 5 : 1
        for attempt in 1...attempts {
            guard let output = try? await AppleScriptHelper.execute(script)?.stringValue else {
                // Automation not allowed, or the browser didn't answer.
                deactivate()
                return
            }
            guard !Task.isCancelled else { return }

            if let tab = YouTubeRelated.playingTab(in: YouTubeRelated.parseTabs(output), playingTitle: title),
               let videoID = tab.videoID {
                browserBundleIdentifier = bundleIdentifier
                currentPlaylistPosition = tab.playlistPosition
                await load(videoID, playlistID: tab.playlistID)
                if tab.playlistID != nil, !Task.isCancelled {
                    await readPagePlaylist(bundleIdentifier: bundleIdentifier, kind: kind, videoID: videoID)
                }
                return
            }
            if attempt < attempts {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
            }
        }
        deactivate()
    }

    /// Shows the suggestions and what plays next for `videoID` in
    /// `playlistID`, from the cache when it has them.
    private func load(_ videoID: String, playlistID: String?) async {
        if videoID == currentVideoID, playlistID == currentPlaylistID, case .loaded = state {
            followPlayingEntry(videoID)
            return
        }
        if playlistID != currentPlaylistID { playlistFromPage = false }
        currentVideoID = videoID
        currentPlaylistID = playlistID
        let key = Self.cacheKey(videoID, playlistID)

        if let cached = cache[key] {
            show(cached)
            return
        }

        state = .loading
        stats = nil
        if !playlistFromPage { playlist = nil }
        let reply = await fetchNext(videoID, playlistID: playlistID)
        // Another video may have taken over while this one loaded.
        guard currentVideoID == videoID, currentPlaylistID == playlistID, !Task.isCancelled else { return }
        guard let reply, !reply.videos.isEmpty || reply.playlist?.videos.isEmpty == false else {
            stats = reply?.stats
            state = .failed
            return
        }
        remember(reply, for: key)
        show(reply)
    }

    private func show(_ reply: Reply) {
        stats = reply.stats
        // The page's list, once read, stays while the same playlist plays,
        // its playing entry moved along; it is read again right after.
        if playlistFromPage, let videoID = currentVideoID {
            followPlayingEntry(videoID)
        } else {
            playlist = reply.playlist
        }
        state = .loaded(reply.videos)
    }

    /// Marks `videoID` as the one playing in the playlist already shown:
    /// the entry at the tab's `&index=` when it shows the video, else the
    /// first one that does.
    private func followPlayingEntry(_ videoID: String) {
        guard let current = playlist else { return }
        let atPosition = currentPlaylistPosition.flatMap { position in
            current.positions.firstIndex(of: position).flatMap { current.videos[$0].id == videoID ? $0 : nil }
        }
        let index = atPosition ?? current.videos.firstIndex { $0.id == videoID }
        guard index != current.currentIndex else { return }
        playlist = YouTubePlaylist(id: current.id, title: current.title, videos: current.videos,
                                   positions: current.positions, currentIndex: index)
    }

    private static func cacheKey(_ videoID: String, _ playlistID: String?) -> String {
        "\(videoID)|\(playlistID ?? "")"
    }

    private func deactivate() {
        state = .inactive
        currentVideoID = nil
        currentPlaylistID = nil
        currentPlaylistPosition = nil
        stats = nil
        playlist = nil
        playlistFromPage = false
        browserBundleIdentifier = nil
    }

    /// Takes Up Next from the page itself: a mix is made for the signed-in
    /// account, so the one fetched anonymously differs. Through JavaScript
    /// where the browser allows it, else through accessibility (Dia never
    /// runs JavaScript from Apple Events), which sees the tab on screen in
    /// each window. Failing both, the fetched list stays, which matches
    /// for ordinary playlists.
    private func readPagePlaylist(bundleIdentifier: String, kind: YouTubeRelated.BrowserKind, videoID: String) async {
        let script = StreamingTitle.netflixJavaScriptScript(
            bundleIdentifier: bundleIdentifier, kind: kind,
            javaScript: YouTubeRelated.pagePlaylistJavaScript,
            urlFragment: "v=\(videoID)")
        guard let playlistID = currentPlaylistID else { return }
        let fetchedTitle = playlist?.title ?? ""
        if let json = try? await AppleScriptHelper.execute(script)?.stringValue, !json.isEmpty,
           let page = YouTubeRelated.pagePlaylist(fromJSON: json, playlistID: playlistID) {
            guard currentVideoID == videoID, !Task.isCancelled else { return }
            playlist = YouTubePlaylist(id: page.id, title: page.title.isEmpty ? fetchedTitle : page.title,
                                       videos: page.videos, positions: page.positions,
                                       currentIndex: page.currentIndex)
            playlistFromPage = true
            return
        }

        guard !Task.isCancelled else { return }
        let links = await Self.playlistLinks(bundleIdentifier: bundleIdentifier, playlistID: playlistID)
        var known = playlist?.videos ?? []
        if case .loaded(let related) = state { known += related }
        guard let page = YouTubeRelated.playlist(fromPageLinks: links, videoID: videoID, playlistID: playlistID,
                                                 playingPosition: currentPlaylistPosition,
                                                 title: fetchedTitle, known: known),
              currentVideoID == videoID, !Task.isCancelled else { return }
        playlist = page
        playlistFromPage = true
    }

    /// The links into `playlistID` on the pages the browser's windows show,
    /// with the texts inside each, read through accessibility.
    nonisolated private static func playlistLinks(bundleIdentifier: String, playlistID: String) async -> [YouTubeRelated.PageLink] {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first
        else { return [] }
        let pid = app.processIdentifier
        let marker = "list=\(playlistID)"
        return await Task.detached(priority: .utility) {
            let root = AXUIElementCreateApplication(pid)
            // Chromium builds its accessibility tree only when asked.
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            var links: [YouTubeRelated.PageLink] = []
            var visited = 0
            func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
                var value: AnyObject?
                AXUIElementCopyAttributeValue(element, name as CFString, &value)
                return value
            }
            func children(_ element: AXUIElement) -> [AXUIElement] {
                value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            }
            func texts(in element: AXUIElement, depth: Int) -> [String] {
                guard depth < 12 else { return [] }
                if value(element, kAXRoleAttribute) as? String == kAXStaticTextRole {
                    return [(value(element, kAXValueAttribute) as? String) ?? ""]
                }
                return children(element).flatMap { texts(in: $0, depth: depth + 1) }
            }
            // A page of a few thousand elements takes about 0.15 s; the caps
            // keep an unusually large one from holding on.
            func walk(_ element: AXUIElement, depth: Int) {
                visited += 1
                guard depth < 60, visited < 30_000 else { return }
                if value(element, kAXRoleAttribute) as? String == "AXLink",
                   let url = (value(element, kAXURLAttribute) as? URL)?.absoluteString, url.contains(marker) {
                    links.append(YouTubeRelated.PageLink(url: url, texts: texts(in: element, depth: 0)))
                    return
                }
                children(element).forEach { walk($0, depth: depth + 1) }
            }
            (value(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).forEach { walk($0, depth: 0) }
            return links
        }.value
    }

    // MARK: Switching

    /// Points the playing tab at `video`, a related one: it leaves the
    /// playlist, as clicking one on YouTube does. The lists move on to the
    /// new video straight away, without waiting for the browser.
    func play(_ video: YouTubeRelatedVideo) async {
        await switchTab(to: video.id, playlistID: nil, position: nil)
    }

    /// Plays the playlist's entry at `index` (in `playlist.videos`), staying
    /// in the playlist so YouTube goes on through it.
    func playPlaylistEntry(at index: Int) async {
        guard let playlist, playlist.videos.indices.contains(index), index != playlist.currentIndex else { return }
        await switchTab(to: playlist.videos[index].id, playlistID: playlist.id, position: playlist.positions[index])
    }

    private func switchTab(to videoID: String, playlistID: String?, position: Int?) async {
        guard let bundleIdentifier = browserBundleIdentifier,
              let currentVideoID,
              let script = YouTubeRelated.switchTabScript(
                bundleIdentifier: bundleIdentifier,
                currentVideoID: currentVideoID,
                newVideoID: videoID,
                playlistID: playlistID,
                position: position
              ) else { return }

        let switched = (try? await AppleScriptHelper.execute(script))?.booleanValue ?? false
        guard switched else { return }
        currentPlaylistPosition = position
        await load(videoID, playlistID: playlistID)
    }

    // MARK: Network

    /// YouTube's web client endpoint for the watch page's next videos; the
    /// same reply carries the video's own counts.
    private func fetchNext(_ videoID: String, playlistID: String?) async -> Reply? {
        guard YouTubeRelated.isVideoID(videoID),
              let url = URL(string: "https://www.youtube.com/youtubei/v1/next?prettyPrint=false") else { return nil }

        let locale = Locale.current
        var body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB",
                    "clientVersion": "2.20251201.01.00",
                    "hl": locale.language.languageCode?.identifier ?? "en",
                    "gl": locale.region?.identifier ?? "US"
                ]
            ],
            "videoId": videoID
        ]
        if let playlistID, YouTubeRelated.isPlaylistID(playlistID) {
            body["playlistId"] = playlistID
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Reply(
            videos: YouTubeRelated.relatedVideos(from: data),
            playlist: YouTubeRelated.playlist(from: data),
            stats: YouTubeRelated.videoStats(from: data)
        )
    }

    private func remember(_ reply: Reply, for videoID: String) {
        cache[videoID] = reply
        cacheOrder.removeAll { $0 == videoID }
        cacheOrder.append(videoID)
        while cacheOrder.count > Self.cacheLimit {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
    }
}
