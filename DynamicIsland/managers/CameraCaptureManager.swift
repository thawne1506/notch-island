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
import AppKit
import Foundation
import Photos

/// Takes photos and records video from the Camera tab.
///
/// Nothing goes to Photos on its own: each capture opens in a preview where
/// the user saves or deletes it. A capture left undecided is saved rather
/// than lost when the next one replaces it.
final class CameraCaptureManager: NSObject, ObservableObject {
    static let shared = CameraCaptureManager()

    enum Status: Equatable {
        case idle
        case saved(isVideo: Bool)
        case deleted
        case failed(String)
    }

    struct CapturedItem: Identifiable, Equatable {
        let id = UUID()
        let thumbnail: NSImage
        /// The photo as encoded by the camera, saved byte for byte.
        let photoData: Data?
        /// The recorded file, kept until saved or deleted.
        let videoURL: URL?
        var isSaved = false

        var isVideo: Bool { videoURL != nil }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.isSaved == rhs.isSaved
        }
    }

    @Published private(set) var isRecording = false
    @Published private(set) var recordingStartedAt: Date?
    /// Bumped on every shot, for the shutter flash.
    @Published private(set) var shutterCount = 0
    @Published private(set) var status: Status = .idle
    /// The latest photo or video, for the thumbnail and the preview.
    @Published private(set) var lastCapture: CapturedItem?
    /// Bumped when a new capture is ready, so the tab opens its preview.
    @Published private(set) var reviewRequestCount = 0
    @Published private(set) var isSaving = false
    /// True while a recorded video is being written out through its filter.
    @Published private(set) var isApplyingFilter = false

    /// The filter a recording started with; a change mid-take does not split it.
    private var recordingFilter: CameraFilter = .normal
    /// The filter showing when the shutter was pressed.
    private var photoFilter: CameraFilter = .normal

    private var statusResetWork: DispatchWorkItem?

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationWillTerminate),
            name: NSApplication.willTerminateNotification,
            object: nil
        )
    }

    // MARK: Quit

    /// Keeps an undecided capture when Atoll quits, so quitting never loses one.
    ///
    /// Runs synchronously: the process ends right after this returns. Photos
    /// cannot ask for permission while the app is quitting, so without it the
    /// capture goes to ~/Pictures/Notch Island instead.
    @objc private func applicationWillTerminate() {
        guard let item = lastCapture, !item.isSaved else { return }
        defer {
            if let url = item.videoURL { try? FileManager.default.removeItem(at: url) }
        }

        let authorization = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if authorization == .authorized || authorization == .limited {
            do {
                try PHPhotoLibrary.shared().performChangesAndWait {
                    let request = PHAssetCreationRequest.forAsset()
                    if let url = item.videoURL {
                        request.addResource(with: .video, fileURL: url, options: nil)
                    } else if let data = item.photoData {
                        request.addResource(with: .photo, data: data, options: nil)
                    }
                }
                return
            } catch {
                NSLog("Atoll: saving capture to Photos on quit failed: \(error.localizedDescription)")
            }
        }
        saveToPicturesFolder(item)
    }

    private func saveToPicturesFolder(_ item: CapturedItem) {
        let fileManager = FileManager.default
        guard let pictures = fileManager.urls(for: .picturesDirectory, in: .userDomainMask).first else { return }
        let folder = pictures.appendingPathComponent("Notch Island", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "Notch Island \(formatter.string(from: Date()))"

        if let url = item.videoURL {
            try? fileManager.copyItem(at: url, to: folder.appendingPathComponent(name).appendingPathExtension("mov"))
        } else if let data = item.photoData {
            try? data.write(to: folder.appendingPathComponent(name).appendingPathExtension("jpg"))
        }
    }

    // MARK: Photo

    @MainActor
    func takePhoto() {
        shutterCount += 1
        photoFilter = CameraFilterRenderer.shared.filter
        WebcamManager.shared.capturePhoto(delegate: self)
    }

    // MARK: Video

    @MainActor
    func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    @MainActor
    func startRecording() {
        guard !isRecording else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Atoll-\(UUID().uuidString)")
            .appendingPathExtension("mov")

        // Asks for the microphone the first time; records without sound if
        // it is refused rather than not recording at all.
        recordingFilter = CameraFilterRenderer.shared.filter
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            WebcamManager.shared.startRecording(to: url, includeAudio: granted, delegate: self)
        }
        isRecording = true
        recordingStartedAt = Date()
    }

    @MainActor
    func stopRecording() {
        guard isRecording else { return }
        WebcamManager.shared.stopRecording()
    }

    // MARK: Review

    /// Adds the capture under review to Photos.
    @MainActor
    func saveLastCapture() {
        guard let item = lastCapture, !item.isSaved, !isSaving else { return }
        isSaving = true
        save(item) { [weak self] success in
            guard let self else { return }
            self.isSaving = false
            if success, self.lastCapture?.id == item.id {
                self.lastCapture?.isSaved = true
            }
        }
    }

    /// Throws away the capture under review without saving it.
    @MainActor
    func deleteLastCapture() {
        guard let item = lastCapture else { return }
        if let url = item.videoURL {
            try? FileManager.default.removeItem(at: url)
        }
        lastCapture = nil
        report(.deleted)
    }

    /// Makes `item` the capture under review and asks for its preview. One it
    /// replaces is saved if the user never decided, so a capture is never lost
    /// silently; its file is removed once no longer needed.
    private func present(_ item: CapturedItem) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let previous = self.lastCapture {
                if previous.isSaved {
                    if let url = previous.videoURL { try? FileManager.default.removeItem(at: url) }
                } else {
                    self.save(previous) { _ in
                        if let url = previous.videoURL { try? FileManager.default.removeItem(at: url) }
                    }
                }
            }
            self.lastCapture = item
            self.reviewRequestCount += 1
        }
    }

    private func videoThumbnail(for url: URL, completion: @escaping (NSImage?) -> Void) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        generator.generateCGImageAsynchronously(for: .zero) { image, _, _ in
            completion(image.map { NSImage(cgImage: $0, size: .zero) })
        }
    }

    // MARK: Photos

    /// Adds `item` to Photos; `completion` runs on the main queue.
    private func save(_ item: CapturedItem, completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] authorization in
            guard authorization == .authorized || authorization == .limited else {
                self?.report(.failed(String(localized: "Allow Notch Island to add to Photos in System Settings")))
                DispatchQueue.main.async { completion(false) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                if let url = item.videoURL {
                    // Copied rather than moved: the preview may still be playing it.
                    request.addResource(with: .video, fileURL: url, options: nil)
                } else if let data = item.photoData {
                    request.addResource(with: .photo, data: data, options: nil)
                }
            }) { success, error in
                if success {
                    self?.report(.saved(isVideo: item.isVideo))
                } else {
                    self?.report(.failed(error?.localizedDescription ?? String(localized: "Could not save to Photos")))
                }
                DispatchQueue.main.async { completion(success) }
            }
        }
    }

    private func report(_ newStatus: Status) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.status = newStatus
            self.statusResetWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.status = .idle }
            self.statusResetWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
        }
    }
}

extension CameraCaptureManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation(), let image = NSImage(data: data) else {
            report(.failed(error?.localizedDescription ?? String(localized: "Could not take the photo")))
            return
        }
        let finalData = CameraFilterRenderer.shared.filteredPhotoData(data, filter: photoFilter)
        present(CapturedItem(thumbnail: NSImage(data: finalData) ?? image, photoData: finalData, videoURL: nil))
    }
}

extension CameraCaptureManager: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async {
            self.isRecording = false
            self.recordingStartedAt = nil
        }

        // Stopping the camera (leaving the tab, closing the notch) ends a
        // recording with an "error" whose file is nonetheless complete.
        let finished = error == nil
            || ((error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
        guard finished, FileManager.default.fileExists(atPath: outputFileURL.path) else {
            try? FileManager.default.removeItem(at: outputFileURL)
            report(.failed(error?.localizedDescription ?? String(localized: "Could not record the video")))
            return
        }

        let filter = recordingFilter
        guard filter != .normal else {
            presentVideo(at: outputFileURL)
            return
        }
        DispatchQueue.main.async { self.isApplyingFilter = true }
        CameraFilterRenderer.shared.exportFilteredVideo(outputFileURL, filter: filter) { [weak self] filteredURL in
            DispatchQueue.main.async { self?.isApplyingFilter = false }
            if let filteredURL {
                try? FileManager.default.removeItem(at: outputFileURL)
                self?.presentVideo(at: filteredURL)
            } else {
                // Better the take without its filter than no take at all.
                self?.presentVideo(at: outputFileURL)
            }
        }
    }

    private func presentVideo(at url: URL) {
        videoThumbnail(for: url) { [weak self] image in
            let thumbnail = image ?? NSImage(systemSymbolName: "video.fill", accessibilityDescription: nil) ?? NSImage()
            self?.present(CapturedItem(thumbnail: thumbnail, photoData: nil, videoURL: url))
        }
    }
}
