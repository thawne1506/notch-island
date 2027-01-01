//
//  NowPlayingQueueManager.swift
//  DynamicIsland
//
//  What plays after the current song ("Up Next"), as the playing app tells
//  macOS: Apple Music's queue with its AutoPlay songs, shuffled or not, and
//  any other app that publishes one. Read through MediaRemote by the bundled
//  helper (MediaQueue/NotchIslandQueue.so), which runs inside the system perl
//  because MediaRemote answers only Apple's own processes since macOS 15.4.
//  Asked only while the lyrics panel shows, never in the background.
//
//  Spotify (app or web player) publishes no queue to macOS, and its Web API
//  answers the web-player token (the Canvas sign-in) with 429, so Spotify
//  has no Up Next for now (tried 01-01-2027; AGENTS.md §9).
//

import AppKit
import Foundation

struct NowPlayingQueueItem: Identifiable, Equatable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval?
    let artwork: Data?
}

enum NowPlayingQueue {
    /// The songs after the playing one in the helper's reply, or nil when the
    /// reply is an error, or describes another song than `playingTitle` (the
    /// system's Now Playing app isn't the one the notch shows).
    static func upcoming(from data: Data, playingTitle: String) -> [NowPlayingQueueItem]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["error"] == nil,
              let entries = object["items"] as? [[String: Any]] else { return nil }

        let items = entries.compactMap { entry -> NowPlayingQueueItem? in
            guard let id = entry["id"] as? String, !id.isEmpty,
                  let title = entry["title"] as? String, !title.isEmpty else { return nil }
            return NowPlayingQueueItem(
                id: id,
                title: title,
                artist: entry["artist"] as? String ?? "",
                album: entry["album"] as? String ?? "",
                duration: (entry["duration"] as? NSNumber)?.doubleValue,
                artwork: (entry["artwork"] as? String).flatMap { Data(base64Encoded: $0) }
            )
        }
        // The queue is read from the playing song on (`location` 0 of the
        // reply), so the first item is the song itself.
        guard let playing = items.first, sameTitle(playing.title, playingTitle) else { return nil }
        return Array(items.dropFirst())
    }

    static func sameTitle(_ a: String, _ b: String) -> Bool {
        let clean = { (text: String) in
            text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return !a.isEmpty && clean(a) == clean(b)
    }
}

@MainActor
final class NowPlayingQueueManager: ObservableObject {
    static let shared = NowPlayingQueueManager()

    /// The songs after the playing one; empty when there are none or the
    /// playing app doesn't tell.
    @Published private(set) var upcoming: [NowPlayingQueueItem] = []
    /// Whether the lyrics panel shows the queue instead of the lyrics.
    @Published var showsQueue = false
    /// Whether the panel offers Up Next at all.
    var hasSomethingToShow: Bool { !upcoming.isEmpty }

    private var readTask: Task<Void, Never>?

    private init() {}

    /// Reads the queue for the song titled `playingTitle`. Called when the
    /// lyrics panel appears, on every song change while it shows, and after
    /// a song of the queue is played.
    func refresh(playingTitle: String) async {
        readTask?.cancel()
        let task = Task {
            let reply = await Self.run("get", environment: ["NI_QUEUE_LENGTH": "40", "NI_QUEUE_ARTWORK": "96"])
            guard !Task.isCancelled else { return }
            let items = reply.flatMap { NowPlayingQueue.upcoming(from: $0, playingTitle: playingTitle) } ?? []
            if items != upcoming { upcoming = items }
            if items.isEmpty { showsQueue = false }
        }
        readTask = task
        await task.value
    }

    /// Plays `item`, skipping the songs before it, as clicking it in the
    /// app's own Up Next list does.
    func play(_ item: NowPlayingQueueItem, thenRefreshFor title: @escaping () -> String) async {
        // Its place after the playing song (1 for the next): Apple Music
        // ignores the command without it.
        guard let index = upcoming.firstIndex(of: item),
              let reply = await Self.run("play", environment: ["NI_QUEUE_ITEM": item.id, "NI_QUEUE_OFFSET": String(index + 1)]),
              let object = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
              object["ok"] as? Bool == true else { return }
        // The player takes a moment to move on to the song.
        try? await Task.sleep(for: .milliseconds(700))
        await refresh(playingTitle: title())
    }

    /// Runs one function of the helper and returns what it printed.
    private static func run(_ function: String, environment: [String: String]) async -> Data? {
        guard let script = Bundle.main.url(forResource: "notchisland-queue", withExtension: "pl"),
              let helper = Bundle.main.url(forResource: "NotchIslandQueue", withExtension: "so") else { return nil }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
                process.arguments = [script.path, helper.path, function]
                process.environment = environment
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
                // The helper gives up after 5 s itself; this is for a stuck perl.
                let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 7, execute: watchdog)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                watchdog.cancel()
                continuation.resume(returning: process.terminationStatus == 0 ? data : nil)
            }
        }
    }
}
