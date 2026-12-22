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

import Defaults

enum MusicControlButton: String, CaseIterable, Identifiable, Codable, Defaults.Serializable {
    case shuffle
    case trackBackward
    case playPause
    case trackForward
    case repeatMode
    case mediaOutput
    case airPlay
    case lyrics
    case likeTrack
    case seekBackward
    case seekForward
    case sleepTimer
    case none

    /// Most controls a layout can hold. Eight 30pt buttons (one 40pt) with
    /// their 4pt gaps take about 280pt, inside the player's narrowest column.
    static let slotCount = 8
    /// Layouts are padded to this many, so the five-button layouts every
    /// version before the sixth slot saved keep their spacing.
    static let minimumSlotCount = 5

    /// Every source gets the same row: skips of ten seconds either side of
    /// the track buttons, then the output picker and the sleep timer.
    static let defaultLayout: [MusicControlButton] = [
        .shuffle,
        .seekBackward,
        .trackBackward,
        .playPause,
        .trackForward,
        .seekForward,
        .mediaOutput,
        .sleepTimer
    ]

    /// The five-slot row the settings before slots described, which the
    /// migration from them fills in.
    static let legacyLayout: [MusicControlButton] = [
        .shuffle,
        .trackBackward,
        .playPause,
        .trackForward,
        .repeatMode
    ]

    static let minimalLayout: [MusicControlButton] = [
        .none,
        .trackBackward,
        .playPause,
        .trackForward,
        .none
    ]

    static let pickerOptions: [MusicControlButton] = [
        .trackBackward,
        .playPause,
        .trackForward,
        .seekBackward,
        .seekForward,
        .shuffle,
        .repeatMode,
        .lyrics,
        .likeTrack,
        .mediaOutput,
        .airPlay,
        .sleepTimer
    ]

    /// Controls that are only available when Apple Music is the active media source.
    var isAppleMusicExclusive: Bool {
        self == .airPlay
    }

    /// Controls that need the playing source to support favouriting.
    ///
    /// This used to ask whether the source was Spotify, which was true only
    /// because Spotify was the only source that could favourite. Apple Music
    /// can too -- Music.app exposes it to AppleScript -- so the question is
    /// what the source can do, not which one it is.
    var requiresFavoriting: Bool {
        self == .likeTrack
    }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .shuffle:
            return String(localized: "Shuffle")
        case .trackBackward:
            return String(localized: "Previous Track")
        case .playPause:
            return String(localized: "Play / Pause")
        case .trackForward:
            return String(localized: "Next Track")
        case .repeatMode:
            return String(localized: "Repeat")
        case .mediaOutput:
            return String(localized: "Change Media Output")
        case .airPlay:
            return String(localized: "AirPlay")
        case .lyrics:
            return String(localized: "Lyrics")
        case .likeTrack:
            return String(localized: "Favorite Song")
        case .seekBackward:
            return String(localized: "Rewind 10s")
        case .seekForward:
            return String(localized: "Forward 10s")
        case .sleepTimer:
            return String(localized: "Sleep Timer")
        case .none:
            return String(localized: "Empty Slot")
        }
    }

    var iconName: String {
        switch self {
        case .shuffle:
            return "shuffle"
        case .trackBackward:
            return "backward.fill"
        case .playPause:
            return "playpause"
        case .trackForward:
            return "forward.fill"
        case .repeatMode:
            return "repeat"
        case .mediaOutput:
            return "speaker.wave.2"
        case .airPlay:
            return "airplayaudio"
        case .lyrics:
            return "quote.bubble"
        case .likeTrack:
            return "heart"
        case .seekBackward:
            return "gobackward.10"
        case .seekForward:
            return "goforward.10"
        case .sleepTimer:
            return "moon.zzz"
        case .none:
            return ""
        }
    }

    var prefersLargeScale: Bool {
        self == .playPause
    }
}

extension Array where Element == MusicControlButton {
    func normalized(allowingMediaOutput: Bool, isAppleMusicActive: Bool = true, canFavorite: Bool = true) -> [MusicControlButton] {
        var sanitized = map { button -> MusicControlButton in
            if button == .mediaOutput && !allowingMediaOutput { return .none }
            if button.isAppleMusicExclusive && !isAppleMusicActive { return .none }
            if button.requiresFavoriting && !canFavorite { return .none }
            return button
        }

        if sanitized.count < MusicControlButton.minimumSlotCount {
            sanitized.append(contentsOf: Array(repeating: .none, count: MusicControlButton.minimumSlotCount - sanitized.count))
        }

        if sanitized.count > MusicControlButton.slotCount {
            sanitized = Array(sanitized.prefix(MusicControlButton.slotCount))
        }

        // Empty slots past the fifth are spacers at the end of the row, which
        // would push the others off centre.
        while sanitized.count > MusicControlButton.minimumSlotCount, sanitized.last == MusicControlButton.none {
            sanitized.removeLast()
        }

        return sanitized
    }
}

extension MusicControlButton {
    init(auxiliaryControl: MusicAuxiliaryControl) {
        switch auxiliaryControl {
        case .shuffle:
            self = .shuffle
        case .repeatMode:
            self = .repeatMode
        case .mediaOutput:
            self = .mediaOutput
        case .lyrics:
            self = .lyrics
        }
    }
}
