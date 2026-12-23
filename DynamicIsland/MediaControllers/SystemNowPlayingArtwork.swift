//
//  SystemNowPlayingArtwork.swift
//  DynamicIsland
//
//  The cover macOS itself shows for the playing track (Control Center's Now
//  Playing), read once through the bundled mediaremote-adapter.
//

import Foundation

enum SystemNowPlayingArtwork {
    /// The system's cover for the track, or nil when the system is not (yet)
    /// describing that track. A player that just changed songs can still be
    /// published with the outgoing song's metadata and cover, so the cover is
    /// only taken when the title and album it comes with match.
    static func fetch(
        bundleIdentifier: String,
        title: String,
        album: String,
        attempts: Int = 3
    ) async -> Data? {
        for attempt in 0..<max(1, attempts) {
            if attempt > 0 {
                do {
                    try await Task.sleep(for: .milliseconds(400))
                } catch {
                    return nil
                }
            }
            guard let info = await readNowPlaying() else { return nil }
            guard info["bundleIdentifier"] as? String == bundleIdentifier,
                  info["title"] as? String == title,
                  (info["album"] as? String ?? "") == album else { continue }
            guard let encoded = info["artworkData"] as? String,
                  let data = Data(base64Encoded: encoded),
                  data.count > 1024 else { return nil }
            return data
        }
        return nil
    }

    /// One `get` from the adapter: a JSON object, artwork base64-encoded.
    private static func readNowPlaying() async -> [String: Any]? {
        guard let scriptURL = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let frameworkPath = Bundle.main.resourceURL?
                .appendingPathComponent("MediaRemoteAdapter.framework").path else { return nil }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
                process.arguments = [scriptURL.path, frameworkPath, "get"]
                let output = Pipe()
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice

                do {
                    try process.run()
                    MediaRemoteAdapterProcesses.register(process)
                } catch {
                    continuation.resume(returning: nil)
                    return
                }

                // A hung adapter must not hold the cover lookup forever.
                let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: watchdog)

                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                watchdog.cancel()

                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                continuation.resume(returning: object)
            }
        }
    }
}
