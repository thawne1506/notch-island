# Changelog

What each Notch Island release brings, newest first. Each version's entry is
also its release notes on [GitHub Releases](https://github.com/thawne1506/notch-island/releases).

## Unreleased

## 3.1.14 (02-01-2027)

### Added
- While a YouTube playlist or Mix plays in a browser, the panel beside the player shows it whole, as YouTube's own panel does: the video playing is highlighted with a moving waveform and scrolled into view as the notch opens and as the playlist moves on, and the ones already played stay. A switch at its top (Your Mix, or Playlist, and Related) shows the videos YouTube suggests instead. A Mix is made for your account, so it is read from the page itself: through JavaScript from Apple Events where the browser allows it, otherwise (Dia) through Accessibility; if neither works, a note says yours may list other videos. Without a playlist the panel shows Related alone.
- YouTube Music in a browser gets Up Next, as Apple Music has: the button beside Lyrics shows the queue the page plays from, the track playing highlighted and scrolled into view. Click a track to play it in the page, without reloading it (in Dia through Accessibility). Where the page doesn't give the tracks' artwork (Dia), it is looked up on YouTube Music as the rows come into view. The browser's icon carries YouTube Music's logo meanwhile.

### Fixed
- Skipping to the next or previous video on YouTube no longer flashes the calendar or an empty player while the page loads the next one: the artwork shrinks and dims and the names fade until the next video is there, then it springs in. Skipping in Apple Music and Spotify does the same, briefly.
- Picking a video from the YouTube list no longer sometimes sends the panel back to lyrics.
- The lyrics, Up Next and Details panel reaches down to the bottom of the open notch instead of stopping at the player's height.
- A Messenger chat stuck on Facebook's loading spinner reloads after a few seconds instead of twelve.

### Changed
- The player's page beside Home is now called Media, with a play icon, since it shows videos and films as well as music.
- When something plays in a browser, the browser's icon beside the artwork is a little larger and carries the logo of the site playing (YouTube, Netflix, Disney+) at its corner. A web app shows the browser it was made with.

## 3.1.13 (02-01-2027)

### Added
- The menu bar item is Notch Island's own, with About Notch Island and Check for Updates….
- Hovering the player's buttons, the header's buttons and the page icons beside Home shows their names, and VoiceOver reads them.
- Screen Assistant's shortcut can be set right in its own settings pane, where turning it on used to show nothing.
- Netflix and Disney+ in a browser: the player shows the film or episode you're watching with its poster instead of just "Netflix", and the lyrics panel becomes a Details panel with the cast, director or creators, genre, release year and synopsis. Disney+ titles are read from Disney+ itself, so a film isn't mixed up with another of the same name. For a series, the track buttons become Previous Episode and Next Episode, shown only when there is one. In Safari, Chrome, Arc, Edge and Brave, the progress bar and 10-second skips work once the browser allows JavaScript from Apple Events (a Turn On… button where the progress bar would be opens that setting); Dia doesn't allow it, so they're hidden there. Netflix added to the Dock as a Safari web app works too, once Notch Island is allowed Accessibility: progress, 10-second skips, dragging the bar and Previous/Next Episode. A long synopsis has a "more" button. Turn it off in Settings › Media.
- While a video, film or episode plays in a browser or a web app, its title shows under the closed notch, with the season and episode for a series ("Show · S1, E5"). A title too long for the notch runs along like a cinema marquee. The pin on the Details and Up Next panels turns it on or off, as does Settings › Media.
- Resting the pointer on the progress bar shows the time at that spot, beside the pointer.

### Changed
- New installs start with the GitHub and ClickUp pages off, so Home doesn't open on "not signed in" pages; turn them on in Settings › Home. Existing installs keep them as they were.
- "Swipe between tabs" now does what it says: on (the default), a sideways two-finger swipe over the open notch changes tab, the same way over the tab bar as over the content; off, it never does.
- The open notch waits a moment longer before closing when the pointer leaves it, so overshooting its edge doesn't close it.
- The CPU temperature beside the battery follows the unit picked in Settings › Stats.
- Music sources that rely on Now Playing (Amazon Music, NetEase, QQ Music, TIDAL, Cider) are no longer offered on Macs where macOS blocks Now Playing.

### Fixed
- With a second display arranged above the MacBook, a thin black strip of the notch no longer shows along that display's bottom edge.
- The screen-recording and Focus indicators always show in the open notch; they were hidden whenever the Settings, Clipboard, Color Picker and Timer buttons were all on, as on a new install.
- Turning off "Show battery percentage" hides the number inside the battery icon too. Battery options are greyed out while the battery indicator is off.
- The lyrics panel's width and offset can be changed again: they were hidden whenever the calendar was on.
- Settings no longer offer controls that did nothing: "Allow moving files" is greyed out while "Copy items on drag" is on, the volume and brightness steps while every HUD is off; the animation editor's "Expand notch" switch, the Start Demo Timer shortcut and two unused backlight shortcuts are gone.
- Several Settings captions said the wrong thing (a volume control "also on the Lock Screen tab", a reminder section "above", shortcut keys that no longer matched, an old note about the music source); they now describe what happens.

## 3.1.12 (01-01-2027)

### Added
- Up Next beside the lyrics: while Apple Music plays, the button in the lyrics panel's corner switches between the lyrics and the songs that play next, AutoPlay and shuffle included, with their covers. Click a song to play it now. Apps that don't tell macOS what plays next (Spotify, a browser) show only the lyrics, as before.

### Changed
- GitHub, ClickUp and Messenger notifications now show inside the closed notch instead of beside it, where they covered menu bar icons and the pet. The apps with something new sit as small stacked icons on the left, newest in front, and how many apps have news is on the right. While music plays, the newest app's icon sits on the album art and the number replaces the spectrum. Click the notch to open where the newest came from: its Home page, or the Messages tab.
- With the notch open, a blue dot marks the Home and Messages tabs, and the GitHub and ClickUp page icons, while they have something new.
- In Messages, the sender's picture shows beside the last message of each of their runs, as in Messenger, in group chats and one-to-one chats alike. In a group, each run is headed by the sender's name (before, most messages in a group had no name).
- While a YouTube video plays in a browser, its views, likes and comments show between the two times under the progress bar.
- The sound output button moved out of the row of music controls to its own line above them, under the progress bar, with the name of the device playing the sound beside its icon. Click it to pick another output, as before.

### Fixed
- Signing in to Spotify (Settings › Media, with Spotify as the music source) no longer fails with "Oops! Something went wrong".
- With a YouTube tab left open, music from another tab (Spotify's web player, say) no longer shows that video's Up Next list and counts: the player follows what you played last.
- A chat you read in the notch is marked as seen on Messenger, as in a browser, and its notification goes away. Chats are still never marked as seen while the notch is closed or shows another tab.
- A chat that opened on only its last message or two stays loadable: Load Earlier Messages no longer gives up while the chat is still loading (it used to hide the button for good), and a chat stuck on those few messages is reloaded once.

## 3.1.11 (29-12-2026)

### Added
- A Messages tab with your Facebook Messenger chats. Turn it on in Settings › Messages and sign in to Facebook once. Read a chat, scroll back with Load Earlier Messages, and reply in the notch: text, emoji, stickers, GIFs, photos and files. Hover a message to react, reply, forward, unsend or open its menu. Replies show the message they answer, photos and stickers included.
- Click a photo in a chat to see it large on screen; click beside it, the ✕ or Escape to close. The download button saves it to your Downloads folder. After the photo closes, the notch stays on the chat until you click outside it.
- Forwarding a message opens the Forward list right in the notch: search for a person or group and click Send, without opening the Messenger window.

## 3.1.10 (23-12-2026)

### Fixed
- The first tab switches after launching the app slide smoothly: Home no longer flies up over the tabs, other tabs no longer vanish or fade in place instead of sliding away, and everything in a tab arrives together (the AirDrop icon on Shelf and the cards on Usage came in ahead of the rest).
- Moving to a taller tab (Stats) no longer drops the notch away from the top of the screen for a moment.

## 3.1.9 (23-12-2026)

### Added
- While a YouTube video plays in Safari, Chrome, Arc, Dia, Zigzag, Edge or Brave, the lyrics panel shows "Up Next": the videos YouTube suggests after it, with thumbnail, length, channel and views. Scroll the list and click one to play it in that same tab. macOS asks once to let Notch Island control the browser. Turn it off in Settings › Media › Show YouTube suggestions instead of lyrics.

### Fixed
- The first time the notch opened after launching the app, the lyrics panel was cut off on the right until the notch was closed and opened again.
- A calendar added to the Mac after you had turned some calendars off in Settings (a new Google account, say) stayed hidden in the notch. Now only the calendars you turned off are hidden, and new ones show. Turning every calendar off shows none, instead of all of them again.
- When the music page disappears for a moment (between two videos, or while a tab loads the next one), the notch goes back to it instead of staying on the calendar.

## 3.1.8 (23-12-2026)

### Changed
- Check for Updates… and the automatic update switches are now at the top of Settings › General, with the version you have, instead of under About. About no longer shows the old "Release name".
- Settings, the update windows and the translations call the app Notch Island instead of Atoll. A settings export is named "Notch Island Settings", and the update windows and About show only the version, without a "Stable" or "Dev" channel label.
- Photos and videos from the camera that couldn't go to Photos are saved in Pictures › Notch Island (older ones stay in Pictures › Atoll).
- Gesture control, Notch width and the real-time waveform are no longer marked Beta.

### Fixed
- Export Logs & Crash Reports collects the app's own logs and crash reports; before, it looked for Atoll's and the zip came out almost empty. Copy Latest Crash Report finds the app's reports too.
- Settings search finds the Notes settings.

### Removed
- The setup window on first launch (it still said "Welcome to Atoll"). A new install starts with the notch saying hello and the usual defaults; every choice it offered is in Settings, and macOS asks for each permission when a feature first needs it.
- Sync with Apple Notes (it put notes in a folder called "Atoll" in Notes). Notes in the notch stay where they are, including ones it had brought in from Apple Notes; for Apple Notes itself, use macOS Quick Note.
- Two settings that did nothing: Color Picker › History Size and Shelf › Expanded drag detection area. A search result for the Atoll extension marketplace, which led nowhere.

## 3.1.7 (23-12-2026)

### Changed
- Third-party extensions are off unless you turn them on in Settings, and while they are off nothing outside the app can connect to it. If you had already allowed an extension, they stay on.
- When an app asks to show live activities or widgets in the notch, Notch Island asks you first; nothing from it appears until you click Allow.
- A settings export no longer includes your GitHub pull requests or ClickUp tasks and comments, only your preferences.
- On a narrow notch the GitHub and ClickUp headers make room instead of running past the edge: the count goes, Open and Draft fold into a filter button, ClickUp's filters shrink to their icons, and "1 of 3" becomes "1/3".
- The tabs close up when there are many of them on a small screen, and hovering a tab shows its name.
- New installs no longer take ⌘⇧T, ⌘⇧H and ⌘⇧A (reopen tab, Finder's Home, and others) for the demo timer, sneak peek and screen assistant; set them in Settings › Shortcuts if you want them. Existing shortcuts are kept.
- The Usage tab says when no AI service is turned on, with a button to open Settings; with many services on a small screen, their cards scroll sideways instead of being squeezed.

### Fixed
- Web pages can no longer talk to the extension server from a browser.
- ClickUp sign-in only accepts a token from ClickUp's own pages, and checks that the sign-in reply belongs to the sign-in you started.
- Files an extension adds to the shelf can't be written outside the shelf's own folder.
- Quitting Notch Island also stops its Now Playing helper; before, a `perl` process stayed behind after every quit, and one left by a crash is cleaned up at the next launch.
- Launching with no display attached (lid closed) no longer crashes the app.
- The permission prompts for the camera and calendar say what Notch Island uses them for, and the app is called Notch Island instead of Atoll in Turkish.
- Moving the notch to a screen without a notch takes the badges' click areas away from the old one.
- YouTube Music: playback updates arrive when the WebSocket drops, the app reconnects after YouTube Music is quit and opened again, and checking shuffle no longer flips it.
- ClickUp checks for changes less often while its page isn't showing, and fetches tracked hours and statuses only when they may have changed.
- Long lyric lines no longer run under the Home page icons: the lyrics panel narrows when the notch is tight, and the notch leaves it the room it was meant to have.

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
