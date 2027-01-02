/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * Originally from boring.notch project
 * Modified and adapted for Atoll (DynamicIsland)
 * See NOTICE for details.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import Combine
import Defaults
import SwiftUI
import AppKit
import AVFoundation

private final class DynamicIslandArtworkLoopRegistry {
    static let shared = DynamicIslandArtworkLoopRegistry()
    private var playersByURL: [URL: DynamicIslandArtworkLoopController] = [:]

    func player(for url: URL) -> DynamicIslandArtworkLoopController {
        if let existing = playersByURL[url] {
            existing.retain()
            return existing
        }
        let controller = DynamicIslandArtworkLoopController(url: url)
        controller.retain()
        playersByURL[url] = controller
        return controller
    }

    func release(_ controller: DynamicIslandArtworkLoopController, for url: URL) {
        controller.release()
        if playersByURL[url] === controller, controller.referenceCount == 0 {
            playersByURL[url] = nil
        }
    }
}

private final class DynamicIslandArtworkLoopController {
    let player: AVQueuePlayer
    private var looper: AVPlayerLooper?
    private var playbackStateCancellable: AnyCancellable?
    var referenceCount = 0

    init(url: URL) {
        let item = AVPlayerItem(url: url)
        player = AVQueuePlayer()
        player.isMuted = true
        player.actionAtItemEnd = .none
        looper = AVPlayerLooper(player: player, templateItem: item)

        if MusicManager.shared.isPlaying {
            player.play()
        }

        playbackStateCancellable = MusicManager.shared.$isPlaying
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isPlaying in
                guard let self else { return }
                if isPlaying {
                    self.player.play()
                } else {
                    self.player.pause()
                }
            }
    }

    func retain() {
        referenceCount += 1
    }

    func release() {
        referenceCount -= 1
    }

    deinit {
        player.pause()
        looper = nil
        playbackStateCancellable = nil
    }
}

private final class DynamicIslandArtworkVideoContainerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        // SwiftUI owns the enclosing transition timing. Prevent the video
        // layer from adding a second implicit frame animation during that
        // transition, which makes Canvas artwork lag behind static artwork.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

private struct DynamicIslandArtworkVideoView: NSViewRepresentable {
    let url: URL
    let videoGravity: AVLayerVideoGravity

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> DynamicIslandArtworkVideoContainerView {
        let view = DynamicIslandArtworkVideoContainerView(frame: .zero)
        // SwiftUI mounts this view during the open transition; the shared
        // player is already warm, so attaching the layer on the next runloop
        // turn keeps AVPlayerLayer setup off the mount's critical path.
        context.coordinator.scheduleAttach(layer: view.playerLayer, url: url, gravity: videoGravity)
        return view
    }

    func updateNSView(_ nsView: DynamicIslandArtworkVideoContainerView, context: Context) {
        context.coordinator.scheduleAttach(layer: nsView.playerLayer, url: url, gravity: videoGravity)
    }

    final class Coordinator {
        private var controller: DynamicIslandArtworkLoopController?
        private var currentURL: URL?
        private var attachTask: Task<Void, Never>?
        private var attachGeneration: Int = 0

        func scheduleAttach(layer: AVPlayerLayer, url: URL, gravity: AVLayerVideoGravity) {
            // Increment generation to invalidate any pending deferred attach
            attachGeneration &+= 1
            let generation = attachGeneration

            attachTask?.cancel()
            attachTask = Task { @MainActor in
                // Yield to let updateNSView run first if it's pending
                await Task.yield()
                // Only proceed if this is still the latest generation
                guard generation == attachGeneration else { return }
                attach(layer: layer, url: url, gravity: gravity)
            }
        }

        func attach(layer: AVPlayerLayer, url: URL, gravity: AVLayerVideoGravity) {
            layer.videoGravity = gravity

            if currentURL != url || controller == nil {
                detach()
                currentURL = url
                controller = DynamicIslandArtworkLoopRegistry.shared.player(for: url)
            }

            if layer.player !== controller?.player {
                layer.player = controller?.player
            }
        }

        func detach() {
            attachTask?.cancel()
            attachTask = nil
            guard let controller, let currentURL else { return }
            DynamicIslandArtworkLoopRegistry.shared.release(controller, for: currentURL)
            self.controller = nil
            self.currentURL = nil
        }

        deinit {
            detach()
        }
    }
}

struct DynamicIslandArtworkSourceView: View {
    @ObservedObject private var musicManager = MusicManager.shared
    @Default(.showLiveCanvasInDynamicIsland) private var showLiveCanvasInDynamicIsland

    let cornerRadius: CGFloat
    let contentMode: ContentMode
    var prefersVideo: Bool = true

    private var liveCanvasURL: URL? {
        guard showLiveCanvasInDynamicIsland, prefersVideo else { return nil }
        return musicManager.videoArtworkURL
    }

    var body: some View {
        Group {
            if let liveCanvasURL {
                DynamicIslandArtworkVideoView(url: liveCanvasURL, videoGravity: .resizeAspectFill)
            } else {
                Image(nsImage: musicManager.albumArt)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Music Player Components

struct MusicPlayerView: View {
    @EnvironmentObject var vm: DynamicIslandViewModel
    @ObservedObject private var musicManager = MusicManager.shared
    let albumArtNamespace: Namespace.ID

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Between two tracks the artwork recedes, as Apple Music's does
            // when it pauses, and springs back with the next one's.
            AlbumArtView(vm: vm, albumArtNamespace: albumArtNamespace)
                .scaleEffect(musicManager.isChangingTrack ? 0.88 : 1)
                .opacity(musicManager.isChangingTrack ? 0.5 : 1)
            MusicControlsView()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LyricsSidePanelView: View {
    @ObservedObject private var musicManager = MusicManager.shared
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @Default(.pinLyricsWhenClosed) private var pinLyricsWhenClosed
    @Default(.pinVideoTitleWhenClosed) private var pinVideoTitleWhenClosed
    @Default(.showYouTubeRelatedVideos) private var showYouTubeRelatedVideos
    @ObservedObject private var youTubeRelated = YouTubeRelatedManager.shared
    @ObservedObject private var queue = NowPlayingQueueManager.shared
    @ObservedObject private var musicQueue = YouTubeMusicQueueManager.shared
    @ObservedObject private var streaming = StreamingTitleManager.shared
    @State private var suppressionToken = UUID()
    @State private var isSuppressing = false
    private var artistLineColor: Color {
        Defaults[.playerColorTinting]
            ? Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.6)
            : .gray
    }

    /// The colour a line has yet to be sung in. Tinted rather than plain grey so
    /// the unsung remainder still reads as part of the current line.
    private var lyricsStyle: SyncedLyricsStyle {
        // Apple Music-style: large bold lines, the current one lit word by
        // word, and the rest blurring and fading the further they are from it.
        SyncedLyricsStyle(
            fontSize: 18,
            lineSpacing: 14,
            lineLimit: 3,
            instrumentalFontSize: 16,
            horizontalPadding: 14,
            verticalPadding: 40,
            sung: .white,
            unsung: artistLineColor.opacity(0.55),
            idle: .white.opacity(0.55),
            tint: artistLineColor,
            idleWeight: .bold,
            currentWeight: .bold,
            blurPerRow: 1.2,
            maxBlur: 4,
            fadePerRow: 0.2,
            minOpacity: 0.3,
            fadesEdges: true,
            isInteractive: true
        )
    }

    /// Album-art tinted backdrop, darkened so white text always reads.
    private var panelBackground: some View {
        let art = Color(nsColor: musicManager.avgColor)
        return ZStack {
            Color.black.opacity(0.35)
            LinearGradient(
                colors: [art.opacity(0.55), art.opacity(0.25)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .animation(.smooth(duration: 0.6), value: musicManager.avgColor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if showsYouTubeRelated && streamingInfo == nil, let playlist = youTubeRelated.playlist,
                   !playlist.videos.isEmpty {
                    youTubeSectionPicker(isMix: playlist.isMix)
                } else if showsYouTubeRelated && streamingInfo == nil {
                    Text("Related")
                        .font(.headline)
                        .foregroundStyle(artistLineColor)
                } else {
                    Text(streamingInfo != nil ? "Details" : showsQueue ? "Up Next" : "Lyrics")
                        .font(.headline)
                        .foregroundStyle(artistLineColor)
                }
                Spacer()
                if let streamingInfo {
                    Text(streamingInfo.service.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                if playsVideo {
                    videoTitlePinButton
                    // A video in YouTube Music's queue (no lyrics) still
                    // offers the queue.
                    if streamingInfo == nil && !showsYouTubeRelated && hasUpNext {
                        queueToggle
                    }
                } else if !showsYouTubeRelated {
                    if !showsQueue {
                        pinButton
                    }
                    if hasUpNext {
                        queueToggle
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            if let streamingInfo {
                StreamingTitleDetailsView(info: streamingInfo, accent: artistLineColor)
            } else if showsYouTubeRelated {
                YouTubeRelatedListView(manager: youTubeRelated, accent: artistLineColor)
            } else if showsQueue, musicQueue.queue != nil {
                YouTubeMusicQueueListView(manager: musicQueue, accent: artistLineColor)
            } else if showsQueue {
                NowPlayingQueueListView(manager: queue, accent: artistLineColor) {
                    MusicManager.shared.songTitle
                }
            } else {
                SyncedLyricsList(musicManager: musicManager, style: lyricsStyle)
            }
        }
        // While the panel shows: is a YouTube video playing in a browser? Asked
        // again on every track change; nothing runs while the notch is closed.
        .task(id: youTubeRelatedKey) {
            await youTubeRelated.refresh(
                bundleIdentifier: musicManager.bundleIdentifier,
                title: musicManager.songTitle
            )
        }
        // What plays next, for the Up Next button; read again on every song
        // change, and only while the panel shows.
        .task(id: musicManager.songTitle) {
            await queue.refresh(playingTitle: musicManager.songTitle)
        }
        // YouTube Music's queue, when it plays in a browser: read from the
        // page, again on every song change while the panel shows.
        .task(id: musicManager.songTitle) {
            await musicQueue.refresh(
                bundleIdentifier: musicManager.bundleIdentifier,
                playingTitle: musicManager.songTitle
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(panelBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hovering in
            updateSuppression(for: hovering)
            vm.isHoveringLyricsPanel = hovering
        }
        .onDisappear {
            updateSuppression(for: false)
            vm.isHoveringLyricsPanel = false
        }
    }

    /// A film or an episode playing on Netflix or Disney+: its details
    /// take the lyrics' place.
    private var streamingInfo: StreamingTitleInfo? {
        guard let info = streaming.info, info.title == musicManager.songTitle else { return nil }
        return info
    }

    /// Suggestions replace the lyrics while a YouTube video plays in a browser.
    private var showsYouTubeRelated: Bool {
        showYouTubeRelatedVideos && youTubeRelated.isActive
    }

    /// The queue replaces the lyrics while its button is on.
    private var showsQueue: Bool {
        guard !showsYouTubeRelated else { return false }
        if musicQueue.queue != nil { return musicQueue.showsQueue }
        return queue.showsQueue && queue.hasSomethingToShow
    }

    /// Whether the panel offers Up Next: the player's own queue, or YouTube
    /// Music's read from its page.
    private var hasUpNext: Bool {
        musicQueue.queue != nil || queue.hasSomethingToShow
    }

    /// Switches between the lyrics and what plays next, like the two buttons
    /// in the corner of Apple Music's lyrics view.
    private var queueToggle: some View {
        Button {
            withAnimation(.smooth(duration: 0.25)) {
                if musicQueue.queue != nil {
                    musicQueue.showsQueue.toggle()
                } else {
                    queue.showsQueue.toggle()
                }
            }
        } label: {
            Image(systemName: showsQueue ? "quote.bubble" : "list.bullet")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.7))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .notchTooltip(showsQueue ? String(localized: "Show Lyrics") : String(localized: "Show Up Next"))
    }

    /// The playlist (a mix YouTube made for the user: "Your Mix") or
    /// Related, like the Playing Next / History control at the top of
    /// Apple Music's queue. Only while a playlist plays. Drawn in SwiftUI in
    /// the segmented control's shape: AppKit's dims its labels and drops
    /// the first click in the notch's panel, which never becomes the key
    /// window.
    private func youTubeSectionPicker(isMix: Bool) -> some View {
        NotchSegmentedControl(
            selection: Binding(
                get: { youTubeRelated.section },
                set: { youTubeRelated.section = $0 }
            ),
            segments: [
                (YouTubeRelatedManager.Section.playlist,
                 isMix ? String(localized: "Your Mix") : String(localized: "Playlist")),
                (YouTubeRelatedManager.Section.related, String(localized: "Related")),
            ]
        )
    }

    private var youTubeRelatedKey: String {
        "\(showYouTubeRelatedVideos)|\(musicManager.bundleIdentifier ?? "")|\(musicManager.songTitle)"
    }

    /// Keeps the current line under the notch once it closes again.
    ///
    /// Filled while pinned so the state reads at a glance from the panel that
    /// set it -- the strip it controls is only visible once the notch closes,
    /// which is exactly when this button is off screen.
    private var pinButton: some View {
        Button {
            withAnimation(.smooth) {
                pinLyricsWhenClosed.toggle()
            }
        } label: {
            Image(systemName: pinLyricsWhenClosed ? "pin.fill" : "pin")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(pinLyricsWhenClosed ? artistLineColor : Color.white.opacity(0.5))
                .rotationEffect(.degrees(pinLyricsWhenClosed ? 0 : 45))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .notchTooltip(pinLyricsWhenClosed
            ? String(localized: "Stop showing lyrics under the closed notch")
            : String(localized: "Keep showing lyrics under the closed notch"))
        .accessibilityLabel(pinLyricsWhenClosed
            ? "Unpin lyrics from closed notch"
            : "Pin lyrics to closed notch")
    }

    /// A video, film or episode plays in a browser or a web app: the pin
    /// keeps its title, rather than lyrics, under the closed notch.
    private var playsVideo: Bool {
        streamingInfo != nil || showsYouTubeRelated || PinnedLyricsView.videoTitleLine(
            streaming: streaming.info,
            songTitle: musicManager.songTitle,
            bundleIdentifier: musicManager.bundleIdentifier,
            availability: musicManager.lyricsAvailability
        ) != nil
    }

    private var videoTitlePinButton: some View {
        Button {
            withAnimation(.smooth) {
                pinVideoTitleWhenClosed.toggle()
            }
        } label: {
            Image(systemName: pinVideoTitleWhenClosed ? "pin.fill" : "pin")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(pinVideoTitleWhenClosed ? artistLineColor : Color.white.opacity(0.5))
                .rotationEffect(.degrees(pinVideoTitleWhenClosed ? 0 : 45))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .notchTooltip(pinVideoTitleWhenClosed
            ? String(localized: "Stop showing the title under the closed notch")
            : String(localized: "Keep showing the title under the closed notch"))
        .accessibilityLabel(pinVideoTitleWhenClosed
            ? "Unpin title from closed notch"
            : "Pin title to closed notch")
    }

    // Prevent lyrics scrolling to close the expanded notch
    private func updateSuppression(for hovering: Bool) {
        guard hovering != isSuppressing else { return }
        isSuppressing = hovering
        vm.setScrollGestureSuppression(hovering, token: suppressionToken)
    }
}

struct AlbumArtView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var vm: DynamicIslandViewModel
    @Default(.showLiveCanvasInDynamicIsland) private var showLiveCanvasInDynamicIsland
    @ObservedObject private var streaming = StreamingTitleManager.shared
    @ObservedObject private var youTubeRelated = YouTubeRelatedManager.shared
    @ObservedObject private var siteIcons = SiteIconStore.shared
    @ObservedObject private var musicQueue = YouTubeMusicQueueManager.shared
    let albumArtNamespace: Namespace.ID

    private var usesLiveCanvasArtwork: Bool {
        showLiveCanvasInDynamicIsland && musicManager.videoArtworkURL != nil
    }

    private var albumArtCornerRadius: CGFloat {
        Defaults[.cornerRadiusScaling]
            ? musicManager.albumArt.size.width / musicManager.albumArt.size.height > 1.0
                ? MusicPlayerImageSizes.cornerRadiusInset.opened / 3
                : MusicPlayerImageSizes.cornerRadiusInset.opened
            : musicManager.albumArt.size.width / musicManager.albumArt.size.height > 1.0
                ? MusicPlayerImageSizes.cornerRadiusInset.closed / 3
                : MusicPlayerImageSizes.cornerRadiusInset.closed
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if Defaults[.lightingEffect] {
                albumArtBackground
            }
            albumArtButton
        }
    }

    private var albumArtBackground: some View {
        GeometryReader { geo in
            Color.clear
                .background(
                    Image(nsImage: musicManager.albumArtGlowTexture)
                        .resizable()
                        .aspectRatio(nil, contentMode: .fill)
                )
                .mask(
                    RadialGradient(
                        gradient: Gradient(colors: [.white, .white.opacity(0.7), .clear]),
                        center: .center,
                        startRadius: 0,
                        endRadius: geo.size.width * 0.65
                    )
                )
                .scaleEffect(x: 1.3, y: 1.4)
                .rotationEffect(.degrees(92))
                .opacity(
                    usesLiveCanvasArtwork
                        ? (musicManager.isPlaying ? 0.62 : 0.18)
                        : (musicManager.isPlaying ? 0.5 : 0)
                )
                .shadow(
                    color: Color(nsColor: musicManager.avgColor).opacity(usesLiveCanvasArtwork ? 0.24 : 0.16),
                    radius: usesLiveCanvasArtwork ? 22 : 14,
                    x: 0,
                    y: 0
                )
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private var albumArtButton: some View {
        ZStack {
            Button {
                musicManager.openMusicApp()
            } label: {
                ZStack(alignment:.bottomTrailing) {
                    albumArtImage
                    appIconOverlay
                }
                .albumArtFlip(angle: musicManager.flipAngle)
                .parallax3D()
                .padding(.bottom, -5)

            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel(Text("Open the Playing App"))
            .scaleEffect(musicManager.isPlaying ? 1 : 0.85)
            
            albumArtDarkOverlay
        }
    }

    private var albumArtDarkOverlay: some View {
        Rectangle()
            .aspectRatio(1, contentMode: .fit)
            .foregroundColor(Color.black)
            .opacity(musicManager.isPlaying ? 0 : 0.8)
            .blur(radius: 50)
    }

    private var albumArtImage: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                DynamicIslandArtworkSourceView(
                    cornerRadius: albumArtCornerRadius,
                    contentMode: .fit
                )
            }
            .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
        .clipped()
    }

    @ViewBuilder
    private var appIconOverlay: some View {
        if vm.notchState == .open && !musicManager.usingAppIconForArtwork {
            let bundle = musicManager.bundleIdentifier ?? "com.apple.Music"
            Group {
                if StreamingTitle.canPlayStreaming(bundle) {
                    browserIcon(bundle)
                } else {
                    AppIcon(for: bundle)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 36, height: 36)
                        .offset(x: 10, y: 10)
                }
            }
            .transition(.scale.combined(with: .opacity).animation(.bouncy.delay(0.3)))
            .zIndex(2)
        }
    }

    /// A browser, a little larger, with the logo of the site playing in it
    /// at its corner, the way macOS badges a document with its app. A web
    /// app shows the browser it was made with.
    private func browserIcon(_ bundle: String) -> some View {
        ZStack(alignment: .bottomTrailing) {
            AppIcon(for: StreamingTitle.browser(ofWebApp: bundle) ?? bundle)
                .resizable()
                .scaledToFill()
                .frame(width: 44, height: 44)
            if let site = playingSite, let logo = siteIcons.icon(for: site) {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .offset(x: 3, y: 3)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        // Lower than it is wide would take the site's logo past the
        // notch's bottom edge.
        .offset(x: 12, y: 6)
        .animation(.smooth(duration: 0.25), value: playingSite)
        .task(id: playingSite) {
            if let site = playingSite { await siteIcons.load(site) }
        }
    }

    /// The site the browser plays from, when it is one whose logo is known:
    /// a film or an episode looked up, a YouTube video, or YouTube Music
    /// (known once its queue is read).
    private var playingSite: URL? {
        if let info = streaming.info, info.title == musicManager.songTitle {
            return SiteIcon.site(for: info.service)
        }
        if youTubeRelated.isActive { return SiteIcon.youTube }
        return musicQueue.queue != nil ? SiteIcon.youTubeMusic : nil
    }
}

/// The streaming format under the artist, the way Apple Music shows it:
/// "〰 Lossless · 24-bit 44.1 kHz ALAC".
struct AudioQualityBadge: View {
    let quality: AudioQuality

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: quality.symbol)
                .font(.system(size: 9, weight: .semibold))
            Text(quality.title)
                .font(.system(size: 10, weight: .semibold))
            // Plain "AAC" would only repeat the title.
            if quality.tier != .aac || quality.bitrateKbps != nil {
                Text("·")
                    .font(.system(size: 10, weight: .regular))
                Text(quality.detail)
                    .font(.system(size: 10, weight: .regular))
            }
        }
        .foregroundStyle(.white.opacity(0.6))
        .lineLimit(1)
        .notchTooltip("\(quality.title): \(quality.detail)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(quality.title), \(quality.detail)")
    }
}

struct MusicControlsView: View {
    @EnvironmentObject var vm: DynamicIslandViewModel
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var coordinator = DynamicIslandViewCoordinator.shared
    @ObservedObject private var audioQuality = AudioQualityMonitor.shared
    @ObservedObject private var sleepTimer = SleepTimerManager.shared
    @ObservedObject private var youTubeRelated = YouTubeRelatedManager.shared
    @ObservedObject private var streaming = StreamingTitleManager.shared
    @State private var sliderValue: Double = MusicManager.shared.estimatedPlaybackPosition()
    @State private var dragging: Bool = false
    @State private var lastDragged: Date = .distantPast
    @State private var hudValue: Double = 0
    @State private var hudDragging: Bool = false
    @State private var hudLastDragged: Date = .distantPast
    @Default(.showShuffleAndRepeat) private var showCustomControls
    @Default(.musicControlSlots) private var slotConfig
    @Default(.showMediaOutputControl) private var showMediaOutputControl
    @Default(.enableLyrics) private var enableLyrics
    @State private var songInfoHeight: CGFloat = 0
    private let seekInterval: TimeInterval = 10

    var body: some View {
        VStack(alignment: .leading) {
            songInfoAndSlider
            // The slack goes between the slider and the controls, keeping the
            // controls at the bottom as before. The sound output, with its
            // device's name, sits in the middle of it.
            Spacer(minLength: 0)
            if showsOutputUnderSlider && !shouldShowControlHUDRow {
                // Lined up with the title and the time labels above it (their
                // 5pt inset, less the button's own 6pt of hover padding).
                MediaOutputPickerButton(showsName: true)
                    .padding(.leading, -1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Midway between the times and the controls to the eye:
                    // the control glyphs sit lower in their rows than the
                    // times do in theirs. An offset, so nothing else moves.
                    .offset(y: 5)
                Spacer(minLength: 0)
            }
            if shouldShowControlHUDRow {
                controlHUDRow
            } else {
                playbackControls
            }
        }
        .buttonStyle(PlainButtonStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Title, artist, optional lyric line and slider, at their own height.
    ///
    /// The reader supplies the width (the marquees need it), but a
    /// `GeometryReader` also takes whatever height it is offered and lets its
    /// content overflow it. When the column was short -- a taller header at a
    /// scaled resolution, a lyric line -- the slider's time labels spilled down
    /// over the shuffle and volume buttons. The reader is now held at its
    /// content's measured height, so the controls always sit below the labels.
    private var songInfoAndSlider: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 4) {
                songInfo(width: geo.size.width)
                    .zIndex(1) // Ensure it draws above the waveform scrubber
                musicSlider
                    .zIndex(0)
            }
            .background {
                GeometryReader { content in
                    Color.clear
                        .onAppear { songInfoHeight = content.size.height }
                        .onChange(of: content.size.height) { _, height in songInfoHeight = height }
                }
            }
        }
        .frame(height: songInfoHeight > 0 ? songInfoHeight : nil)
        .padding(.top, 10)
        .padding(.leading, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func songInfo(width: CGFloat) -> some View {
        trackNames(width: width)
            // Fades and softens between two tracks; the next one's names
            // come in sharp with the artwork.
            .opacity(musicManager.isChangingTrack ? 0.35 : 1)
            .blur(radius: musicManager.isChangingTrack ? 2.5 : 0)
    }

    private func trackNames(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MusicTitleMarqueeView(
                text: musicManager.songTitle,
                isExplicit: musicManager.isCurrentTrackExplicit,
                font: .headline,
                nsFont: .headline,
                textColor: .white,
                frameWidth: width,
                badgeHeight: 14
            )
            MarqueeText(
                $musicManager.artistName,
                font: .headline,
                nsFont: .headline,
                textColor: Defaults[.playerColorTinting] ? Color(nsColor: musicManager.avgColor)
                    .ensureMinimumBrightness(factor: 0.6) : .gray,
                frameWidth: width
            )
            .fontWeight(.medium)
            let quality = musicManager.isAppleMusicActive ? audioQuality.current : nil
            if quality != nil || sleepTimer.isActive {
                HStack(spacing: 10) {
                    if let quality {
                        AudioQualityBadge(quality: quality)
                            .transition(.opacity)
                            .animation(.easeInOut(duration: 0.25), value: quality)
                    }
                    SleepTimerBadge()
                }
                .padding(.top, 3)
                .animation(.easeInOut(duration: 0.25), value: sleepTimer.isActive)
            }
        }
    }

    /// The playing YouTube video's counts, once its Up Next list has loaded.
    private var youTubeStats: YouTubeVideoStats? {
        youTubeRelated.isActive ? youTubeRelated.stats : nil
    }

    /// Whether the progress timeline should be paused (no ticks).
    private var isProgressTimelinePaused: Bool {
        !musicManager.isPlaying || musicManager.isLiveStream || musicManager.playbackRate <= 0
    }

    @ViewBuilder
    private var musicSlider: some View {
        if streaming.needsAccessibility {
            accessibilityNeeded
                .padding(.top, 5)
                .frame(height: 36)
        } else if streamingInfo != nil, streaming.needsJavaScriptPermission {
            streamingProgressUnavailable
                .padding(.top, 5)
                .frame(height: 36)
        } else {
            progressSlider
        }
    }

    /// Where the progress bar would be while the browser won't share the
    /// player's position: says so, with the way to allow it, right where
    /// its absence shows.
    private var streamingProgressUnavailable: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12, weight: .medium))
            Text(streaming.progressUnavailableMessage)
                .font(.caption)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let title = streaming.javaScriptSettingsButtonTitle {
                Button(title) { streaming.openJavaScriptSettings() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.7))
                    .notchTooltip(streaming.javaScriptPermissionHint)
            }
        }
        .foregroundStyle(.white.opacity(0.6))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A film or show plays in a web app, which only Accessibility can read.
    private var accessibilityNeeded: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12, weight: .medium))
            Text("Allow Accessibility to show what's playing.")
                .font(.caption)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Open Settings") { streaming.openAccessibilitySettings() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.7))
                .notchTooltip(String(localized: "Turn on Notch Island in Privacy & Security › Accessibility"))
        }
        .foregroundStyle(.white.opacity(0.6))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var progressSlider: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: isProgressTimelinePaused)) { timeline in
            MusicSliderView(
                sliderValue: $sliderValue,
                duration: $musicManager.songDuration,
                lastDragged: $lastDragged,
                color: musicManager.avgColor,
                dragging: $dragging,
                currentDate: timeline.date,
                timestampDate: musicManager.timestampDate,
                elapsedTime: musicManager.elapsedTime,
                playbackRate: musicManager.playbackRate,
                isPlaying: musicManager.isPlaying,
                isLiveStream: musicManager.isLiveStream,
                onValueChange: { newValue in
                    guard !musicManager.isLiveStream else { return }
                    MusicManager.shared.seek(to: newValue)
                },
                centerAccessory: youTubeStats.map { AnyView(PlayingVideoStats(stats: $0)) }
            )
            .padding(.top, 5)
            .frame(height: 36)
        }
    }

    private var playbackControls: some View {
        // The buttons' own 30pt hit areas already leave air around each glyph,
        // so a small gap keeps the row compact without the glyphs crowding.
        HStack(spacing: 4) {
            ForEach(Array(displayedSlots.enumerated()), id: \.offset) { _, slot in
                slotView(for: slot)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var shouldShowControlHUDRow: Bool {
        guard vm.notchState == .open else { return false }
        guard coordinator.sneakPeek.show else { return false }
        guard Defaults[.enableSystemHUD] else { return false }
        guard !Defaults[.enableCustomOSD] && !Defaults[.enableVerticalHUD] && !Defaults[.enableCircularHUD] else { return false }

        switch coordinator.sneakPeek.type {
        case .volume:
            return Defaults[.enableVolumeHUD]
        case .brightness:
            return Defaults[.enableBrightnessHUD]
        case .backlight:
            return Defaults[.enableKeyboardBacklightHUD]
        default:
            return false
        }
    }

    private var controlHUDRow: some View {
        HStack(alignment: .center, spacing: 10) {
            if !controlLeftIconName.isEmpty {
                Image(systemName: controlLeftIconName)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 22, height: 22, alignment: .center)
            }

            controlHUDSlider

            if !controlRightIconName.isEmpty {
                Image(systemName: controlRightIconName)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 22, height: 22, alignment: .center)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .onAppear { syncHUDValueIfNeeded(force: true) }
        .onChange(of: coordinator.sneakPeek.value) { _, _ in
            syncHUDValueIfNeeded(force: false)
        }
    }

    private var controlHUDSlider: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            CustomSlider(
                value: Binding(
                    get: { hudValue },
                    set: { newValue in
                        hudValue = newValue
                        updateControlHUDValue(newValue)
                    }
                ),
                range: 0...1,
                color: .white,
                dragging: $hudDragging,
                lastDragged: $hudLastDragged,
                onValueChange: { newValue in
                    updateControlHUDValue(newValue)
                },
                thumbSize: 10,
                restingTrackHeight: 4,
                draggingTrackHeight: 7
            )
            .frame(height: 7)
            Spacer(minLength: 0)
        }
        .frame(height: 22)
    }

    private func syncHUDValueIfNeeded(force: Bool) {
        guard shouldShowControlHUDRow else { return }
        guard force || !hudDragging else { return }

        let target = Double(coordinator.sneakPeek.value)
        guard target != hudValue else { return }

        guard !force else {
            // First sync when the row appears: adopt the current level outright
            // rather than sliding up to it from wherever the slider last sat.
            hudValue = target
            return
        }

        // The keys deliver discrete steps (1/16 of the range each), and nothing
        // animated the fill between them, so the track jumped. Glide instead —
        // short enough to keep up with key auto-repeat, and interruptible, so a
        // held key reads as one continuous sweep rather than a queue of hops.
        withAnimation(.easeOut(duration: 0.18)) {
            hudValue = target
        }
    }

    private func updateControlHUDValue(_ newValue: Double) {
        let clamped = max(0, min(1, newValue))
        switch coordinator.sneakPeek.type {
        case .volume:
            SystemVolumeController.shared.setVolume(Float(clamped))
        case .brightness:
            SystemBrightnessController.shared.setBrightness(Float(clamped))
        case .backlight:
            SystemKeyboardBacklightController.shared.setLevel(Float(clamped))
        default:
            break
        }
    }

    private var controlLeftIconName: String {
        switch coordinator.sneakPeek.type {
        case .volume:
            return SystemVolumeController.shared.isMuted ? "speaker.slash" : "speaker.wave.1"
        case .brightness:
            return "sun.min.fill"
        case .backlight:
            return "light.min"
        default:
            return ""
        }
    }

    private var controlRightIconName: String {
        switch coordinator.sneakPeek.type {
        case .volume:
            return SystemVolumeController.shared.isMuted ? "" : "speaker.wave.3"
        case .brightness:
            return "sun.max.fill"
        case .backlight:
            return "light.max"
        default:
            return ""
        }
    }

    private var brandAccentColor: Color {
        musicManager.brandAccentColor
    }

    private var repeatIcon: String {
        switch musicManager.repeatMode {
        case .off:
            return "repeat"
        case .all:
            return "repeat"
        case .one:
            return "repeat.1"
        }
    }

    private var repeatIconColor: Color {
        switch musicManager.repeatMode {
        case .off:
            return .white
        case .all, .one:
            return brandAccentColor
        }
    }

    /// The controls chosen in Settings, before the output button moves out.
    private var configuredSlots: [MusicControlButton] {
        if showCustomControls {
            let normalized = slotConfig.normalized(allowingMediaOutput: showMediaOutputControl, isAppleMusicActive: musicManager.isAppleMusicActive, canFavorite: musicManager.activeSourceCanEverFavorite)
            return normalized.contains(where: { $0 != .none }) ? normalized : MusicControlButton.defaultLayout
        }

        return MusicControlButton.minimalLayout
    }

    /// The output button sits in its own row between the progress bar and
    /// the controls, with the device's name, instead of among the controls.
    private var showsOutputUnderSlider: Bool {
        configuredSlots.contains(.mediaOutput)
    }

    private var displayedSlots: [MusicControlButton] {
        configuredSlots.filter { $0 != .mediaOutput }
    }

    @ViewBuilder
    private func slotView(for control: MusicControlButton) -> some View {
        switch control {
        case .none:
            Spacer(minLength: 0)
        case .playPause:
            HoverButton(
                icon: musicManager.isPlaying ? (musicManager.isLiveStream ? "stop.fill" : "pause.fill") : "play.fill",
                scale: .large
            ) {
                MusicManager.shared.togglePlay()
            }
        case .trackBackward:
            if let streamingInfo {
                // A film or an episode: only an episode that exists.
                episodeButton(forward: false, available: streamingInfo.previousEpisodeID != nil)
            } else {
                playbackButton(
                    icon: "backward.fill",
                    press: nil,
                    skipDirection: .backward
                ) {
                    musicManager.previousTrack()
                }
            }
        case .trackForward:
            if let streamingInfo {
                episodeButton(forward: true, available: streamingInfo.nextEpisodeID != nil)
            } else {
                playbackButton(
                    icon: "forward.fill",
                    press: nil,
                    skipDirection: .forward
                ) {
                    musicManager.nextTrack()
                }
            }
        case .seekBackward:
            playbackButton(
                icon: "gobackward.10",
                press: .wiggle(.counterClockwise)
            ) {
                musicManager.seek(by: -seekInterval)
            }
            .streamingControlAvailable(canSeekStream)
        case .seekForward:
            playbackButton(
                icon: "goforward.10",
                press: .wiggle(.clockwise)
            ) {
                musicManager.seek(by: seekInterval)
            }
            .streamingControlAvailable(canSeekStream)
        case .shuffle:
            HoverButton(
                icon: "shuffle",
                iconColor: musicManager.isShuffled ? brandAccentColor : .white,
                scale: .medium
            ) {
                MusicManager.shared.toggleShuffle()
            }
        case .repeatMode:
            HoverButton(
                icon: repeatIcon,
                iconColor: repeatIconColor,
                scale: .medium
            ) {
                MusicManager.shared.toggleRepeat()
            }
        case .mediaOutput:
            MediaOutputPickerButton()
        case .airPlay:
            AirPlayPickerButton()
        case .sleepTimer:
            SleepTimerButton()
        case .lyrics:
            HoverButton(
                icon: enableLyrics ? "quote.bubble.fill" : "quote.bubble",
                iconColor: enableLyrics ? brandAccentColor : .white,
                scale: .medium
            ) {
                enableLyrics.toggle()
            }
        case .likeTrack:
            LikeTrackControl { presentation, toggle in
                HoverButton(
                    icon: presentation.iconName,
                    iconColor: presentation.isActive ? brandAccentColor : .white,
                    scale: .medium
                ) {
                    toggle()
                }
            }
        }
    }

    /// The film or episode playing on Netflix or Disney+, if any.
    private var streamingInfo: StreamingTitleInfo? {
        guard let info = streaming.info, info.title == musicManager.songTitle else { return nil }
        return info
    }

    /// Previous or next episode. Kept in place, invisible, where there is
    /// none, so the row doesn't shift.
    private func episodeButton(forward: Bool, available: Bool) -> some View {
        HoverButton(
            icon: forward ? "forward.end.fill" : "backward.end.fill",
            scale: .medium,
            label: forward ? String(localized: "Next Episode") : String(localized: "Previous Episode")
        ) {
            forward ? musicManager.nextTrack() : musicManager.previousTrack()
        }
        .streamingControlAvailable(available)
    }

    /// Skips work on a film or an episode only while its tab's position can
    /// be read (the browser runs the page's JavaScript for the app, or a
    /// web app's scrubber was seen).
    private var canSeekStream: Bool {
        streamingInfo == nil || musicManager.streamingClockActive
    }

    private func playbackButton(
        icon: String,
        press: HoverButton.PressEffect?,
        skipDirection: SkipTrackGlyph.Direction? = nil,
        action: @escaping () -> Void
    ) -> some View {
        HoverButton(
            icon: icon,
            scale: .medium,
            pressEffect: press,
            skipDirection: skipDirection
        ) {
            action()
        }
    }
}

private extension View {
    /// Kept in place, invisible, where unavailable, so the row doesn't shift.
    func streamingControlAvailable(_ available: Bool) -> some View {
        opacity(available ? 1 : 0)
            .allowsHitTesting(available)
            .accessibilityHidden(!available)
    }
}

// MARK: - Main View

struct NotchHomeView: View {
    @EnvironmentObject var vm: DynamicIslandViewModel
    @ObservedObject var webcamManager = WebcamManager.shared
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = DynamicIslandViewCoordinator.shared
    @ObservedObject private var extensionNotchExperienceManager = ExtensionNotchExperienceManager.shared
    @ObservedObject private var musicManager = MusicManager.shared
    @Default(.showStandardMediaControls) private var showStandardMediaControls
    @Default(.autoHideInactiveNotchMediaPlayer) private var autoHideInactiveNotchMediaPlayer
    @Default(.showCalendar) private var showCalendar
    @Default(.enableLyrics) private var enableLyrics
    @Default(.showWeatherHomePage) private var showWeatherHomePage
    @Default(.showGitHubHomePage) private var showGitHubHomePage
    @Default(.showClickUpHomePage) private var showClickUpHomePage
    @Default(.enableMinimalisticUI) private var enableMinimalisticUI
    /// The order Home's pages were dragged into, by key.
    @Default(.homePageOrder) private var homePageOrder
    /// The order while dragging, set inside the swap's animation.
    @State private var liveHomePageOrder: [String]?
    @Default(.lyricsPanelWidth) private var lyricsPanelWidth
    @Default(.lyricsPanelOffset) private var lyricsPanelOffset
    /// Set when the player leaves while it is the page on screen; if it
    /// comes back before then, Home turns back to it.
    @State private var returnToMusicDeadline: Date?
    @State private var showCalendarDeferred = false
    @State private var calendarSyncGeneration = 0
    let albumArtNamespace: Namespace.ID

    /// Whether the music player should actively display (enabled AND has real content).
    private var shouldShowMusicPlayer: Bool {
        showStandardMediaControls && (!autoHideInactiveNotchMediaPlayer || musicManager.hasActiveSession)
    }

    private var shouldShowSideLyrics: Bool {
        shouldShowMusicPlayer && enableLyrics
    }

    /// Home's pages, top to bottom, turned by a vertical swipe.
    enum HomePage: Equatable {
        /// The player, with whatever shares its row (lyrics, the mirror).
        case music
        /// The day's events, always on their own page.
        case calendar
        case weather
        case github
        case clickup

        /// SF Symbol for the page's indicator beside the Home pages.
        var icon: NotchPageIcon {
            switch self {
            // Music, videos and films alike.
            case .music: return .symbol("play.rectangle.on.rectangle")
            case .calendar: return .symbol("calendar")
            case .weather: return .symbol("cloud.fill")
            case .github: return .asset("Github")
            case .clickup: return .asset("ClickUp")
            }
        }

        /// The name a request to show the page uses.
        var key: String {
            switch self {
            case .music: return "music"
            case .calendar: return "calendar"
            case .weather: return "weather"
            case .github: return "github"
            case .clickup: return "clickup"
            }
        }
    }

    /// The music first when it plays, then the calendar and the other pages,
    /// in the order they were arranged.
    private var homePages: [HomePage] {
        guard !enableMinimalisticUI else { return [] }
        var pages: [HomePage] = []
        if shouldShowMusicPlayer { pages.append(.music) }
        if showCalendar { pages.append(.calendar) }
        if showWeatherHomePage { pages.append(.weather) }
        if showGitHubHomePage { pages.append(.github) }
        if showClickUpHomePage { pages.append(.clickup) }
        return notchArranged(pages, order: liveHomePageOrder ?? homePageOrder, id: \.key)
    }

    private var showsPagedHome: Bool {
        homePages.count >= 2
    }
    
    var body: some View {
        Group {
            if !coordinator.firstLaunch {
                mainContent
                    .onAppear {
                        syncCalendarDeferred()
                    }
                    .onChange(of: showCalendar) { _, newValue in
                        syncCalendarDeferred()
                    }
            }
        }
        .transition(coordinator.isSwitchingTabs ? .identity : .opacity)
    }

    private func syncCalendarDeferred() {
        guard showCalendar else {
            showCalendarDeferred = false
            calendarSyncGeneration &+= 1
            return
        }
        let generation = calendarSyncGeneration
        DispatchQueue.main.async {
            if generation == calendarSyncGeneration {
                showCalendarDeferred = true
            }
        }
    }

    private var mainContent: some View {
        Group {
            if enableMinimalisticUI {
                if let overridePayload = minimalisticOverridePayload {
                    ExtensionMinimalisticExperienceView(
                        payload: overridePayload,
                        albumArtNamespace: albumArtNamespace
                    )
                } else {
                    MinimalisticMusicPlayerView(albumArtNamespace: albumArtNamespace)
                }
            } else if showsPagedHome {
                pagedContent
            } else if shouldShowSideLyrics {
                sideLyricsContent
            } else {
                standardContent
            }
        }
        // Comes down as the notch opens; slides in with the tab otherwise.
        .transition(coordinator.isSwitchingTabs
            ? .identity
            : .opacity.animation(.smooth.speed(0.9)).combined(with: .move(edge: .top)))
        .blur(radius: vm.notchState == .closed ? 30 : 0)
        .padding(enableMinimalisticUI ? 0 : 8) //Putting the main padding for home view here for consistency
    }

    /// One page at a time, sliding up and down. A vertical swipe turns the
    /// page (`ContentView.handleNotchSwipe`); so do the icons on the right.
    private var pagedContent: some View {
        let pages = homePages
        let index = min(vm.homePage, pages.count - 1)

        // The pages sit in one vertical strip that slides as a whole, like
        // iOS paging: the page below always comes up from below and the one
        // above always comes down from above, whichever way the reader goes.
        // (Insert/remove transitions got the outgoing page's direction from
        // the previous update, so reversing direction slid pages apart.)
        return HStack(spacing: Self.pageIconColumnSpacing) {
            GeometryReader { geometry in
                let pageHeight = geometry.size.height
                VStack(spacing: Self.homePageGap) {
                    ForEach(pages, id: \.self) { page in
                        pageView(page)
                            .frame(width: geometry.size.width, height: pageHeight, alignment: .topLeading)
                    }
                }
                .offset(y: -CGFloat(index) * (pageHeight + Self.homePageGap))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Cut along the top, where a page slides in under the header, and
            // on the right, where the page icons have their own column. The
            // player reaches a little past this frame at the bottom and the
            // left, as it did before the pages existed; a plain `.clipped()`
            // cut off its bottom edge. The notch's outline still bounds it there.
            .mask {
                Rectangle()
                    .padding(.leading, -40)
                    .padding(.bottom, -80)
            }

            // The page icons get a column of their own, so they never sit on
            // a page's controls. It reaches 4pt into the home view's margin.
            NotchPageDots(
                pages: pages.map { ($0.key, $0.icon) },
                selection: $vm.homePage,
                isArranging: vm.isArrangingLayout,
                reorder: { keys in
                    let merged = notchMergedOrder(visible: keys, previous: homePageOrder)
                    liveHomePageOrder = merged
                    homePageOrder = merged
                },
                finishArranging: { vm.finishArranging() },
                newsPages: ["github", "clickup"]
            )
            .notchArrangeHitArea("home-pages", vm: vm)
            .onChange(of: vm.isArrangingLayout) { _, arranging in
                if !arranging { liveHomePageOrder = nil }
            }
            .frame(width: Self.pageIconColumnWidth - Self.pageIconColumnSpacing)
            .offset(x: 4)
        }
        .onAppear {
            vm.homePageCount = pages.count
            showRequestedPage(in: pages)
            syncCalendarPageState(pages: pages, index: min(vm.homePage, pages.count - 1))
            if pages.contains(.weather) { NotchWeatherManager.shared.refreshIfStale() }
        }
        .onChange(of: pages) { oldPages, newPages in
            vm.homePageCount = newPages.count
            // The player goes for a moment between two videos (a YouTube tab
            // loading the next one): note it, to come back to it below.
            let wasOnMusic = oldPages.indices.contains(vm.homePage) && oldPages[vm.homePage] == .music
            if wasOnMusic && !newPages.contains(.music) {
                returnToMusicDeadline = Date().addingTimeInterval(8)
            }
            // Stay on the same page when one comes or goes before it, as the
            // player does when music starts or stops.
            if oldPages.indices.contains(vm.homePage),
               let kept = newPages.firstIndex(of: oldPages[vm.homePage]) {
                vm.homePage = kept
            } else if vm.homePage >= newPages.count {
                vm.homePage = max(0, newPages.count - 1)
            }
            // The player came back soon after: return to it rather than
            // leaving the reader on the page that slid into its place.
            if !oldPages.contains(.music), let musicIndex = newPages.firstIndex(of: .music),
               let deadline = returnToMusicDeadline {
                returnToMusicDeadline = nil
                if Date() < deadline { vm.homePage = musicIndex }
            }
            syncCalendarPageState(pages: newPages, index: min(vm.homePage, newPages.count - 1))
        }
        .onChange(of: vm.requestedHomePage) { _, _ in
            showRequestedPage(in: pages)
        }
        .onChange(of: vm.homePage) { _, newIndex in
            syncCalendarPageState(pages: pages, index: min(newIndex, pages.count - 1))
        }
        .onChange(of: vm.notchState) { _, _ in
            syncCalendarPageState(pages: pages, index: min(vm.homePage, pages.count - 1))
        }
        .onDisappear {
            GitHubPRManager.shared.setPageVisible(false)
            vm.homeGitHubPageIsCurrent = false
            vm.homeClickUpPageIsCurrent = false
            vm.homePageCount = 0
            vm.homeWeatherPageIsCurrent = false
            if HomePagingState.calendarPageIsCurrent {
                HomePagingState.calendarPageIsCurrent = false
                vm.homeCalendarPageChanged()
            }
            vm.isHoveringCalendar = false
        }
    }

    /// Turns to the page a badge asked for, if Home has it.
    private func showRequestedPage(in pages: [HomePage]) {
        guard let key = vm.requestedHomePage else { return }
        vm.requestedHomePage = nil
        if let index = pages.firstIndex(where: { $0.key == key }), index != vm.homePage {
            withAnimation(DynamicIslandViewModel.homePageAnimation) {
                vm.homePage = index
            }
        }
    }

    /// Tells the sizing code whether the calendar page is the one on screen,
    /// so a month grid gets the notch height it has without the player.
    private func syncCalendarPageState(pages: [HomePage], index: Int) {
        let isGitHub = pages.indices.contains(index) && pages[index] == .github
        GitHubPRManager.shared.setPageVisible(isGitHub && vm.notchState == .open)
        if vm.homeGitHubPageIsCurrent != isGitHub {
            withAnimation(DynamicIslandViewModel.homePageAnimation) {
                vm.homeGitHubPageIsCurrent = isGitHub
            }
        }
        let isClickUp = pages.indices.contains(index) && pages[index] == .clickup
        ClickUpTaskManager.shared.setPageVisible(isClickUp && vm.notchState == .open)
        if vm.homeClickUpPageIsCurrent != isClickUp {
            withAnimation(DynamicIslandViewModel.homePageAnimation) {
                vm.homeClickUpPageIsCurrent = isClickUp
            }
        }
        let isWeather = pages.indices.contains(index) && pages[index] == .weather
        if vm.homeWeatherPageIsCurrent != isWeather {
            withAnimation(DynamicIslandViewModel.homePageAnimation) {
                vm.homeWeatherPageIsCurrent = isWeather
            }
        }
        let isCalendar = pages.indices.contains(index) && pages[index] == .calendar
        guard HomePagingState.calendarPageIsCurrent != isCalendar else { return }
        HomePagingState.calendarPageIsCurrent = isCalendar
        vm.homeCalendarPageChanged()
    }

    /// Room the page icons' column takes from the pages, its spacing included.
    static let pageIconColumnWidth: CGFloat = 19
    static let pageIconColumnSpacing: CGFloat = 2

    /// Space between stacked pages. Matches how far the mask below lets
    /// content overflow, so the next page never peeks in at the bottom.
    private static let homePageGap: CGFloat = 80

    @ViewBuilder
    private func pageView(_ page: HomePage) -> some View {
        switch page {
        case .music:
            if shouldShowSideLyrics {
                sideLyricsContent
            } else {
                standardContent
            }
        case .calendar:
            if showCalendarDeferred {
                StandaloneCalendarView()
                    .onHover { vm.isHoveringCalendar = $0 }
                    .environmentObject(vm)
            }
        case .weather:
            NotchWeatherPage()
        case .github:
            NotchGitHubPage()
        case .clickup:
            NotchClickUpPage()
        }
    }

    /// The player with the mirror beside it, or the calendar alone when
    /// nothing plays. The calendar never shares the player's row: it has its
    /// own Home page.
    private var standardContent: some View {
        HStack(alignment: .top, spacing: SideLyricsLayout.hStackSpacing) {
            if shouldShowMusicPlayer {
                MusicPlayerView(albumArtNamespace: albumArtNamespace)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if showCalendar && showCalendarDeferred {
                StandaloneCalendarView()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onHover { isHovering in
                        vm.isHoveringCalendar = isHovering
                    }
                    .environmentObject(vm)
            }

            if mirrorIsVisible {
                cameraPreview
            }
        }
    }

    private var sideLyricsContent: some View {
        HStack(alignment: .top, spacing: SideLyricsLayout.hStackSpacing) {
            MusicPlayerView(albumArtNamespace: albumArtNamespace)
                .frame(minWidth: SideLyricsLayout.minimumPlayerWidth, maxWidth: .infinity, alignment: .leading)

            // At most the width set in Settings: the notch is sized with room
            // for the page icons' column too (`sideLyricsRequiredNotchWidth`).
            // It shrinks rather than overflow when the notch is tighter than
            // the sizing maths expected: at a fixed width it ran past the
            // page, under the page icons, on a 13" MacBook Air. Its priority
            // lets it take that width first while the player keeps its minimum.
            // As tall as the page, down to the notch's bottom edge, rather
            // than the player's height, which left an empty strip below it.
            LyricsSidePanelView()
                .frame(
                    minWidth: SideLyricsLayout.minimumLyricsPanelWidth,
                    maxWidth: max(SideLyricsLayout.minimumLyricsPanelWidth, lyricsPanelWidth),
                    maxHeight: .infinity,
                    alignment: .topLeading
                )
                .layoutPriority(1)
                .padding(.bottom, -Self.sideLyricsBottomReach)
                .padding(.leading, max(0, -lyricsPanelOffset))
                .offset(x: lyricsPanelOffset)

            if mirrorIsVisible {
                cameraPreview
                    .frame(minWidth: SideLyricsLayout.minimumMirrorWidth, maxWidth: .infinity)
            }
        }
    }

    /// How far the side panel reaches into Home's bottom margin, so it ends
    /// the notch's own inset (12 pt) above its flat bottom edge, not 20 pt:
    /// the gap read as an empty strip. Only the panel: the player staying
    /// put keeps the app icon at its artwork's corner inside the notch.
    static let sideLyricsBottomReach: CGFloat = 8

    private var mirrorIsVisible: Bool {
        Defaults[.showMirror] && webcamManager.cameraAvailable && vm.notchState == .open
    }

    private var cameraPreview: some View {
        CameraPreviewView(webcamManager: webcamManager)
            .scaledToFit()
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
    }

    private var minimalisticOverridePayload: ExtensionNotchExperiencePayload? {
        extensionNotchExperienceManager.minimalisticReplacementPayload()
    }
}

struct MusicSliderView: View {
    @Binding var sliderValue: Double
    @Binding var duration: Double
    @Binding var lastDragged: Date
    var color: NSColor
    @Binding var dragging: Bool
    let currentDate: Date
    let timestampDate: Date
    let elapsedTime: Double
    let playbackRate: Double
    let isPlaying: Bool
    let isLiveStream: Bool
    var onValueChange: (Double) -> Void
    var labelLayout: TimeLabelLayout = .stacked
    var trailingLabel: TrailingLabel = .duration
    var restingTrackHeight: CGFloat = 8
    var draggingTrackHeight: CGFloat = 14
    /// When set, bypasses Defaults[.sliderColor] (used by lock screen appearance).
    var tintOverride: Color? = nil
    /// Greys the track out until it is reached for, the way Apple's transport
    /// sliders do. Opt-in: the notch's own slider is meant to carry the album
    /// colour at rest.
    var desaturatesWhenIdle: Bool = false
    /// Shown centred between the two time labels (stacked layout only).
    var centerAccessory: AnyView? = nil

    @State private var hoverX: CGFloat?
    @State private var trackWidth: CGFloat = 0
    @State private var trackHeight: CGFloat = 0

    enum TimeLabelLayout {
        case stacked
        case inline
    }

    enum TrailingLabel {
        case duration
        case remaining
    }

    var body: some View {
        Group {
            if isLiveStream {
                liveStreamView
            } else {
                switch labelLayout {
                case .stacked:
                    stackedContent
                case .inline:
                    inlineContent
                }
            }
        }
        .onAppear {
            guard !isLiveStream else { return }
            guard !dragging else { return }
            setSliderValueWithoutAnimation(MusicManager.shared.estimatedPlaybackPosition())
        }
        .onChange(of: currentDate) { newDate in
            guard !isLiveStream else { return }
            guard !dragging, timestampDate.timeIntervalSince(lastDragged) > -1 else { return }
            setSliderValueWithoutAnimation(MusicManager.shared.estimatedPlaybackPosition(at: newDate))
        }
        .onChange(of: isPlaying) { _, playing in
            // Snap slider to the exact position when music pauses so
            // the in-flight animation doesn't coast past the true value.
            if !playing {
                sliderValue = MusicManager.shared.estimatedPlaybackPosition()
            }
        }
        .onChange(of: isLiveStream) { isLive in
            if isLive {
                sliderValue = 0
            }
        }
    }

    private func setSliderValueWithoutAnimation(_ value: Double) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            sliderValue = value
        }
    }

    private var stackedContent: some View {
        VStack(spacing: 6) {
            sliderCore
                .frame(height: sliderFrameHeight)

            HStack {
                Text(timeString(from: sliderValue))
                Spacer(minLength: 8)
                Text(trailingTimeText)
            }
            // Centred on the row, whatever the two times' widths.
            .overlay {
                if let centerAccessory {
                    centerAccessory
                        .padding(.horizontal, 48)
                }
            }
            .fontWeight(.medium)
            .foregroundColor(timeLabelColor)
            .font(.system(size: 11, weight: .medium, design: .default).monospacedDigit())
        }
    }

    private var inlineContent: some View {
        HStack(spacing: 6) {
            Text(timeString(from: sliderValue))
                .font(inlineLabelFont)
                .foregroundColor(timeLabelColor)
                .frame(width: 36, alignment: .leading)

            sliderCore
                .frame(height: sliderFrameHeight)
                .frame(maxWidth: .infinity)

            Text(trailingTimeText)
                .font(inlineLabelFont)
                .foregroundColor(timeLabelColor)
                .frame(width: 42, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var liveStreamView: some View {
        switch labelLayout {
        case .stacked:
            LiveStreamProgressIndicator(tint: sliderTint)
                .frame(maxWidth: .infinity)
                .frame(height: sliderFrameHeight)
                
        case .inline:
            HStack(spacing: 6) {
                Spacer()
                    .frame(width: 36)
                LiveStreamProgressIndicator(tint: sliderTint)
                    .frame(maxWidth: .infinity)
                    .frame(height: sliderFrameHeight)

                Spacer()
                    .frame(width: 42)
            }
        }
    }

    @ViewBuilder
    private var sliderCore: some View {
        if hasUsableDuration {
            CustomSlider(
                value: $sliderValue,
                range: 0 ... duration,
                color: sliderTint,
                dragging: $dragging,
                lastDragged: $lastDragged,
                onValueChange: onValueChange,
                restingTrackHeight: restingTrackHeight,
                draggingTrackHeight: draggingTrackHeight,
                desaturatesWhenIdle: desaturatesWhenIdle
            )
            .background {
                GeometryReader { geometry in
                    Color.clear
                        .onAppear {
                            trackWidth = geometry.size.width
                            trackHeight = geometry.size.height
                        }
                        .onChange(of: geometry.size) { _, size in
                            trackWidth = size.width
                            trackHeight = size.height
                        }
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): hoverX = location.x
                case .ended: hoverX = nil
                }
            }
            .overlay(alignment: .topLeading) { hoverTimeTip }
        } else {
            // Non-interactive fallback matching CustomSlider's idle appearance:
            // gray track + colored fill at current estimated position. No seeking
            // allowed until hasUsableDuration becomes true.
            // Use estimated playback position and a surrogate duration so the
            // fill renders meaningfully even before the real duration arrives.
            let estimatedPosition: Double = {
                guard isPlaying else { return min(elapsedTime, duration) }
                let timeDifference = currentDate.timeIntervalSince(timestampDate)
                let estimated = elapsedTime + (timeDifference * playbackRate)
                return min(max(0, estimated), duration)
            }()
            let surrogateDuration = max(1, estimatedPosition * 2, elapsedTime * 2)
            let progress = surrogateDuration > 0 ? min(max(estimatedPosition / surrogateDuration, 0), 1) : 0
            GeometryReader { geometry in
                let width = geometry.size.width
                let trackHeight = restingTrackHeight
                let filledWidth = max(1, width) * progress
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(.gray.opacity(0.3))
                        .frame(height: trackHeight)
                        .cornerRadius(trackHeight / 2)
                        .transaction { $0.disablesAnimations = true }
                    Rectangle()
                        .fill(sliderTint)
                        .frame(width: filledWidth, height: trackHeight)
                        .cornerRadius(trackHeight / 2)
                        .transaction { $0.disablesAnimations = true }
                }
            }
            .frame(height: restingTrackHeight)
        }
    }

    /// The time under the pointer, over the bar, while the pointer rests on
    /// it: where a click would go. Hidden while dragging, where the time
    /// label below already follows the thumb.
    @ViewBuilder
    private var hoverTimeTip: some View {
        if let hoverX, !dragging, trackWidth > 0 {
            let time = MusicSliderView.time(atX: hoverX, width: trackWidth, duration: duration)
            let text = timeString(from: time)
            let tipWidth = NotchTooltipLayer.width(of: text)
            // Level with the pointer, just past its arrow, so nothing above
            // the bar is covered.
            NotchTooltipLayer.bubble(Text(text).monospacedDigit())
                .fixedSize()
                .position(x: MusicSliderView.tipCentreX(pointerX: hoverX, tipWidth: tipWidth, trackWidth: trackWidth),
                          y: trackHeight / 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Clear of the pointer's arrow, which points up and left from its tip.
    static let tipPointerGap: CGFloat = 16

    /// A tip beside the pointer: to its right, or to its left when there's
    /// no room before the track's end.
    static func tipCentreX(pointerX: CGFloat, tipWidth: CGFloat, trackWidth: CGFloat) -> CGFloat {
        let right = pointerX + tipPointerGap + tipWidth / 2
        if right + tipWidth / 2 <= trackWidth { return right }
        return pointerX - 6 - tipWidth / 2
    }

    /// The time at `x` along a track `width` wide.
    static func time(atX x: CGFloat, width: CGFloat, duration: Double) -> Double {
        guard width > 0, duration.isFinite, duration > 0 else { return 0 }
        return Double(min(max(x / width, 0), 1)) * duration
    }

    private var sliderTint: Color {
        if let tintOverride {
            return tintOverride
        }
        switch Defaults[.sliderColor] {
        case .albumArt:
            return Color(nsColor: color).ensureMinimumBrightness(factor: 0.6)
        case .accent:
            return .accentColor
        case .white:
            return .white
        }
    }

    private var timeLabelColor: Color {
        if let tintOverride {
            return tintOverride
        }
        return Defaults[.playerColorTinting]
            ? Color(nsColor: color).ensureMinimumBrightness(factor: 0.6)
            : .gray
    }

    /// Whether the reported duration is one a track could actually have.
    ///
    /// Senders do not always report a usable one — a live stream has none to
    /// give, and some hand back a sentinel or an epoch timestamp instead. The
    /// remaining-time label subtracts the position from it and formats the
    /// result as hours, so an epoch came out on screen as `-1732919508:00:54`.
    /// A day is well past any track and well short of those.
    private var hasUsableDuration: Bool {
        duration.isFinite && duration > 0 && duration <= 24 * 60 * 60
    }

    /// Shown in place of a time there is no sensible value for, rather than a
    /// formatted impossibility.
    private static let unknownTime = "--:--"

    private var trailingTimeText: String {
        guard hasUsableDuration else { return Self.unknownTime }

        switch trailingLabel {
        case .duration:
            return timeString(from: duration)
        case .remaining:
            // A position that is not a position cannot be subtracted from
            // anything, and a negative one would inflate what is left rather
            // than reduce it.
            guard sliderValue.isFinite, sliderValue >= 0 else { return Self.unknownTime }

            let remaining = timeString(from: max(duration - sliderValue, 0))
            // The minus belongs to a time, not to the absence of one: prefixing
            // it unconditionally turned --:-- into ---:--.
            return remaining == Self.unknownTime ? remaining : "-" + remaining
        }
    }

    private var inlineLabelFont: Font {
        .system(size: 11, weight: .medium, design: .default).monospacedDigit()
    }

    private var sliderFrameHeight: CGFloat {
        max(restingTrackHeight, draggingTrackHeight)
    }

    func timeString(from seconds: Double) -> String {
        // Int(_:) traps on a value too large to represent, and NaN has no
        // meaning here either; neither belongs on screen as a time.
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else {
            return Self.unknownTime
        }

        let totalMinutes = Int(seconds) / 60
        let remainingSeconds = Int(seconds) % 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        } else {
            return String(format: "%d:%02d", minutes, remainingSeconds)
        }
    }

}


struct CustomSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var color: Color = .white
    @Binding var dragging: Bool
    @Binding var lastDragged: Date
    var onValueChange: ((Double) -> Void)?
    var thumbSize: CGFloat = 12
    var restingTrackHeight: CGFloat = 8
    var draggingTrackHeight: CGFloat = 14
    /// See `MusicSliderView.desaturatesWhenIdle`.
    var desaturatesWhenIdle: Bool = false
    
    @State private var isHovering: Bool = false
    @Default(.enableRealTimeWaveform) var enableRealTimeWaveform
    @Default(.enableWaveformScrubber) var enableWaveformScrubber

    private var isEngaged: Bool { dragging || isHovering }

    private var trackSaturation: Double {
        desaturatesWhenIdle && !isEngaged ? 0 : 1
    }

    private var trackOpacity: Double {
        guard desaturatesWhenIdle else { return 1 }
        return isEngaged ? 1 : 0.82
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let trackHeight = CGFloat(dragging ? draggingTrackHeight : restingTrackHeight)
            let rangeSpan = range.upperBound - range.lowerBound

            let progress = rangeSpan == .zero ? 0 : (value - range.lowerBound) / rangeSpan
            let filledTrackWidth = min(max(progress, 0), 1) * max(1, width)
            
            let showScrubber = isHovering && enableRealTimeWaveform && enableWaveformScrubber

            ZStack(alignment: .bottomLeading) {
                // Background track
                if showScrubber {
                    RealTimeWaveformScrubberView(
                        color: color,
                        secondaryColor: Defaults[.coloredSpectrogram] ? Color(nsColor: MusicManager.shared.secondaryColor) : nil,
                        progress: progress,
                        minHeight: trackHeight
                    )
                    .frame(height: trackHeight * 3.5)
                    .offset(y: trackHeight * 0.2)
                    .transaction { $0.disablesAnimations = true }
                } else {
                    Rectangle()
                        .fill(.gray.opacity(0.3))
                        .frame(height: trackHeight)
                        .cornerRadius(trackHeight / 2)
                        .transaction { $0.disablesAnimations = true }
                }

                // Filled track
                if !showScrubber {
                    Rectangle()
                        .fill(color)
                        .frame(width: filledTrackWidth, height: trackHeight)
                        .cornerRadius(trackHeight / 2)
                        .transaction { $0.disablesAnimations = true }
                }
            }
            // The track swells from its middle, so it grows into the space
            // above and below equally instead of climbing off the baseline --
            // which is also what leaves it level with the times beside it.
            // The waveform scrubber is the exception: it is 3.5x the track and
            // is drawn to rise out of the bar, so it stays bottom-anchored.
            .frame(
                height: max(restingTrackHeight, draggingTrackHeight),
                alignment: showScrubber ? .bottom : .center
            )
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        withAnimation {
                            dragging = true
                        }
                        let newValue = range.lowerBound + Double(gesture.location.x / width) * rangeSpan
                        value = min(max(newValue, range.lowerBound), range.upperBound)
                    }
                    .onEnded { _ in
                        onValueChange?(value)
                        dragging = false
                        lastDragged = Date()
                    }
            )
            .saturation(trackSaturation)
            // Kept well above the volume bar's resting brightness: a seek bar
            // that fades as far as that one reads as disabled rather than idle.
            .opacity(trackOpacity)
            .animation(.easeOut(duration: 0.2), value: trackSaturation)
            .animation(.easeOut(duration: 0.2), value: trackOpacity)
            .animation(.bouncy.speed(1.4), value: dragging)
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.2)) {
                    isHovering = hovering
                }
            }
        }
    }
}

/// Moon slot: opens the sleep timer picker, and fills in while a timer runs.
struct SleepTimerButton: View {
    @ObservedObject private var sleepTimer = SleepTimerManager.shared
    @ObservedObject private var musicManager = MusicManager.shared
    @State private var isPopoverPresented = false
    @State private var popoverToken = UUID()
    @EnvironmentObject private var vm: DynamicIslandViewModel

    var body: some View {
        HoverButton(
            icon: sleepTimer.isActive ? "moon.zzz.fill" : "moon.zzz",
            iconColor: sleepTimer.isActive ? musicManager.brandAccentColor : .white,
            scale: .medium,
            // moon.zzz is ~3pt taller than its neighbours and its weight (the
            // crescent) sits low: measured, its ink centroid is 1.2pt below the
            // box centre (2.1pt filled) against 0.1-0.35pt for the other
            // controls. Drawn a point smaller and lifted by the difference.
            iconPointSize: 12,
            iconOffsetY: sleepTimer.isActive ? -1.7 : -0.9
        ) {
            isPopoverPresented.toggle()
        }
        .accessibilityLabel("Sleep timer")
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            SleepTimerPopover {
                isPopoverPresented = false
            }
        }
        .onChange(of: isPopoverPresented) { _, presented in
            // Same bookkeeping as the output picker, so the notch stays open
            // while the popover is up.
            vm.setMediaOutputPopoverActive(presented, token: popoverToken)
        }
        .onDisappear {
            vm.setMediaOutputPopoverActive(false, token: popoverToken)
        }
    }
}

/// Laid out like the media output popover: a status section, a divider, then
/// a list of choices.
struct SleepTimerPopover: View {
    @ObservedObject private var sleepTimer = SleepTimerManager.shared
    var dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            statusSection
            Divider()
            choicesSection
            Divider()
            customSection
        }
        .frame(width: 260)
        .padding(16)
    }

    private var statusSection: some View {
        HStack(spacing: 12) {
            Image(systemName: sleepTimer.isActive ? "moon.zzz.fill" : "moon.zzz")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.primary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.secondary.opacity(0.18)))

            VStack(alignment: .leading, spacing: 2) {
                Text("Sleep Timer")
                    .font(.callout.weight(.semibold))
                statusText
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            if sleepTimer.isActive {
                Button("Turn Off") {
                    sleepTimer.cancel()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundColor(.accentColor)
            }
        }
    }

    @ViewBuilder
    private var statusText: some View {
        switch sleepTimer.mode {
        case .off:
            Text("Off")
        case .endOfTrack:
            Text("Stops at the end of this song")
        case .until:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = sleepTimer.remaining(at: context.date) ?? 0
                Text("Stops in \(SleepTimerManager.format(left))")
                    .monospacedDigit()
            }
        }
    }

    private var choicesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Stop playing after")
                .font(.caption)
                .foregroundColor(.secondary)

            VStack(spacing: 6) {
                ForEach(SleepTimerManager.presets, id: \.self) { minutes in
                    choiceRow(title: Self.title(forMinutes: minutes), isSelected: false) {
                        sleepTimer.start(minutes: minutes)
                        dismiss()
                    }
                }
                choiceRow(title: String(localized: "End of Current Song"),
                          isSelected: sleepTimer.mode == .endOfTrack) {
                    sleepTimer.startEndOfTrack()
                    dismiss()
                }
            }
        }
    }

    /// The last custom length, kept so the next time starts from it.
    @AppStorage("sleepTimerCustomMinutes") private var customMinutes: Int = 20

    private var customHours: Binding<Int> {
        Binding(
            get: { customMinutes / 60 },
            set: { customMinutes = $0 * 60 + customMinutes % 60 }
        )
    }

    private var customMinutePart: Binding<Int> {
        Binding(
            get: { customMinutes % 60 },
            set: { customMinutes = (customMinutes / 60) * 60 + $0 }
        )
    }

    private var customSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Custom")
                .font(.caption)
                .foregroundColor(.secondary)

            HStack(spacing: 6) {
                NumberStepperField(value: customHours, range: 0...12)
                Text("h")
                    .foregroundColor(.secondary)
                    .padding(.trailing, 6)
                NumberStepperField(value: customMinutePart, range: 0...59)
                Text("min")
                    .foregroundColor(.secondary)
                Spacer(minLength: 0)
                Button("Start") {
                    sleepTimer.start(minutes: customMinutes)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
                .disabled(customMinutes == 0)
            }
            .font(.callout)
            .padding(.horizontal, 8)
        }
    }

    private func choiceRow(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.12) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static func title(forMinutes minutes: Int) -> String {
        if minutes >= 60 && minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? String(localized: "1 hour") : String(localized: "\(hours) hours")
        }
        if minutes > 60 {
            return String(localized: "\(minutes / 60) h \(minutes % 60) min")
        }
        return String(localized: "\(minutes) minutes")
    }
}

/// A number field with a stepper beside it, the way System Settings sets a
/// number: type it, or click the arrows (hold to repeat, arrow keys work too).
///
/// AppKit controls rather than SwiftUI's, for the native look and because the
/// field has to take the keyboard: the notch is a non-activating panel, so a
/// click alone leaves typing with the app in front. The field activates Atoll
/// and makes its popover key before it starts editing.
struct NumberStepperField: NSViewRepresentable {
    @Binding var value: Int
    let range: ClosedRange<Int>

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSStackView {
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.allowsFloats = false
        formatter.minimum = NSNumber(value: range.lowerBound)
        formatter.maximum = NSNumber(value: range.upperBound)

        let field = ActivatingTextField()
        field.formatter = formatter
        field.alignment = .right
        field.bezelStyle = .roundedBezel
        field.controlSize = .small
        field.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .small), weight: .regular)
        field.integerValue = value
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.fieldCommitted(_:))
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 34).isActive = true

        let stepper = NSStepper()
        stepper.minValue = Double(range.lowerBound)
        stepper.maxValue = Double(range.upperBound)
        stepper.increment = 1
        stepper.valueWraps = false
        stepper.autorepeat = true
        stepper.controlSize = .small
        stepper.integerValue = value
        stepper.target = context.coordinator
        stepper.action = #selector(Coordinator.stepped(_:))

        context.coordinator.field = field
        context.coordinator.stepper = stepper

        let stack = NSStackView(views: [field, stepper])
        stack.orientation = .horizontal
        stack.spacing = 1
        stack.setHuggingPriority(.required, for: .horizontal)
        return stack
    }

    func updateNSView(_ nsView: NSStackView, context: Context) {
        context.coordinator.parent = self
        if let field = context.coordinator.field,
           field.currentEditor() == nil,
           field.integerValue != value {
            field.integerValue = value
        }
        if let stepper = context.coordinator.stepper, stepper.integerValue != value {
            stepper.integerValue = value
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NumberStepperField
        weak var field: NSTextField?
        weak var stepper: NSStepper?

        init(_ parent: NumberStepperField) { self.parent = parent }

        private func apply(_ newValue: Int) {
            let clamped = min(max(newValue, parent.range.lowerBound), parent.range.upperBound)
            if parent.value != clamped { parent.value = clamped }
            stepper?.integerValue = clamped
        }

        @objc func stepped(_ sender: NSStepper) {
            apply(sender.integerValue)
            field?.integerValue = sender.integerValue
        }

        @objc func fieldCommitted(_ sender: NSTextField) {
            apply(sender.integerValue)
            sender.integerValue = parent.value
        }

        /// Follows the typing, so Start uses what is in the field before it
        /// is committed.
        func controlTextDidChange(_ obj: Notification) {
            guard let field, let typed = Int(field.stringValue.filter(\.isNumber)) else { return }
            apply(typed)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field else { return }
            let typed = Int(field.stringValue.filter(\.isNumber)) ?? parent.range.lowerBound
            apply(typed)
            field.integerValue = parent.value
        }
    }

    final class ActivatingTextField: NSTextField {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if !NSApp.isActive {
                NSApp.activate(ignoringOtherApps: true)
            }
            window?.makeKey()
            super.mouseDown(with: event)
        }
    }
}

/// Countdown under the artist while a sleep timer runs, set like the
/// audio-quality line.
struct SleepTimerBadge: View {
    @ObservedObject private var sleepTimer = SleepTimerManager.shared

    var body: some View {
        if sleepTimer.isActive {
            HStack(spacing: 4) {
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: 9, weight: .semibold))
                switch sleepTimer.mode {
                case .until:
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(SleepTimerManager.format(sleepTimer.remaining(at: context.date) ?? 0))
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                    }
                default:
                    Text("End of song")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .foregroundStyle(.white.opacity(0.6))
            .lineLimit(1)
            .notchTooltip(String(localized: "Sleep Timer"))
            .transition(.opacity)
        }
    }
}

/// Views, likes and comments of the playing video, between the progress
/// bar's two times, in their colour and size.
private struct PlayingVideoStats: View {
    let stats: YouTubeVideoStats

    var body: some View {
        HStack(spacing: 10) {
            item("eye", stats.views, label: "views")
            item("hand.thumbsup", stats.likes, label: "likes")
            item("bubble.right", stats.comments, label: "comments")
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .transition(.opacity)
    }

    @ViewBuilder
    private func item(_ symbol: String, _ value: String?, label: String) -> some View {
        if let value {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .medium))
                Text(value)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(value) \(label)"))
        }
    }
}

private struct MediaOutputPickerButton: View {
    /// The device's name beside the icon, in its row above the controls;
    /// the icon alone among the controls.
    var showsName = false
    @ObservedObject private var routeManager = AudioRouteManager.shared
    @StateObject private var volumeModel = MediaOutputVolumeViewModel()
    @State private var isPopoverPresented = false
    @State private var popoverToken = UUID()
    @State private var hovering = false
    @EnvironmentObject private var vm: DynamicIslandViewModel

    var body: some View {
        Group {
            if showsName {
                Button(action: togglePopover) {
                    // White, as the controls below it are; the time labels'
                    // size and weight.
                    HStack(spacing: 5) {
                        Image(systemName: buttonIcon)
                            .font(.system(size: 11, weight: .medium))
                        Text(routeManager.activeDevice?.name ?? String(localized: "Output"))
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.white.opacity(hovering ? 0.14 : 0)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .notchTooltip(String(localized: "Sound Output"))
            } else {
                HoverButton(icon: buttonIcon, iconColor: .white, scale: .medium, action: togglePopover)
            }
        }
        .accessibilityLabel("Media output")
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            MediaOutputSelectorPopover(
                routeManager: routeManager,
                volumeModel: volumeModel,
                onHoverChanged: { _ in }
            ) {
                isPopoverPresented = false
                updatePopoverActivity()
            }
        }
        .onAppear {
            routeManager.refreshDevices()
        }
        .onChange(of: isPopoverPresented) { _, _ in
            updatePopoverActivity()
        }
        .onDisappear {
            vm.setMediaOutputPopoverActive(false, token: popoverToken)
        }
    }

    private var buttonIcon: String {
        routeManager.activeDevice?.iconName ?? "speaker.wave.2"
    }

    private func togglePopover() {
        isPopoverPresented.toggle()
        if isPopoverPresented {
            routeManager.refreshDevices()
        }
    }

    /// Reports whether this picker's popover is open, so the notch knows not to
    /// auto-close while it is.
    ///
    /// Keyed by a token unique to this presenter: several pickers can exist at
    /// once and the notch has to stay open while *any* of them is showing, so
    /// the view model tracks a set of open popovers rather than one flag that
    /// the second picker to close would clear on behalf of the first.
    private func updatePopoverActivity() {
        // Presentation alone, deliberately. Also requiring the pointer to be over
        // the popover raced the notch's own hover tracking: the popover is a
        // separate window, so moving into it reads as leaving the notch, and any
        // moment before the popover reported the pointer let the auto-close timer
        // shut the notch and take the popover with it. This is what the stats,
        // timer and clipboard popovers already do.
        vm.setMediaOutputPopoverActive(isPopoverPresented, token: popoverToken)
    }
}

private struct AirPlayPickerButton: View {
    @ObservedObject private var musicManager = MusicManager.shared
    @ObservedObject private var airPlayManager = AppleMusicAirPlayManager.shared
    @State private var isPopoverPresented = false
    @State private var popoverToken = UUID()
    @EnvironmentObject private var vm: DynamicIslandViewModel

    private var isAppleMusicActive: Bool {
        musicManager.bundleIdentifier == "com.apple.Music"
    }

    var body: some View {
        HoverButton(icon: "airplayaudio", iconColor: .white, scale: .medium) {
            isPopoverPresented.toggle()
            if isPopoverPresented {
                Task { await airPlayManager.refreshDevices() }
            }
        }
        .accessibilityLabel("AirPlay")
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            AirPlaySelectorPopover(
                airPlayManager: airPlayManager,
                onHoverChanged: { _ in }
            ) {
                isPopoverPresented = false
                updatePopoverActivity()
            }
        }
        .onAppear {
            if isAppleMusicActive {
                Task { await airPlayManager.refreshDevices() }
            }
        }
        .onChange(of: isPopoverPresented) { _, _ in
            updatePopoverActivity()
        }
        .onChange(of: musicManager.bundleIdentifier) { _, newBundle in
            if newBundle == "com.apple.Music" {
                Task { await airPlayManager.refreshDevices() }
            }
        }
        .onDisappear {
            vm.setMediaOutputPopoverActive(false, token: popoverToken)
        }
    }

    /// Reports whether this picker's popover is open, so the notch knows not to
    /// auto-close while it is.
    ///
    /// Keyed by a token unique to this presenter: several pickers can exist at
    /// once and the notch has to stay open while *any* of them is showing, so
    /// the view model tracks a set of open popovers rather than one flag that
    /// the second picker to close would clear on behalf of the first.
    private func updatePopoverActivity() {
        // Presentation alone, deliberately. Also requiring the pointer to be over
        // the popover raced the notch's own hover tracking: the popover is a
        // separate window, so moving into it reads as leaving the notch, and any
        // moment before the popover reported the pointer let the auto-close timer
        // shut the notch and take the popover with it. This is what the stats,
        // timer and clipboard popovers already do.
        vm.setMediaOutputPopoverActive(isPopoverPresented, token: popoverToken)
    }
}

struct MediaOutputSelectorPopover: View {
    @ObservedObject var routeManager: AudioRouteManager
    @ObservedObject var volumeModel: MediaOutputVolumeViewModel
    var onHoverChanged: (Bool) -> Void
    var dismiss: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            volumeSection
            Divider()
            devicesSection
        }
        .frame(width: 240)
        .padding(16)
        .onHover { hovering in
            onHoverChanged(hovering)
        }
        .onDisappear {
            onHoverChanged(false)
        }
    }

    private var volumeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    volumeModel.toggleMute()
                } label: {
                    // Half the chip, which is about where Apple puts a glyph
                    // inside a circular one. At 18pt the speaker's waves ran
                    // right up against the edge of the circle.
                    Image(systemName: volumeIconName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.primary)
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(Color.secondary.opacity(0.18))
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)

                Slider(
                    value: Binding(
                        get: { Double(volumeModel.level) },
                        set: { newValue in
                            volumeModel.setVolume(Float(newValue))
                        }
                    ),
                    in: 0 ... 1
                )
                .tint(.accentColor)
            }

            HStack {
                Text("Output volume")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Text(volumePercentage)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Output devices")
                .font(.caption)
                .foregroundColor(.secondary)

            if routeManager.devices.isEmpty {
                Text("No audio outputs available")
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(routeManager.devices) { device in
                            Button {
                                routeManager.select(device: device)
                                dismiss()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: device.iconName)
                                        .font(.system(size: 14, weight: .medium))
                                    Text(device.name)
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    if device.id == routeManager.activeDeviceID {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 12, weight: .bold))
                                    }
                                }
                                .padding(.vertical, 6)
                                .padding(.horizontal, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(device.id == routeManager.activeDeviceID ? Color.primary.opacity(0.12) : .clear)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 240)
            }
        }
    }

    private var volumeIconName: String {
        if volumeModel.isMuted || volumeModel.level <= 0.001 {
            return "speaker.slash.fill"
        } else if volumeModel.level < 0.33 {
            return "speaker.wave.1.fill"
        } else if volumeModel.level < 0.66 {
            return "speaker.wave.2.fill"
        }
        return "speaker.wave.3.fill"
    }

    private var volumePercentage: String {
        "\(Int(round(volumeModel.level * 100)))%"
    }
}

struct AirPlaySelectorPopover: View {
    @ObservedObject var airPlayManager: AppleMusicAirPlayManager
    var onHoverChanged: (Bool) -> Void
    var dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("AirPlay")
                .font(.caption)
                .foregroundColor(.secondary)

            if airPlayManager.devices.isEmpty {
                Text("No AirPlay devices found")
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(airPlayManager.devices) { device in
                            VStack(spacing: 4) {
                                Button {
                                    Task { await airPlayManager.toggleDevice(device) }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: device.iconName)
                                            .font(.system(size: 14, weight: .medium))
                                        Text(device.name)
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        if device.isSelected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 12, weight: .bold))
                                        }
                                    }
                                    .padding(.vertical, 6)
                                    .padding(.horizontal, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(device.isSelected ? Color.primary.opacity(0.12) : .clear)
                                    )
                                }
                                .buttonStyle(.plain)

                                if device.isSelected {
                                    AirPlayVolumeSlider(
                                        airPlayManager: airPlayManager,
                                        deviceID: device.id
                                    )
                                    .padding(.horizontal, 8)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 300)
            }
        }
        .frame(width: 240)
        .padding(16)
        .onHover { hovering in
            onHoverChanged(hovering)
        }
        .onDisappear {
            onHoverChanged(false)
        }
    }
}

/// Local @State slider decoupled from the manager's @Published state.
/// This prevents SwiftUI from resetting the slider position when other
/// published properties on the manager change during a drag.
struct AirPlayVolumeSlider: View {
    @ObservedObject var airPlayManager: AppleMusicAirPlayManager
    let deviceID: String

    @State private var sliderValue: Double = 0
    @State private var isSyncing = false

    var body: some View {
        Slider(value: $sliderValue, in: 0...100)
            .tint(.accentColor)
            .onAppear {
                isSyncing = true
                sliderValue = Double(airPlayManager.currentVolume(for: deviceID))
                isSyncing = false
            }
            .onChange(of: sliderValue) { _, newValue in
                guard !isSyncing else { return }
                airPlayManager.setVolume(Int(newValue), for: deviceID)
            }
    }
}

final class MediaOutputVolumeViewModel: ObservableObject {
    @Published var level: Float
    @Published var isMuted: Bool

    private let controller: SystemVolumeController
    private var cancellables: Set<AnyCancellable> = []

    init(controller: SystemVolumeController = .shared) {
        self.controller = controller
        controller.start()
        level = controller.currentVolume
        isMuted = controller.isMuted

        NotificationCenter.default.publisher(for: .systemVolumeDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let self,
                      let value = notification.userInfo?["value"] as? Float,
                      let muted = notification.userInfo?["muted"] as? Bool else { return }
                self.level = value
                self.isMuted = muted
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .systemAudioRouteDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncFromController()
            }
            .store(in: &cancellables)
    }

    /// How long the volume HUD stays suppressed after a change made from one of
    /// our own controls. Refreshed on every change, so a drag holds it off until
    /// shortly after the last movement.
    private static let ownControlHUDSuppression: TimeInterval = 1.5

    func setVolume(_ value: Float) {
        // The user is already looking at a volume control. Letting the change
        // raise the notch's volume HUD puts a second slider on screen and swaps
        // out the content this one is anchored to, tearing the popover down
        // mid-drag -- which is why the slider could not be dragged at all.
        HUDSuppressionCoordinator.shared.suppressVolumeHUD(for: Self.ownControlHUDSuppression)
        level = value
        if value > 0 {
            isMuted = false
        }
        controller.setVolume(value)
    }

    func toggleMute() {
        HUDSuppressionCoordinator.shared.suppressVolumeHUD(for: Self.ownControlHUDSuppression)
        isMuted.toggle()
        controller.toggleMute()
    }

    private func syncFromController() {
        level = controller.currentVolume
        isMuted = controller.isMuted
    }
}

#Preview {
    NotchHomeView(
        albumArtNamespace: Namespace().wrappedValue
    )
    .environmentObject(DynamicIslandViewModel())
}
