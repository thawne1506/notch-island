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

import Combine
import Foundation

/// Pauses whatever is playing after a set time, or once the current song ends.
@MainActor
final class SleepTimerManager: ObservableObject {
    static let shared = SleepTimerManager()

    enum Mode: Equatable {
        case off
        case until(Date)
        case endOfTrack
    }

    /// Durations offered in the picker, in minutes.
    static let presets: [Int] = [5, 10, 15, 30, 45, 60, 90]

    @Published private(set) var mode: Mode = .off

    var isActive: Bool { mode != .off }

    private var timer: Timer?
    private var trackObserver: AnyCancellable?

    private init() {}

    func start(minutes: Int) {
        cancel()
        let end = Date().addingTimeInterval(TimeInterval(minutes * 60))
        mode = .until(end)
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Pauses as the next song starts, so the current one plays out in full.
    func startEndOfTrack() {
        cancel()
        mode = .endOfTrack
        let music = MusicManager.shared
        let startingTrack = trackKey(title: music.songTitle, artist: music.artistName)
        trackObserver = Publishers.CombineLatest(music.$songTitle, music.$artistName)
            .map { [weak self] title, artist in self?.trackKey(title: title, artist: artist) ?? "" }
            .removeDuplicates()
            .filter { $0 != startingTrack }
            .first()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.fire() }
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        trackObserver = nil
        mode = .off
    }

    /// Time left, for the countdown; nil when not counting down to a time.
    func remaining(at date: Date = Date()) -> TimeInterval? {
        guard case let .until(end) = mode else { return nil }
        return max(0, end.timeIntervalSince(date))
    }

    static func format(_ interval: TimeInterval) -> String {
        let total = Int(interval.rounded(.up))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }

    private func fire() {
        cancel()
        MusicManager.shared.pause()
    }

    private func trackKey(title: String, artist: String) -> String {
        "\(title)\u{1F}\(artist)"
    }
}
