//
//  StreamingTitleManager.swift
//  DynamicIsland
//
//  Names the film or episode playing on Netflix or Disney+ in a browser,
//  with its poster, in place of the bare "Netflix" macOS reports, and holds
//  the details the lyrics panel shows for it. Runs only when the playing
//  track changes in a scriptable browser. See `StreamingTitle` for the
//  parsing and sources.
//

import AppKit
import Defaults
import Foundation

@MainActor
final class StreamingTitleManager: ObservableObject {
    static let shared = StreamingTitleManager()

    /// What plays now, or nil when no Netflix or Disney+ tab plays.
    @Published private(set) var info: StreamingTitleInfo?

    /// Netflix tells macOS neither the position nor the length, and ignores
    /// its seek commands, so both go through JavaScript in the tab, which
    /// the browser must allow first. True once it has refused.
    @Published private(set) var needsJavaScriptPermission = false

    /// A web app (Safari's "Add to Dock") plays, and its page can be read
    /// only with the Accessibility permission, which the app lacks.
    @Published private(set) var needsAccessibility = false
    private var accessibilityWait: Task<Void, Never>?

    /// The browser whose tab plays `info`.
    /// `kind` is nil for a web app (Safari's "Add to Dock", a Chrome app),
    /// which takes no scripts: its page is read through accessibility.
    private var player: (bundle: String, kind: YouTubeRelated.BrowserKind?)?
    private var clock: Task<Void, Never>?
    /// The Netflix episode or film the tab played when last read.
    private var playingWatchID: String?

    /// The playing track the lookup was made for (bundle and title as macOS
    /// reports them), so a late reply for an earlier one is dropped.
    private var source: (bundle: String, title: String)?
    private var lookup: Task<Void, Never>?
    private var cache: [String: (info: StreamingTitleInfo, artwork: NSImage?)] = [:]

    /// No cookies or stored data: requests carry only the title or its id.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            "Accept-Language": "en-US,en;q=0.9",
        ]
        return URLSession(configuration: configuration)
    }()

    private init() {}

    /// Called when the playing track changes. Looks the title up when a
    /// browser plays, and clears it otherwise.
    func playbackChanged(bundleIdentifier: String?, title: String) {
        lookup?.cancel()
        guard Defaults[.showStreamingTitleDetails],
              let bundleIdentifier,
              StreamingTitle.canPlayStreaming(bundleIdentifier),
              !title.isEmpty,
              !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
        else {
            clear()
            return
        }

        let kind = YouTubeRelated.browserKind(for: bundleIdentifier)
        source = (bundleIdentifier, title)
        lookup = Task { [weak self] in
            await self?.resolve(bundleIdentifier: bundleIdentifier, kind: kind, title: title)
        }
    }

    func clear() {
        lookup?.cancel()
        lookup = nil
        clock?.cancel()
        clock = nil
        source = nil
        player = nil
        needsJavaScriptPermission = false
        accessibilityWait?.cancel()
        accessibilityWait = nil
        if needsAccessibility { needsAccessibility = false }
        playingWatchID = nil
        if info != nil { info = nil }
        MusicManager.shared.applyStreamingTitle(nil, artwork: nil)
    }

    // MARK: Lookup

    private func resolve(bundleIdentifier: String, kind: YouTubeRelated.BrowserKind?, title: String) async {
        let tabs: [StreamingTitle.Tab]
        if let kind {
            // AppleScript would launch a browser that isn't running; checked by the caller.
            let script = StreamingTitle.listTabsScript(bundleIdentifier: bundleIdentifier, kind: kind)
            guard let output = try? await AppleScriptHelper.execute(script)?.stringValue,
                  !Task.isCancelled else {
                if !Task.isCancelled { clear() }
                return
            }
            tabs = StreamingTitle.parseTabs(output)
        } else {
            guard AXIsProcessTrusted() else {
                waitForAccessibility(bundleIdentifier: bundleIdentifier, title: title)
                return
            }
            // A page being loaded (a seek or a new episode reopens it) has
            // no address for a moment, and macOS, still saying "Netflix",
            // won't ask again: wait for it.
            var pages = await Self.webAppPages(bundleIdentifier)
            for _ in 0..<8 where StreamingTitle.playingTab(in: pages, playingTitle: title)?.target == nil {
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                pages = await Self.webAppPages(bundleIdentifier)
            }
            guard !Task.isCancelled else { return }
            tabs = pages
        }

        guard let tab = StreamingTitle.playingTab(in: tabs, playingTitle: title),
              let target = tab.target else {
            clear()
            return
        }

        // A Disney+ player's address names no title, so the same id can
        // play several things only if the tab title changed: key on both.
        let key = "\(target.service.rawValue):\(target.id):\(tab.title)"
        let result: (info: StreamingTitleInfo, artwork: NSImage?)?
        if let cached = cache[key] {
            result = cached
        } else {
            let found: StreamingTitleInfo? = switch target.service {
            case .netflix: await netflix(target.id)
            case .disneyPlus: await disney(id: target.id, tab: tab, playingTitle: title)
            }
            guard !Task.isCancelled else { return }
            if let found {
                let artwork = await image(at: found.artworkURL)
                result = (found, artwork)
                if cache.count > 20 { cache.removeAll() }
                cache[key] = result
            } else {
                result = nil
            }
        }

        guard !Task.isCancelled, source?.bundle == bundleIdentifier, source?.title == title else { return }
        guard let result else {
            clear()
            return
        }
        info = result.info
        player = (bundleIdentifier, kind)
        playingWatchID = target.id
        MusicManager.shared.applyStreamingTitle(
            .init(bundleIdentifier: bundleIdentifier, sourceTitle: title,
                  title: result.info.title, subtitle: result.info.subtitle),
            artwork: result.artwork
        )
        startNetflixClock()
        if kind == nil { revealWebAppControls() }
    }

    // MARK: Web apps

    /// Says the permission is missing, and looks again every few seconds,
    /// so what plays is named as soon as it's granted.
    private func waitForAccessibility(bundleIdentifier: String, title: String) {
        if !needsAccessibility { needsAccessibility = true }
        guard accessibilityWait == nil else { return }
        accessibilityWait = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, !Task.isCancelled else { return }
                if AXIsProcessTrusted() {
                    self.accessibilityWait = nil
                    self.needsAccessibility = false
                    if let source = self.source {
                        self.playbackChanged(bundleIdentifier: source.bundle, title: source.title)
                    }
                    return
                }
            }
        }
    }

    /// Opens System Settings › Privacy & Security › Accessibility, where the
    /// user turns Notch Island on.
    func openAccessibilitySettings() {
        // Asking macOS first puts Notch Island in the list, where it isn't
        // until the app has asked once; then the list itself opens.
        AccessibilityPermissionStore.shared.requestAuthorizationPrompt()
        AccessibilityPermissionStore.shared.openSystemSettings()
    }

    /// The page each window of a web app shows, read through accessibility
    /// (its web area's address and the window's title).
    nonisolated private static func webAppPages(_ bundleIdentifier: String) async -> [StreamingTitle.Tab] {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first
        else { return [] }
        let pid = app.processIdentifier
        return await Task.detached(priority: .utility) {
            let element = AXUIElementCreateApplication(pid)
            // Chromium builds its accessibility tree only when asked.
            AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            var windows: AnyObject?
            AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows)
            return ((windows as? [AXUIElement]) ?? []).compactMap { window -> StreamingTitle.Tab? in
                var title: AnyObject?
                AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
                guard let url = webAreaURL(in: window, depth: 0) else { return nil }
                return StreamingTitle.Tab(url: url, title: title as? String ?? "")
            }
        }.value
    }

    nonisolated private static func webAreaURL(in element: AXUIElement, depth: Int) -> String? {
        guard depth < 30 else { return nil }
        var role: AnyObject?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        if (role as? String) == "AXWebArea" {
            var url: AnyObject?
            AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &url)
            return (url as? URL)?.absoluteString
        }
        var children: AnyObject?
        AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
        for child in (children as? [AXUIElement]) ?? [] {
            if let url = webAreaURL(in: child, depth: depth + 1) { return url }
        }
        return nil
    }

    // MARK: Netflix player

    /// Reads the position every few seconds while Netflix plays; the
    /// player moves the bar on its own in between. Also notices the tab
    /// moving on to another episode, which macOS still calls "Netflix".
    private func startNetflixClock() {
        guard clock == nil else { return }
        // Dia refuses every script's JavaScript unless started with a flag:
        // asking it would only fail.
        // Web apps take no scripts: their player's scrubber is read through
        // accessibility instead, and their address, to notice the next
        // episode.
        if player?.kind == nil || player?.bundle == "company.thebrowser.dia" {
            needsJavaScriptPermission = true
            if let bundle = player?.bundle, player?.kind == nil {
                clock = Task { [weak self] in
                    var tick = 0
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(2))
                        guard let self, !Task.isCancelled else { return }
                        tick += 1
                        if tick % 4 == 0 {
                            let page = await Self.webAppPages(bundle).first
                            if let id = page?.target?.id, id != self.playingWatchID, let source = self.source {
                                self.playingWatchID = id
                                self.playbackChanged(bundleIdentifier: source.bundle, title: source.title)
                                continue
                            }
                        }
                        await self.readWebAppPosition(bundle)
                    }
                }
            }
            return
        }
        clock = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.readNetflixPosition()
                // Asked less often while the browser refuses, to notice
                // when it's allowed without asking it all the time.
                let pause: Duration = self.needsJavaScriptPermission ? .seconds(15) : .seconds(4)
                try? await Task.sleep(for: pause)
            }
        }
    }

    private func readNetflixPosition() async {
        guard let service = info?.service,
              let reply = await runNetflixJavaScript(StreamingTitle.stateJavaScript(for: service)),
              let playback = StreamingTitle.playback(fromJSON: reply, service: service) else { return }
        if let watchID = playback.watchID, watchID != playingWatchID, let source {
            // Another episode: name it.
            playingWatchID = watchID
            playbackChanged(bundleIdentifier: source.bundle, title: source.title)
            return
        }
        MusicManager.shared.applyStreamingPosition(elapsed: playback.elapsed, duration: playback.duration)
    }

    /// A web app's player, read through its scrubber. Netflix shows the
    /// scrubber only while its controls are up (the pointer moved over the
    /// video, a pause, a skip); each sighting sets the position, and the
    /// notch's clock runs on from it in between.
    private func readWebAppPosition(_ bundle: String) async {
        guard let scrubber = await Self.webAppScrubber(bundle) else { return }
        if needsJavaScriptPermission { needsJavaScriptPermission = false }
        MusicManager.shared.applyStreamingPosition(elapsed: scrubber.elapsed, duration: scrubber.duration)
    }

    /// A web app takes no scripts, but its player answers its own keys sent
    /// to it in the background: ← and → skip ten seconds and bring the
    /// controls up, Shift only brings them up. The scrubber shown then is
    /// read to set the position. (Writing to the scrubber or clicking it
    /// from here moves nothing: Netflix ignores both.)
    private enum WebAppKey: CGKeyCode {
        case back = 123, forward = 124, shift = 56
    }

    /// Longest run of skips sent for one seek (an hour).
    private static let webAppMaximumSkips = 360

    private func pressWebAppKey(_ key: WebAppKey, times: Int = 1) async {
        guard let bundle = player?.bundle, player?.kind == nil, AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
        else { return }
        let pid = app.processIdentifier
        let count = min(max(times, 0), Self.webAppMaximumSkips)
        await Task.detached(priority: .userInitiated) {
            for _ in 0..<count {
                CGEvent(keyboardEventSource: nil, virtualKey: key.rawValue, keyDown: true)?.postToPid(pid)
                usleep(20_000)
                CGEvent(keyboardEventSource: nil, virtualKey: key.rawValue, keyDown: false)?.postToPid(pid)
                // Keys in quick succession are mostly dropped; spaced out,
                // more of them land.
                usleep(count > 1 ? 400_000 : 30_000)
            }
        }.value
        // The controls are up now: read where the player landed.
        try? await Task.sleep(for: .milliseconds(700))
        await readWebAppPosition(bundle)
    }

    /// Brings a web app's controls up for a moment, so the progress shows
    /// without waiting for the pointer to cross the video.
    private func revealWebAppControls() {
        Task { [weak self] in
            // Give the page time to start the player.
            try? await Task.sleep(for: .seconds(2))
            await self?.pressWebAppKey(.shift)
        }
    }

    /// The position and length, in seconds, on the player's scrubber, in
    /// the web app's first window that shows one.
    nonisolated private static func webAppScrubber(_ bundleIdentifier: String) async -> (elapsed: TimeInterval, duration: TimeInterval)? {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first
        else { return nil }
        let pid = app.processIdentifier
        return await Task.detached(priority: .utility) { () -> (elapsed: TimeInterval, duration: TimeInterval)? in
            let element = AXUIElementCreateApplication(pid)
            var windows: AnyObject?
            AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows)
            for window in (windows as? [AXUIElement]) ?? [] {
                if let found = scrubber(in: window, depth: 0) { return found }
            }
            return nil
        }.value
    }

    /// The first slider long enough to be a film's: Netflix counts it in
    /// milliseconds ("335371" of "1737000"), which also keeps the volume
    /// slider out.
    nonisolated private static func scrubber(in element: AXUIElement, depth: Int) -> (elapsed: TimeInterval, duration: TimeInterval)? {
        guard depth < 40 else { return nil }
        var role: AnyObject?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        if (role as? String) == kAXSliderRole {
            var value: AnyObject?, maximum: AnyObject?
            AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
            AXUIElementCopyAttributeValue(element, kAXMaxValueAttribute as CFString, &maximum)
            if let value = (value as? NSNumber)?.doubleValue,
               let maximum = (maximum as? NSNumber)?.doubleValue,
               maximum >= 60_000, value >= 0, value <= maximum {
                return (value / 1000, maximum / 1000)
            }
            return nil
        }
        var children: AnyObject?
        AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
        for child in (children as? [AXUIElement]) ?? [] {
            if let found = scrubber(in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    /// Runs `javaScript` in the Netflix tab; nil when the browser refused
    /// or no tab answered.
    private func runNetflixJavaScript(_ javaScript: String) async -> String? {
        guard let player, let kind = player.kind, let service = info?.service else { return nil }
        let script = StreamingTitle.netflixJavaScriptScript(
            bundleIdentifier: player.bundle, kind: kind, javaScript: javaScript,
            urlFragment: StreamingTitle.watchURLFragment(for: service))
        do {
            let reply = try await AppleScriptHelper.execute(script)?.stringValue
            if needsJavaScriptPermission { needsJavaScriptPermission = false }
            return reply
        } catch {
            let message = (error as NSError).userInfo[NSAppleScript.errorMessage] as? String ?? ""
            if message.localizedCaseInsensitiveContains("JavaScript") {
                needsJavaScriptPermission = true
            }
            return nil
        }
    }

    /// How to let the browser run the page's JavaScript for the app, while
    /// it refuses: shown in the details panel.
    var javaScriptPermissionHint: String? {
        guard needsJavaScriptPermission, info != nil, let player else { return nil }
        if !BrowserJavaScriptSettings.canOpen(bundleIdentifier: player.bundle) {
            return String(localized: "Dia doesn't let other apps read or move its player, so the progress bar and 10-second skips are off. In Safari or Chrome they work once allowed.")
        }
        switch player.kind ?? .safari {
        case .safari:
            return String(localized: "For the progress bar and 10-second skips, turn on Allow JavaScript from Apple Events in Safari's Developer settings. If there's no Developer tab, first turn on Show features for web developers in Advanced.")
        case .chromium:
            return String(localized: "For the progress bar and 10-second skips, turn on Allow JavaScript from Apple Events in the browser's View › Developer menu.")
        }
    }

    /// The line in place of the progress bar while it can't be read.
    var progressUnavailableMessage: String {
        if let player, player.kind == nil {
            return String(localized: "Move the pointer over the video to show its progress.")
        }
        guard let player, BrowserJavaScriptSettings.canOpen(bundleIdentifier: player.bundle) else {
            let name = player.flatMap {
                NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundle).first?.localizedName
            } ?? "This app"
            return String(localized: "\(name) doesn't share the progress of what's playing.")
        }
        return String(localized: "Progress and skips are off.")
    }

    /// The button beside the note, while the browser has the setting to
    /// turn on.
    var javaScriptSettingsButtonTitle: String? {
        guard needsJavaScriptPermission, info != nil, let player,
              BrowserJavaScriptSettings.canOpen(bundleIdentifier: player.bundle) else { return nil }
        return String(localized: "Turn On…")
    }

    func openJavaScriptSettings() {
        guard let player, let kind = player.kind else { return }
        BrowserJavaScriptSettings.open(bundleIdentifier: player.bundle, kind: kind)
        // Notice the change soon after it's made, rather than at the next
        // slow check.
        Task { [weak self] in
            for _ in 0..<12 {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.needsJavaScriptPermission, self.info != nil else { return }
                await self.readNetflixPosition()
            }
        }
    }

    /// Whether the position can be read and moved (the browser runs the
    /// page's JavaScript for the app).
    var controlsNetflixPlayback: Bool {
        info != nil && !needsJavaScriptPermission
    }

    /// Moves the player to `seconds`. In a web app a skip of ten seconds is
    /// one key; further, Netflix drops most keys sent in a row (six sent
    /// 250 ms apart moved it forty seconds), so the episode is opened again
    /// at the spot (`?t=`), which reloads the player but lands exactly.
    func seekNetflix(to seconds: TimeInterval, from: TimeInterval) {
        if let player, player.kind == nil {
            let steps = Int(((seconds - from) / 10).rounded())
            if abs(steps) > 1, info?.service == .netflix, let id = playingWatchID,
               reopenWebAppEpisode(bundle: player.bundle, id: id, at: seconds) {
                return
            }
            Task {
                if steps == 0 {
                    // Nothing to move: put the bar back where the player is.
                    await pressWebAppKey(.shift)
                } else {
                    await pressWebAppKey(steps > 0 ? .forward : .back, times: abs(steps))
                }
            }
            return
        }
        Task {
            guard let service = info?.service else { return }
            _ = await runNetflixJavaScript(StreamingTitle.seekJavaScript(for: service, to: seconds))
            try? await Task.sleep(for: .milliseconds(600))
            await readNetflixPosition()
        }
    }

    /// Plays the episode before or after the playing one, in the same tab.
    func playAdjacentEpisode(forward: Bool) {
        guard let player, let source,
              let id = forward ? info?.nextEpisodeID : info?.previousEpisodeID
        else { return }
        if player.kind == nil {
            playAdjacentEpisodeInWebApp(bundle: player.bundle, source: source, id: id)
            return
        }
        guard let script = StreamingTitle.netflixNavigateScript(bundleIdentifier: player.bundle, watchID: id)
        else { return }
        Task {
            guard (try? await AppleScriptHelper.execute(script))?.booleanValue == true else { return }
            playingWatchID = id
            // Name the new episode once the tab shows it.
            try? await Task.sleep(for: .milliseconds(1500))
            playbackChanged(bundleIdentifier: source.bundle, title: source.title)
        }
    }

    /// A web app opens a page of its own site in its own window, and stays
    /// behind whatever is in front.
    private func playAdjacentEpisodeInWebApp(bundle: String, source: (bundle: String, title: String), id: String) {
        guard let url = StreamingTitle.netflixWatchURL(id: id) else { return }
        Task {
            guard await openInWebApp(url, bundle: bundle) else { return }
            playingWatchID = id
            try? await Task.sleep(for: .milliseconds(1500))
            playbackChanged(bundleIdentifier: source.bundle, title: source.title)
        }
    }

    /// Opens the playing episode again from `seconds`; false when it can't.
    private func reopenWebAppEpisode(bundle: String, id: String, at seconds: TimeInterval) -> Bool {
        guard let url = StreamingTitle.netflixWatchURL(id: id, at: seconds) else { return false }
        Task {
            guard await openInWebApp(url, bundle: bundle) else { return }
            // Read the new position once the player is back.
            try? await Task.sleep(for: .seconds(4))
            await pressWebAppKey(.shift)
        }
        return true
    }

    private func openInWebApp(_ url: URL, bundle: String) async -> Bool {
        guard let appURL = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.bundleURL
        else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        return (try? await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration)) != nil
    }

    private func netflix(_ id: String) async -> StreamingTitleInfo? {
        // An episode's page leads to its series' page.
        guard let url = URL(string: "https://www.netflix.com/title/\(id)"),
              let html = await text(at: url) else { return nil }
        return StreamingTitle.netflix(fromHTML: html, watchID: id)
    }

    private func disney(id: String, tab: StreamingTitle.Tab, playingTitle: String) async -> StreamingTitleInfo? {
        // The player's id is also the title's page on Disney+, which names
        // it exactly. Looking it up by name found another film of the same
        // name.
        if let url = URL(string: "https://www.disneyplus.com/en-gb/browse/entity-\(id)"),
           let html = await text(at: url),
           let info = StreamingTitle.disneyPlus(fromHTML: html) {
            return info
        }
        // An episode's id has no page: look the series up by name.
        guard let name = StreamingTitle.disneyTitle(fromTabTitle: tab.title)
                ?? StreamingTitle.disneyTitle(fromTabTitle: playingTitle) else { return nil }
        let isMovie = StreamingTitle.disneyPlayIsMovie(url: tab.url)
        if isMovie != true, let show = await tvmaze(name) { return show }
        return isMovie == false ? nil : await wikidataFilm(name)
    }

    private func tvmaze(_ name: String) async -> StreamingTitleInfo? {
        var components = URLComponents(string: "https://api.tvmaze.com/singlesearch/shows")
        components?.queryItems = [
            .init(name: "q", value: name),
            .init(name: "embed[]", value: "cast"),
            .init(name: "embed[]", value: "crew"),
        ]
        guard let url = components?.url, let data = await data(at: url) else { return nil }
        return StreamingTitle.tvmaze(from: data, title: name, service: .disneyPlus)
    }

    private func wikidataFilm(_ name: String) async -> StreamingTitleInfo? {
        func api(_ items: [URLQueryItem]) -> URL? {
            var components = URLComponents(string: "https://www.wikidata.org/w/api.php")
            components?.queryItems = items + [.init(name: "format", value: "json")]
            return components?.url
        }
        guard let searchURL = api([
                .init(name: "action", value: "wbsearchentities"),
                .init(name: "search", value: name),
                .init(name: "language", value: "en"),
                .init(name: "type", value: "item"),
                .init(name: "limit", value: "7"),
              ]),
              let searchData = await data(at: searchURL),
              let id = StreamingTitle.wikidataFilmID(from: searchData),
              let entityURL = api([
                .init(name: "action", value: "wbgetentities"),
                .init(name: "ids", value: id),
                .init(name: "props", value: "claims|sitelinks|labels"),
                .init(name: "languages", value: "en"),
              ]),
              let entityData = await data(at: entityURL),
              let film = StreamingTitle.wikidataFilm(from: entityData, id: id) else { return nil }

        var labels: [String: String] = [:]
        let ids = Array(film.allIDs.prefix(50))
        if !ids.isEmpty,
           let labelsURL = api([
            .init(name: "action", value: "wbgetentities"),
            .init(name: "ids", value: ids.joined(separator: "|")),
            .init(name: "props", value: "labels"),
            .init(name: "languages", value: "en"),
           ]),
           let labelData = await data(at: labelsURL) {
            labels = StreamingTitle.wikidataLabels(from: labelData)
        }

        var info = StreamingTitleInfo(service: .disneyPlus, title: StreamingTitle.wikidataLabels(from: entityData)[id] ?? name)
        info.year = film.year
        info.directors = film.directors.compactMap { labels[$0] }
        info.cast = film.cast.compactMap { labels[$0] }
        info.genres = film.genres.compactMap { labels[$0] }.map(StreamingTitle.wikidataGenre)
        if let article = film.article {
            let summary = await wikipediaSummary(article)
            info.synopsis = summary.extract
            info.artworkURL = summary.image
        }
        return info
    }

    /// The article's opening and its lead image (a film's poster).
    private func wikipediaSummary(_ article: String) async -> (extract: String?, image: URL?) {
        let path = article.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? article
        guard let url = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(path)"),
              let data = await data(at: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (nil, nil) }
        let image = ((object["originalimage"] as? [String: Any])?["source"] as? String)
            ?? ((object["thumbnail"] as? [String: Any])?["source"] as? String)
        return (object["extract"] as? String, image.flatMap(URL.init(string:)))
    }

    // MARK: Network

    private func data(at url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    private func text(at url: URL) async -> String? {
        await data(at: url).flatMap { String(data: $0, encoding: .utf8) }
    }

    private func image(at url: URL?) async -> NSImage? {
        guard let url, let data = await data(at: url) else { return nil }
        return NSImage(data: data)
    }
}
