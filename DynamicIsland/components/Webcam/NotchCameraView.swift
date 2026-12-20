/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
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

import AVFoundation
import AVKit
import AppKit
import Defaults
import SwiftUI

enum CameraTabLayout {
    /// The built-in camera's native shape; the notch keeps it while resizing.
    static let aspectRatio: CGFloat = 16 / 9
    static let minimumHeight: CGFloat = 220

    /// Up to three quarters of the screen, like a large FaceTime window.
    static var maximumHeight: CGFloat {
        let screenHeight = NSScreen.main?.frame.height ?? 900
        return max(minimumHeight, screenHeight * 0.75)
    }

    /// The height mid-drag. Kept out of Defaults until the drag ends, so a
    /// resize does not write the preferences file and fan out a change
    /// notification on every frame.
    static var liveHeight: CGFloat?

    static func clampedHeight(_ height: CGFloat) -> CGFloat {
        min(max(height, minimumHeight), maximumHeight)
    }
}

/// The video behind the whole open notch while the Camera tab shows.
/// Lives under the notch content, so the header and tabs float over it.
struct NotchCameraBackdrop: View {
    @ObservedObject private var webcamManager = WebcamManager.shared
    @ObservedObject private var filterRenderer = CameraFilterRenderer.shared

    var body: some View {
        ZStack(alignment: .top) {
            if let previewLayer = webcamManager.previewLayer {
                RetinaCameraPreviewView(previewLayer: previewLayer)
                    // A mirror, not a photo: left stays left.
                    .scaleEffect(x: -1, y: 1)
                    .opacity(webcamManager.isSessionRunning ? 1 : 0)
                    .animation(.smooth(duration: 0.3), value: webcamManager.isSessionRunning)
            }

            // With a filter on, the filtered frames cover the plain preview.
            if filterRenderer.filter != .normal && webcamManager.isSessionRunning {
                FilteredFrameView(layer: filterRenderer.layer)
                    .scaleEffect(x: -1, y: 1)
            }

            // A shade under the header, as FaceTime puts behind its controls,
            // so the white tab and header glyphs read over a bright picture.
            LinearGradient(
                colors: [.black.opacity(0.55), .black.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 70)
        }
        .allowsHitTesting(false)
    }
}

/// The Camera tab's own content: the camera's lifecycle, a placeholder while
/// it starts or when access is off, and the resize handles. The picture itself
/// is `NotchCameraBackdrop`, drawn behind the whole notch.
///
/// The camera runs only while this tab is on screen. Switching tabs or
/// closing the notch turns it off, so the green light never stays on behind
/// a closed notch.
struct NotchCameraView: View {
    @ObservedObject private var webcamManager = WebcamManager.shared
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @Default(.cameraTabHeight) private var cameraTabHeight

    @ObservedObject private var capture = CameraCaptureManager.shared

    @State private var dragStartHeight: CGFloat?
    @State private var isHoveringHandle = false
    @State private var resizeToken = UUID()
    @State private var recordingToken = UUID()
    @State private var flashOpacity: Double = 0
    @State private var isPreviewShown = false
    @State private var isFilterPickerShown = false
    @ObservedObject private var filterRenderer = CameraFilterRenderer.shared
    @State private var previewPlayer: AVPlayer?

    var body: some View {
        ZStack {
            if !webcamManager.isSessionRunning {
                placeholder
            }
            // Shutter flash.
            Color.white
                .opacity(flashOpacity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { statusBanner }
        .overlay(alignment: .bottom) { bottomHandle }
        // The bottom-right corner holds the capture buttons, so only the left
        // corner takes a diagonal resize.
        .overlay(alignment: .bottomLeading) { cornerHandle(side: -1) }
        .overlay(alignment: .bottomTrailing) {
            VStack(alignment: .trailing, spacing: 8) {
                if isFilterPickerShown {
                    filterPicker
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                captureControls
            }
            .padding(.trailing, 6)
            .padding(.bottom, 6)
            .animation(.smooth(duration: 0.25), value: isFilterPickerShown)
        }
        .overlay {
            if isPreviewShown, let item = capture.lastCapture {
                capturePreview(item)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .onAppear { startIfAllowed() }
        .onDisappear {
            closePreview()
            isFilterPickerShown = false
            // Stopping the camera also ends a recording; it is still saved.
            webcamManager.stopSession()
            endResize()
            vm.setAutoCloseSuppression(false, token: recordingToken)
        }
        .onChange(of: capture.isRecording) { _, recording in
            // The notch closing would stop the camera mid-take.
            vm.setAutoCloseSuppression(recording, token: recordingToken)
        }
        .onChange(of: capture.reviewRequestCount) { _, _ in
            // Each new capture opens for review: save it or delete it.
            openPreview()
        }
        .onChange(of: capture.lastCapture?.id) { _, id in
            // Deleted: nothing left to preview.
            if id == nil { closePreview() }
        }
        .onChange(of: capture.lastCapture?.isSaved) { _, saved in
            // Saved: the decision is made, back to the camera. The banner
            // says it went to Photos.
            if saved == true { closePreview() }
        }
        .onChange(of: capture.shutterCount) { _, _ in
            flashOpacity = 0.85
            withAnimation(.easeOut(duration: 0.35)) { flashOpacity = 0 }
        }
        .onChange(of: webcamManager.authorizationStatus) { _, status in
            if status == .authorized { startIfAllowed() }
        }
        .onChange(of: webcamManager.cameraAvailable) { _, available in
            if available { startIfAllowed() }
        }
    }

    // MARK: Capture

    /// Shutter and record, on a dark glass capsule over the video.
    private var captureControls: some View {
        HStack(spacing: 16) {
            if let item = capture.lastCapture {
                thumbnailButton(item)
                    .id(item.id)
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
            }

            Button {
                isFilterPickerShown.toggle()
            } label: {
                Image(systemName: "camera.filters")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(filterRenderer.filter == .normal ? .white : .yellow)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle().fill(.white.opacity(isFilterPickerShown ? 0.25 : 0))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(CaptureButtonStyle())
            .disabled(capture.isRecording)
            .opacity(capture.isRecording ? 0.4 : 1)
            .help("Filters")
            .accessibilityLabel("Filters")

            Button {
                capture.takePhoto()
            } label: {
                ZStack {
                    Circle()
                        .fill(.white)
                        .frame(width: 36, height: 36)
                    Circle()
                        .strokeBorder(.black.opacity(0.25), lineWidth: 1.5)
                        .frame(width: 30, height: 30)
                }
                .contentShape(Circle())
            }
            .buttonStyle(CaptureButtonStyle())
            .disabled(capture.isRecording)
            .opacity(capture.isRecording ? 0.4 : 1)
            .help("Take Photo")
            .accessibilityLabel("Take photo")

            Button {
                capture.toggleRecording()
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(.white, lineWidth: 3)
                        .frame(width: 36, height: 36)
                    RoundedRectangle(cornerRadius: capture.isRecording ? 4 : 13, style: .continuous)
                        .fill(Color.red)
                        .frame(width: capture.isRecording ? 14 : 26, height: capture.isRecording ? 14 : 26)
                }
                .animation(.smooth(duration: 0.25), value: capture.isRecording)
                .contentShape(Circle())
            }
            .buttonStyle(CaptureButtonStyle())
            .help(capture.isRecording ? "Stop Recording" : "Record Video")
            .accessibilityLabel(capture.isRecording ? "Stop recording" : "Record video")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: capture.lastCapture)
        .disabled(!webcamManager.isSessionRunning)
        .opacity(webcamManager.isSessionRunning ? 1 : 0)
        .animation(.smooth(duration: 0.25), value: webcamManager.isSessionRunning)
    }

    /// The latest capture, as in Camera: pops in after each shot, and opens
    /// the preview when clicked.
    private func thumbnailButton(_ item: CameraCaptureManager.CapturedItem) -> some View {
        Button {
            openPreview()
        } label: {
            Image(nsImage: item.thumbnail)
                .resizable()
                .scaledToFill()
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(.white.opacity(0.9), lineWidth: 1.5)
                }
                .overlay(alignment: .topTrailing) {
                    // Not in Photos yet.
                    if !item.isSaved {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().strokeBorder(.white, lineWidth: 1))
                            .offset(x: 3, y: -3)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if item.isVideo {
                        Image(systemName: "play.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(radius: 1)
                            .padding(3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(CaptureButtonStyle())
        .help(item.isVideo ? "Preview Video" : "Preview Photo")
        .accessibilityLabel(item.isVideo ? "Preview last video" : "Preview last photo")
    }

    /// The latest capture, large, over the live picture.
    private func capturePreview(_ item: CameraCaptureManager.CapturedItem) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.black.opacity(0.88))

            Group {
                if item.isVideo, let player = previewPlayer {
                    VideoPlayer(player: player)
                } else {
                    Image(nsImage: item.thumbnail)
                        .resizable()
                        .scaledToFit()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(10)
        }
        .overlay(alignment: .bottom) {
            reviewActions(item)
                .padding(.bottom, 18)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                Button {
                    closePreview()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .help("Close Preview")
                .accessibilityLabel("Close preview")
            }
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .padding(16)
        }
        .onExitCommand { closePreview() }
    }

    /// Delete or Save while the capture is undecided; once saved, a note
    /// saying so and the way to Photos.
    @ViewBuilder
    private func reviewActions(_ item: CameraCaptureManager.CapturedItem) -> some View {
        HStack(spacing: 10) {
            if item.isSaved {
                Label("Saved", systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())

                Button {
                    openPhotosApp()
                } label: {
                    Label("Open in Photos", systemImage: "photo.on.rectangle")
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(CaptureButtonStyle())
            } else {
                Button {
                    capture.deleteLastCapture()
                } label: {
                    Label("Delete", systemImage: "trash")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(CaptureButtonStyle())
                .help(item.isVideo ? "Delete this video" : "Delete this photo")

                Button {
                    capture.saveLastCapture()
                } label: {
                    HStack(spacing: 6) {
                        if capture.isSaving {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "square.and.arrow.down")
                        }
                        Text("Save to Photos")
                    }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(CaptureButtonStyle())
                .disabled(capture.isSaving)
                .keyboardShortcut(.defaultAction)
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(.smooth(duration: 0.2), value: item.isSaved)
    }

    private func openPreview() {
        guard let item = capture.lastCapture else { return }
        if let url = item.videoURL {
            let player = AVPlayer(url: url)
            previewPlayer = player
            player.play()
        }
        withAnimation(.smooth(duration: 0.25)) { isPreviewShown = true }
    }

    private func closePreview() {
        previewPlayer?.pause()
        previewPlayer = nil
        withAnimation(.smooth(duration: 0.2)) { isPreviewShown = false }
    }

    private func openPhotosApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// The looks to choose from, as a strip of chips above the controls.
    private var filterPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(CameraFilter.allCases) { filter in
                    let selected = filterRenderer.filter == filter
                    Button {
                        filterRenderer.filter = filter
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: filter.symbol)
                                .font(.system(size: 11, weight: .semibold))
                            Text(filter.title)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(selected ? .black : .white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule().fill(selected ? Color.yellow : Color.white.opacity(0.12))
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(CaptureButtonStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .claimsHorizontalSwipe()
        .frame(maxWidth: 420)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
    }

    /// Recording time while recording; otherwise a brief word on the last save.
    @ViewBuilder
    private var statusBanner: some View {
        Group {
            if capture.isApplyingFilter {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Applying filter…")
                }
            } else if capture.isRecording, let start = capture.recordingStartedAt {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 7, height: 7)
                    TimelineView(.periodic(from: start, by: 1)) { context in
                        Text(SleepTimerManager.format(max(0, context.date.timeIntervalSince(start))))
                            .monospacedDigit()
                    }
                }
            } else {
                switch capture.status {
                case .idle:
                    EmptyView()
                case let .saved(isVideo):
                    Label(isVideo ? "Video saved to Photos" : "Photo saved to Photos",
                          systemImage: "checkmark.circle.fill")
                case .deleted:
                    Label("Deleted", systemImage: "trash")
                case let .failed(message):
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                }
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
        .opacity(capture.isRecording || capture.isApplyingFilter || capture.status != .idle ? 1 : 0)
        .animation(.smooth(duration: 0.25), value: capture.status)
        .animation(.smooth(duration: 0.25), value: capture.isRecording)
        .allowsHitTesting(false)
    }

    // MARK: Resizing

    /// The grab bar along the bottom edge: drag down to grow, up to shrink.
    private var bottomHandle: some View {
        Capsule()
            .fill(.white.opacity(isHoveringHandle || dragStartHeight != nil ? 0.9 : 0.45))
            .frame(width: 44, height: 5)
            .shadow(color: .black.opacity(0.4), radius: 2)
            .frame(width: 120, height: 22)
            .overlay {
                ResizeHandleArea(
                    cursor: .resizeUpDown,
                    onHover: { isHoveringHandle = $0 },
                    onDrag: { translation in resize(by: translation, cornerSide: nil) },
                    onEnd: { endResize() }
                )
            }
            .help("Drag to resize")
    }

    /// The bottom-left corner, which takes sideways drags too.
    private func cornerHandle(side: CGFloat) -> some View {
        ResizeHandleArea(
            cursor: .crosshair,
            onHover: { _ in },
            onDrag: { translation in resize(by: translation, cornerSide: side) },
            onEnd: { endResize() }
        )
        .frame(width: 28, height: 28)
    }

    /// `translation` is in screen points, downward and rightward positive,
    /// measured from where the drag began.
    private func resize(by translation: CGSize, cornerSide: CGFloat?) {
        if dragStartHeight == nil {
            dragStartHeight = CameraTabLayout.clampedHeight(cameraTabHeight)
            vm.setAutoCloseSuppression(true, token: resizeToken)
        }
        guard let start = dragStartHeight else { return }

        var delta = translation.height
        if let side = cornerSide {
            // The notch is centred, so a corner moved sideways by dx
            // widens it by 2dx; keep 16:9 by turning that into height.
            let fromWidth = side * translation.width * 2 / CameraTabLayout.aspectRatio
            if abs(fromWidth) > abs(delta) { delta = fromWidth }
        }
        let height = CameraTabLayout.clampedHeight(start + delta).rounded()
        if height != CameraTabLayout.liveHeight {
            CameraTabLayout.liveHeight = height
            vm.applyLiveTabResize()
        }
    }

    private func endResize() {
        if let live = CameraTabLayout.liveHeight {
            // Same size the drag left it at, so saving it changes nothing on screen.
            cameraTabHeight = live
            CameraTabLayout.liveHeight = nil
        }
        dragStartHeight = nil
        vm.setAutoCloseSuppression(false, token: resizeToken)
    }

    // MARK: Placeholder

    @ViewBuilder
    private var placeholder: some View {
        let denied = webcamManager.authorizationStatus == .denied
            || webcamManager.authorizationStatus == .restricted

        VStack(spacing: 8) {
            Image(systemName: denied ? "exclamationmark.triangle" : "web.camera")
                .font(.system(size: 28))
                .foregroundStyle(.gray)

            if denied {
                Text("Camera access is off")
                    .font(.caption)
                    .foregroundColor(.gray)
                Button("Open Privacy Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundColor(.accentColor)
            } else if !webcamManager.cameraAvailable && webcamManager.authorizationStatus == .authorized {
                Text("No camera found")
                    .font(.caption)
                    .foregroundColor(.gray)
            } else {
                Text("Starting camera…")
                    .font(.caption)
                    .foregroundColor(.gray)
            }
        }
    }

    private func startIfAllowed() {
        switch webcamManager.authorizationStatus {
        case .authorized:
            if webcamManager.cameraAvailable, !webcamManager.isSessionRunning {
                webcamManager.startSession()
            }
        case .notDetermined:
            // Asks once; the onChange above starts the camera when it is granted.
            webcamManager.checkAndRequestVideoAuthorization()
        default:
            break
        }
    }
}

/// Hosts the preview layer at the screen's pixel density.
///
/// A layer handed to a view by hand keeps a contentsScale of 1, so on a
/// Retina display the preview was drawn at half resolution and scaled up --
/// soft however good the camera feed was.
struct RetinaCameraPreviewView: NSViewRepresentable {
    let previewLayer: AVCaptureVideoPreviewLayer

    func makeNSView(context: Context) -> PreviewHostView {
        let view = PreviewHostView()
        previewLayer.videoGravity = .resizeAspectFill
        view.layer = previewLayer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: PreviewHostView, context: Context) {
        if nsView.layer !== previewLayer {
            nsView.layer = previewLayer
        }
        nsView.syncLayer()
    }

    final class PreviewHostView: NSView {
        override func layout() {
            super.layout()
            syncLayer()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            syncLayer()
        }

        func syncLayer() {
            guard let layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.frame = bounds
            layer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            CATransaction.commit()
        }
    }
}

/// Presses in a little, like the shutter in Camera.
private struct CaptureButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.smooth(duration: 0.15), value: configuration.isPressed)
    }
}

/// Hosts the filter renderer's layer, kept at the view's size and the
/// screen's pixel density.
struct FilteredFrameView: NSViewRepresentable {
    let layer: CALayer

    func makeNSView(context: Context) -> RetinaCameraPreviewView.PreviewHostView {
        let view = RetinaCameraPreviewView.PreviewHostView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: RetinaCameraPreviewView.PreviewHostView, context: Context) {
        if nsView.layer !== layer {
            nsView.layer = layer
        }
        nsView.syncLayer()
    }
}

/// A resize grip that works the way a window edge does.
///
/// AppKit rather than a SwiftUI drag, for two reasons. It takes the first
/// click even when the notch is not the key window -- right after the camera
/// permission prompt it was not, and that click went to focusing the panel, so
/// the drag never began. And it follows the pointer in screen coordinates for
/// the whole drag, also once the pointer is past the notch's bottom edge,
/// without the notch's own swipe gestures competing for it.
struct ResizeHandleArea: NSViewRepresentable {
    let cursor: NSCursor
    let onHover: (Bool) -> Void
    let onDrag: (CGSize) -> Void
    let onEnd: () -> Void

    func makeNSView(context: Context) -> HandleView {
        let view = HandleView()
        view.configure(with: self)
        return view
    }

    func updateNSView(_ nsView: HandleView, context: Context) {
        nsView.configure(with: self)
    }

    final class HandleView: NSView {
        private var cursor: NSCursor = .arrow
        private var onHover: (Bool) -> Void = { _ in }
        private var onDrag: (CGSize) -> Void = { _ in }
        private var onEnd: () -> Void = {}
        private var dragOrigin: NSPoint?
        private var trackingArea: NSTrackingArea?

        func configure(with handle: ResizeHandleArea) {
            cursor = handle.cursor
            onHover = handle.onHover
            onDrag = handle.onDrag
            onEnd = handle.onEnd
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func cursorUpdate(with event: NSEvent) { cursor.set() }
        override func mouseEntered(with event: NSEvent) {
            cursor.set()
            onHover(true)
        }
        override func mouseExited(with event: NSEvent) {
            if dragOrigin == nil { NSCursor.arrow.set() }
            onHover(false)
        }

        override func mouseDown(with event: NSEvent) {
            dragOrigin = NSEvent.mouseLocation
            cursor.set()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let origin = dragOrigin else { return }
            let now = NSEvent.mouseLocation
            // Screen y grows upward; the handle wants downward positive.
            onDrag(CGSize(width: now.x - origin.x, height: origin.y - now.y))
        }

        override func mouseUp(with event: NSEvent) {
            guard dragOrigin != nil else { return }
            dragOrigin = nil
            onEnd()
            let inside = bounds.contains(convert(event.locationInWindow, from: nil))
            if !inside { NSCursor.arrow.set() }
        }
    }
}
