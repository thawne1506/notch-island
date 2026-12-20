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

import Foundation

/// CPU temperature for the notch header, read only while someone is looking
/// at it. Separate from `StatsManager` so it works without the Stats tab's
/// monitoring switched on.
final class NotchTemperatureReader: ObservableObject {
    static let shared = NotchTemperatureReader()

    @Published private(set) var celsius: Double?

    /// SMC reads are syscalls, so they stay off the main thread. The collector
    /// is only ever touched on this queue.
    private let queue = DispatchQueue(label: "com.atoll.notch-temperature", qos: .utility)
    private lazy var collector = CPUSensorCollector()
    private var timer: Timer?
    private var watchers = 0

    private init() {}

    /// Call when the reading comes on screen; pair with `endWatching()`.
    func beginWatching() {
        watchers += 1
        guard watchers == 1 else { return }
        refresh()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func endWatching() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        queue.async { [weak self] in
            guard let self else { return }
            let value = self.collector.readTemperature().celsius
            DispatchQueue.main.async { self.celsius = value }
        }
    }
}
