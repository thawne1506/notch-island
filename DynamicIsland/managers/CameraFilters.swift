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
import CoreImage
import CoreImage.CIFilterBuiltins
import Metal

/// Looks for the Camera tab, built from Core Image's own filters: colour
/// treatments and the fun-house distortions.
enum CameraFilter: String, CaseIterable, Identifiable {
    case normal
    case sepia
    case blackAndWhite
    case comic
    case thermal
    case xRay
    case glow
    case popArt
    case pencil
    case kaleidoscope
    case twirl
    case bulge
    case squeeze

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: return String(localized: "Normal")
        case .sepia: return String(localized: "Sepia")
        case .blackAndWhite: return String(localized: "Black & White")
        case .comic: return String(localized: "Comic")
        case .thermal: return String(localized: "Thermal")
        case .xRay: return String(localized: "X-Ray")
        case .glow: return String(localized: "Glow")
        case .popArt: return String(localized: "Pop Art")
        case .pencil: return String(localized: "Pencil")
        case .kaleidoscope: return String(localized: "Kaleidoscope")
        case .twirl: return String(localized: "Twirl")
        case .bulge: return String(localized: "Bulge")
        case .squeeze: return String(localized: "Squeeze")
        }
    }

    var symbol: String {
        switch self {
        case .normal: return "circle.slash"
        case .sepia: return "camera.filters"
        case .blackAndWhite: return "circle.lefthalf.filled"
        case .comic: return "bubble.left.fill"
        case .thermal: return "thermometer.sun.fill"
        case .xRay: return "rays"
        case .glow: return "sparkles"
        case .popArt: return "paintpalette.fill"
        case .pencil: return "pencil.and.scribble"
        case .kaleidoscope: return "hexagon.fill"
        case .twirl: return "tornado"
        case .bulge: return "circle.circle.fill"
        case .squeeze: return "arrow.down.right.and.arrow.up.left"
        }
    }

    /// The filtered image, cropped back to the input's frame.
    func apply(to image: CIImage) -> CIImage {
        let extent = image.extent
        let center = CIVector(x: extent.midX, y: extent.midY)
        let radius = min(extent.width, extent.height) * 0.45

        let output: CIImage?
        switch self {
        case .normal:
            return image
        case .sepia:
            let filter = CIFilter.sepiaTone()
            filter.inputImage = image
            filter.intensity = 0.9
            output = filter.outputImage
        case .blackAndWhite:
            let filter = CIFilter.photoEffectNoir()
            filter.inputImage = image
            output = filter.outputImage
        case .comic:
            let filter = CIFilter.comicEffect()
            filter.inputImage = image
            output = filter.outputImage
        case .thermal:
            let filter = CIFilter.thermal()
            filter.inputImage = image
            output = filter.outputImage
        case .xRay:
            let filter = CIFilter.xRay()
            filter.inputImage = image
            output = filter.outputImage
        case .glow:
            let filter = CIFilter.bloom()
            filter.inputImage = image
            filter.radius = Float(min(extent.width, extent.height) * 0.02)
            filter.intensity = 1
            output = filter.outputImage
        case .popArt:
            let posterize = CIFilter.colorPosterize()
            posterize.inputImage = image
            posterize.levels = 4
            let vibrance = CIFilter.vibrance()
            vibrance.inputImage = posterize.outputImage
            vibrance.amount = 1
            output = vibrance.outputImage
        case .pencil:
            let mono = CIFilter.photoEffectMono()
            mono.inputImage = image
            let edges = CIFilter.lineOverlay()
            edges.inputImage = mono.outputImage
            edges.nrSharpness = 0.7
            edges.edgeIntensity = 1.2
            edges.threshold = 0.1
            // The overlay draws dark strokes on clear; set them on paper.
            output = edges.outputImage?.composited(over: CIImage(color: .white).cropped(to: extent))
        case .kaleidoscope:
            let filter = CIFilter.kaleidoscope()
            filter.inputImage = image
            filter.center = CGPoint(x: extent.midX, y: extent.midY)
            filter.count = 6
            filter.angle = 0
            output = filter.outputImage
        case .twirl:
            let filter = CIFilter.twirlDistortion()
            filter.inputImage = image
            filter.center = CGPoint(x: center.x, y: center.y)
            filter.radius = Float(radius)
            filter.angle = .pi
            output = filter.outputImage
        case .bulge:
            let filter = CIFilter.bumpDistortion()
            filter.inputImage = image
            filter.center = CGPoint(x: center.x, y: center.y)
            filter.radius = Float(radius)
            filter.scale = 0.6
            output = filter.outputImage
        case .squeeze:
            let filter = CIFilter.pinchDistortion()
            filter.inputImage = image
            filter.center = CGPoint(x: center.x, y: center.y)
            filter.radius = Float(radius)
            filter.scale = 0.6
            output = filter.outputImage
        }
        return (output ?? image).cropped(to: extent)
    }
}

/// Draws the camera through the chosen filter into a layer, frame by frame,
/// and applies the same filter to photos and recorded videos.
final class CameraFilterRenderer: ObservableObject {
    static let shared = CameraFilterRenderer()

    @Published var filter: CameraFilter = .normal {
        didSet { updateFrameHandler() }
    }

    /// Shows the filtered frames. Its contents are the latest one.
    let layer: CALayer = {
        let layer = CALayer()
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        return layer
    }()

    let context: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
        }
        return CIContext(options: [.cacheIntermediates: false])
    }()

    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let lock = NSLock()
    private var isRendering = false

    private init() {}

    /// Frames are only pulled while a filter is on; "Normal" uses the
    /// camera's own preview, which costs nothing.
    private func updateFrameHandler() {
        let current = filter
        guard current != .normal else {
            WebcamManager.shared.frameHandler = nil
            layer.contents = nil
            return
        }
        WebcamManager.shared.frameHandler = { [weak self] pixelBuffer in
            self?.render(pixelBuffer, with: current)
        }
    }

    private func render(_ pixelBuffer: CVPixelBuffer, with filter: CameraFilter) {
        // Drop a frame rather than queue it behind one still rendering.
        let busy = lock.withLock { () -> Bool in
            if isRendering { return true }
            isRendering = true
            return false
        }
        guard !busy else { return }
        defer { lock.withLock { isRendering = false } }

        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let output = filter.apply(to: image)
        guard let cgImage = context.createCGImage(output, from: image.extent, format: .RGBA8, colorSpace: colorSpace) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.filter == filter else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.layer.contents = cgImage
            CATransaction.commit()
        }
    }

    /// The photo as JPEG through `filter`, or the original when nothing applies.
    func filteredPhotoData(_ data: Data, filter: CameraFilter) -> Data {
        guard filter != .normal,
              let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
              let jpeg = context.jpegRepresentation(of: filter.apply(to: image), colorSpace: colorSpace,
                                                     options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.92])
        else { return data }
        return jpeg
    }

    /// Writes `source` through `filter` to a new file, sound kept.
    func exportFilteredVideo(_ source: URL, filter: CameraFilter, completion: @escaping (URL?) -> Void) {
        let asset = AVURLAsset(url: source)
        let composition = AVMutableVideoComposition(asset: asset) { request in
            let output = filter.apply(to: request.sourceImage.clampedToExtent())
                .cropped(to: request.sourceImage.extent)
            request.finish(with: output, context: nil)
        }
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            completion(nil)
            return
        }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("Atoll-\(UUID().uuidString)")
            .appendingPathExtension("mov")
        export.videoComposition = composition
        export.outputURL = destination
        export.outputFileType = .mov
        export.exportAsynchronously {
            completion(export.status == .completed ? destination : nil)
        }
    }
}
