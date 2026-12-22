# Changelog

What each Notch Island release brings, newest first. Each version's entry is
also its release notes on [GitHub Releases](https://github.com/thawne1506/notch-island/releases).

## Unreleased

Nothing yet.

## 3.1.6 (23-12-2026)

### Fixed
- On smaller screens such as the 13" MacBook Air, the open notch is now wide enough for the full row of music controls beside the lyrics: the album art was cut off, and the artist name and the controls ran under the lyrics.
- The open notch widens to fit every button turned on in its header, instead of pushing the last ones past its edge.
- The notch opens on hover while Caps Lock is on; before, it wouldn't open until Caps Lock was turned off.
- Hovering the notch while a volume, brightness, track or timer notice shows opens it right away instead of waiting for the notice to go.
- Turning notes on or off no longer moves the Notes/Clipboard tab back to the end.
- Turning the Downloads live activity on or off takes effect at once, without restarting the app.
- Header buttons, the status indicators and the Usage tab's providers update as soon as they are changed in Settings.

## 3.1.5 (22-12-2026)

### Added
- Opened from Downloads or anywhere outside Applications, the app offers to move itself into the Applications folder and reopen, so in-app updates work. If an update is found while it still runs from there, it offers the move instead of failing.

### Changed
- The pixel pet beside the notch is off by default; turn it on in Settings if you want it.

### Fixed
- Lyrics are on for new installs, as intended: the first-launch setup turned them off. Installs that got them switched off that way have them turned on once by this update.

## 3.1.4 (22-12-2026)

### Changed
- The calendar always has its own Home page; it no longer sits beside the music player, so the player keeps the full lyrics panel instead of a single small line.

### Removed
- The "Show beside music player" calendar setting.

## 3.1.3 (22-12-2026)

### Changed
- Every version is signed with the same certificate, so macOS keeps the app's permissions across updates. Updating from 3.1.1 or 3.1.2 asks for them once more; later updates won't.
- The app runs with macOS's hardened runtime again, with only the permissions it declares (3.1.1 and 3.1.2 shipped without them).

## 3.1.2 (22-12-2026)

### Changed
- Updates come from the main repository, now public; the separate releases repository is archived.

## 3.1.1 (22-12-2026)

### Added
- Updates inside the app: automatic checks, and Check for Updates… in Settings › About. Updates are signed and checked before they install.

### Changed
- The default music source is Now Playing, so whatever plays shows in the notch, a browser tab too. Where macOS blocks it, Apple Music is used.
- New installs get the full music control row (skip ten seconds either way, output picker, sleep timer) and lyrics on.
- Settings search matches word by word ("AI usage") and says when nothing matches.

### Fixed
- The header's buttons ran past the edge of the notch on a 13-inch MacBook Air; they now tighten, then drop the CPU temperature, to fit.

## 3.1.0 (22-12-2026)

First Notch Island release, downloaded by hand (it has no updater).

### Added
- Arrange mode: hold a click, or two fingers, still on the open notch for two seconds; the trackpad buzzes, tabs and page icons jiggle, and can be dragged into a new order, which is kept.
- ClickUp page on Home: tasks assigned to you, filters by space, list and status, sorting with Set as Default, tracked hours, comment counts, and notifications when someone else changes a task, its status or its deadline.
- GitHub pull requests page on Home, with sorting, a repository filter and a notification badge.
- Badges beside the closed notch for GitHub and ClickUp; clicking one opens its page.
- Home settings: choose which pages Home shows.
- The notch reopens on the tab and page you last used.
- Page icons in a column beside the Home pages.
- The charging HUD shows a MagSafe or USB-C connector.
- Interactive synced lyrics (LRCLIB, NetEase, QQ Music and Zing MP3), audio quality label, sleep timer, album-art background, seek ±10 s buttons.
- Home strip with calendar and weather pages, meeting badges with a Join button, forecast and location picker.
- CPU temperature next to the battery.
- Notch pet: monkey, cat, panda and girl mascots with crawl speed and size settings.
- Camera button in the header, next to the clipboard.

### Changed
- Renamed the app to Notch Island with its own bundle identifier.
- Lyrics lookups that find nothing are retried; streamed Apple Music tracks show their own cover.

### Removed
- The two-finger click menu with its Settings button.
- Skip button behaviour, gesture skip behaviour and swipe to change track: the player has both skip buttons, and a sideways swipe changes tab.
- The mirror button and the camera tab; donate and marketplace links inherited from Atoll.

Earlier history: see the [Atoll changelog](https://github.com/Ebullioscopic/Atoll/blob/main/CHANGELOG.md).
