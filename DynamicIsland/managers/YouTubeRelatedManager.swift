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

    private var browserBundleIdentifier: String?
    private var cache: [String: (videos: [YouTubeRelatedVideo], stats: YouTubeVideoStats?)] = [:]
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
        guard let output = try? await AppleScriptHelper.execute(script)?.stringValue else {
            // Automation not allowed, or the browser didn't answer.
            deactivate()
            return
        }
        guard !Task.isCancelled else { return }

        let tabs = YouTubeRelated.parseTabs(output)
        guard let tab = YouTubeRelated.playingTab(in: tabs, playingTitle: title),
              let videoID = tab.videoID else {
            deactivate()
            return
        }

        browserBundleIdentifier = bundleIdentifier
        await load(videoID)
    }

    /// Shows the suggestions for `videoID`, from the cache when it has them.
    private func load(_ videoID: String) async {
        if videoID == currentVideoID, case .loaded = state { return }
        currentVideoID = videoID

        if let cached = cache[videoID] {
            stats = cached.stats
            state = .loaded(cached.videos)
            return
        }

        state = .loading
        stats = nil
        let reply = await fetchNext(videoID)
        // Another video may have taken over while this one loaded.
        guard currentVideoID == videoID, !Task.isCancelled else { return }
        stats = reply?.stats
        if let videos = reply?.videos, !videos.isEmpty {
            remember(videos, stats: reply?.stats, for: videoID)
            state = .loaded(videos)
        } else {
            state = .failed
        }
    }

    private func deactivate() {
        state = .inactive
        currentVideoID = nil
        stats = nil
        browserBundleIdentifier = nil
    }

    // MARK: Switching

    /// Points the playing tab at `video`. The list moves on to the new
    /// video's suggestions straight away, without waiting for the browser.
    func play(_ video: YouTubeRelatedVideo) async {
        guard let bundleIdentifier = browserBundleIdentifier,
              let currentVideoID,
              let script = YouTubeRelated.switchTabScript(
                bundleIdentifier: bundleIdentifier,
                currentVideoID: currentVideoID,
                newVideoID: video.id
              ) else { return }

        let switched = (try? await AppleScriptHelper.execute(script))?.booleanValue ?? false
        guard switched else { return }
        await load(video.id)
    }

    // MARK: Network

    /// YouTube's web client endpoint for the watch page's next videos; the
    /// same reply carries the video's own counts.
    private func fetchNext(_ videoID: String) async -> (videos: [YouTubeRelatedVideo], stats: YouTubeVideoStats?)? {
        guard YouTubeRelated.isVideoID(videoID),
              let url = URL(string: "https://www.youtube.com/youtubei/v1/next?prettyPrint=false") else { return nil }

        let locale = Locale.current
        let body: [String: Any] = [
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

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (YouTubeRelated.relatedVideos(from: data), YouTubeRelated.videoStats(from: data))
    }

    private func remember(_ videos: [YouTubeRelatedVideo], stats: YouTubeVideoStats?, for videoID: String) {
        cache[videoID] = (videos, stats)
        cacheOrder.removeAll { $0 == videoID }
        cacheOrder.append(videoID)
        while cacheOrder.count > Self.cacheLimit {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
    }
}
