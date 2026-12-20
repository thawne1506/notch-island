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

import AppKit
import Combine
import Foundation

/// The format Apple Music is streaming the current track in.
struct AudioQuality: Equatable {
    enum Tier: Equatable {
        case lossless
        case hiResLossless
        case dolbyAtmos
        case aac
    }

    let tier: Tier
    let codec: String
    let sampleRate: Int?
    let bitDepth: Int?
    let bitrateKbps: Int?

    /// The badge text, as Apple Music words it.
    var title: String {
        switch tier {
        case .lossless: return "Lossless"
        case .hiResLossless: return "Hi-Res Lossless"
        case .dolbyAtmos: return "Dolby Atmos"
        case .aac: return "AAC"
        }
    }

    /// "24-bit 44.1 kHz ALAC", "256 kbps AAC" and the like.
    var detail: String {
        var parts: [String] = []
        if let bitDepth { parts.append("\(bitDepth)-bit") }
        if let sampleRate { parts.append(Self.formatKilohertz(sampleRate)) }
        if let bitrateKbps { parts.append("\(bitrateKbps) kbps") }
        parts.append(codec)
        return parts.joined(separator: " ")
    }

    var symbol: String {
        switch tier {
        case .dolbyAtmos: return "spatial.audio"
        default: return "waveform"
        }
    }

    private static func formatKilohertz(_ hertz: Int) -> String {
        let formatter = NumberFormatter()
        formatter.locale = .current
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        let value = formatter.string(from: NSNumber(value: Double(hertz) / 1000)) ?? "\(hertz / 1000)"
        return "\(value) kHz"
    }

    /// Parses the variant Music logs when a track starts playing, such as
    /// `audio-alac-stereo-44100-24` (ALAC, 44.1 kHz, 24-bit) or
    /// `audio-stereo-256` (256 kbps AAC).
    static func parse(audioGroup: String) -> AudioQuality? {
        let parts = audioGroup.lowercased().split(separator: "-").map(String.init)
        guard parts.first == "audio" else { return nil }
        let numbers = parts.compactMap(Int.init)

        if parts.contains(where: { $0.contains("atmos") || $0 == "ec3" || $0 == "joc" }) {
            return AudioQuality(tier: .dolbyAtmos, codec: "Dolby Atmos",
                                sampleRate: nil, bitDepth: nil, bitrateKbps: nil)
        }

        if parts.contains("alac") {
            let rate = numbers.first { $0 >= 8000 }
            let depth = numbers.first { [16, 20, 24, 32].contains($0) }
            // Apple calls anything above 48 kHz Hi-Res.
            let tier: Tier = (rate ?? 0) > 48_000 ? .hiResLossless : .lossless
            return AudioQuality(tier: tier, codec: "ALAC",
                                sampleRate: rate, bitDepth: depth, bitrateKbps: nil)
        }

        let bitrate = numbers.first { $0 > 0 && $0 < 1000 }
        return AudioQuality(tier: .aac, codec: "AAC",
                            sampleRate: nil, bitDepth: nil, bitrateKbps: bitrate)
    }

    /// Pulls the `AudioGroup` token out of one line of `log` output.
    static func parse(logLine: String) -> AudioQuality? {
        guard let start = logLine.range(of: "[AudioGroup ") else { return nil }
        let rest = logLine[start.upperBound...]
        guard let end = rest.firstIndex(of: "]") else { return nil }
        return parse(audioGroup: String(rest[..<end]))
    }
}

/// Watches the unified log for the format Apple Music starts each track in.
///
/// Music's scripting dictionary gives only the sample rate of a streamed
/// track; the codec and bit depth appear only in its own log, in the line
/// it writes as a track starts playing. Runs only while Apple Music is the
/// active source.
@MainActor
final class AudioQualityMonitor: ObservableObject {
    static let shared = AudioQualityMonitor()

    @Published private(set) var current: AudioQuality?

    private static let predicate =
        #"process == "Music" AND eventMessage CONTAINS "fpfs_StartTrackPlaying" AND eventMessage CONTAINS "AudioGroup""#

    private var streamProcess: Process?
    private var buffer = ""
    private var cancellables = Set<AnyCancellable>()

    private init() {
        MusicManager.shared.$bundleIdentifier
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] bundleID in
                if bundleID == "com.apple.Music" {
                    self?.start()
                } else {
                    self?.stop()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            }
            .store(in: &cancellables)
    }

    private func start() {
        guard streamProcess == nil else { return }
        loadRecent()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = ["stream", "--style", "compact", "--predicate", Self.predicate]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.consume(chunk) }
        }
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                pipe.fileHandleForReading.readabilityHandler = nil
                if self?.streamProcess === process { self?.streamProcess = nil }
            }
        }

        do {
            try process.run()
            streamProcess = process
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
        }
    }

    private func stop() {
        streamProcess?.terminate()
        streamProcess = nil
        buffer = ""
        current = nil
    }

    private func consume(_ chunk: String) {
        buffer += chunk
        while let newline = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<newline])
            buffer.removeSubrange(...newline)
            if let quality = AudioQuality.parse(logLine: line) {
                current = quality
            }
        }
    }

    /// The stream only sees tracks that start from now on, so read back far
    /// enough to cover the one already playing when Atoll opened.
    private func loadRecent() {
        let predicate = Self.predicate
        Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
            process.arguments = ["show", "--last", "30m", "--style", "compact", "--predicate", predicate]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            let output = String(decoding: data, as: UTF8.self)
            let latest = output.split(separator: "\n").reversed()
                .lazy.compactMap { AudioQuality.parse(logLine: String($0)) }.first
            guard let latest else { return }
            await MainActor.run {
                let monitor = AudioQualityMonitor.shared
                // A track that started while this ran is newer than history.
                if monitor.streamProcess != nil, monitor.current == nil {
                    monitor.current = latest
                }
            }
        }
    }
}
