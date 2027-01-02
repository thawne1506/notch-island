# Notch Island: guide for AI agents

You are picking up an ongoing product. This file holds what the code doesn't
say: the product, how the owner works, how to build, test and release, and
the traps already found. Read it before changing anything; keep it current
when something here stops being true.

## 1. The product

Notch Island is a macOS app that turns the MacBook notch into an interactive
island: music with lyrics, calendar, weather, GitHub pull requests, ClickUp
tasks, AI-usage stats, clipboard, shelf, terminal and more. It is a fork of
[Atoll](https://github.com/Ebullioscopic/Atoll) (itself from boring.notch),
GPL-3.0, rebranded and detached from upstream.

- Repository: https://github.com/thawne1506/notch-island (public), branch `main`,
  git remote `origin`. Code, tags, GitHub Releases and the update feed all
  live in this one repository; push only here.
  - Never push or open PRs to upstream Atoll (`Ebullioscopic/Atoll`): the fork
    is detached and has no upstream remote.
  - `thawne1506/notch-island-releases` is archived (it served 3.1.1 only):
    don't publish there.
- Swift / SwiftUI, AppKit where SwiftUI can't reach. macOS 14.6 or later.
- Release bundle id `com.thawne1506.notchisland`; Debug `com.thawne1506.notchisland.dev`.
- Product name `NotchIsland.app`; the Xcode project and scheme are still `DynamicIsland`.
- Users: the owner and their friends and colleagues, on MacBook Pro (M5,
  1800 pt wide), MacBook Air (M3 and M4 13", about 1470 pt wide), and any
  other Mac with a notch, or without one in Dynamic Island mode. It ships
  outside the App Store, unnotarized.

## 2. Tech stack

**Language and tooling**
- Swift (project setting `SWIFT_VERSION = 5.0`, built with Xcode 27 / Swift 6.4),
  SwiftUI for views, AppKit for windows, panels, event monitors and menus.
  One Objective-C/C++ bridge: `DynamicIsland-Bridging-Header.h` → `audio/AudioBridge.h`.
- Xcode project `DynamicIsland.xcodeproj`, scheme `DynamicIsland`; targets
  `DynamicIsland` (the app), `DynamicIslandTests`, `DynamicIslandUITests`.
  Dependencies through Swift Package Manager. `Package.resolved` is
  gitignored, so versions are not pinned in the repository: each checkout
  resolves them from the project's version rules.
- Deployment target macOS 14.6; some features gate on newer macOS with `#available`.
- Command-line helpers used in development: `gh` (GitHub CLI, also used by the
  app at runtime), `xcodebuild`, `codesign`, Sparkle's `sign_update`/`generate_keys`.

**Swift packages**

| Package | Used for |
|---|---|
| [Defaults](https://github.com/sindresorhus/Defaults) | Every setting (`Defaults.Keys` in `models/Constants.swift`) |
| [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) | Global shortcuts |
| [LaunchAtLogin-Modern](https://github.com/sindresorhus/LaunchAtLogin-Modern) | Launch at login |
| [Sparkle](https://github.com/sparkle-project/Sparkle) 2.7 | In-app updates (§7) |
| [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow) | Windows above the menu bar and on the lock screen (private SkyLight) |
| [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) | Terminal tab |
| [Lottie](https://github.com/airbnb/lottie-spm), [LottieUI](https://github.com/jasudev/LottieUI) | Animations |
| [SwiftUI-Introspect](https://github.com/siteline/swiftui-introspect) | Reaching AppKit views under SwiftUI |
| [swift-collections](https://github.com/apple/swift-collections) | Ordered and deque collections |
| [AtollExtensionKit](https://github.com/Ebullioscopic/AtollExtensionKit) | Atoll's extension API (third-party live activities) |

[MacroVisionKit](https://github.com/TheBoredTeam/MacroVisionKit), [Pow](https://github.com/EmergeTools/Pow) and the
[open-meteo](https://github.com/open-meteo/open-meteo) package are linked but imported nowhere: leftovers from
upstream, safe to remove. Weather calls the Open-Meteo HTTP API directly
(`NotchWeatherPage.swift`, `LockScreenWeatherManager.swift`). swift-syntax and
swift-argument-parser come in transitively.

**Apple frameworks** (most used first): SwiftUI, Foundation, AppKit, Combine,
AVFoundation, IOKit (battery, SMC temperatures, CPU frequencies), CoreGraphics,
Security (Keychain), CoreAudio and AudioToolbox (volume, audio devices),
EventKit (calendar), CoreLocation (weather), WebKit (sign-in windows),
CryptoKit, Network, QuickLook and PDFKit (shelf), Vision (shelf image processing), TipKit.

**Private and undocumented APIs**, which may break with a macOS update:
- **MediaRemote**, for Now Playing: since macOS 15.4 Apple blocks it for
  third-party apps, so the app runs Apple's `perl` with the bundled
  `mediaremote-adapter.pl` and `MediaRemoteAdapter.framework`, a known
  workaround. `helpers/MediaChecker.swift` probes it at launch; if it fails, the
  Now Playing source is hidden and Apple Music is used.
- **SkyLight / CGS** window and space calls (through SkyLightWindow and
  `NotchSpaceManager`): windows on every Space, over fullscreen apps, on the lock screen.
- **MultitouchSupport** (`dlopen`), for the trackpad buzz (`utils/TrackpadHaptics.swift`).
- **AppleSMC** through IOKit, for the CPU temperature beside the battery.
- **Apple Events (AppleScript)** to Music and Spotify, for playback, favourites,
  AirPlay and local lyrics; each asks the user for Automation permission once.

**External services** (all called from the user's Mac, no backend of ours):

| Service | For | Auth |
|---|---|---|
| GitHub API, through the `gh` CLI | Pull requests page, notification badge | The user's own `gh auth login`; nothing stored by the app |
| ClickUp API (`api.clickup.com`) | ClickUp page | Personal API token in the Keychain (`com.thawne1506.notchisland.clickup`); OAuth only when a local `ClickUpOAuth.plist` holds real credentials |
| LRCLIB, then NetEase, Zing MP3, QQ Music | Lyrics, after the Apple Music library's own timed lyrics (`fetchLyrics` in `MusicManager.swift`) | None (Zing MP3 uses its public web key) |
| Open-Meteo | Weather and geocoding | None |
| Spotify Web API | Liked songs, Canvas, artist names | Optional Spotify sign-in, tokens in the Keychain |
| Anthropic, OpenAI, GitHub Copilot, Cursor, Google (Gemini/Antigravity) | AI-usage tab | The user's own keys or local CLI credentials, Keychain |
| iTunes Search | Artwork for streamed Apple Music tracks | None |
| YouTube web client (`youtubei/v1/next`) | "Up Next" suggestions in the lyrics panel while a YouTube video plays in a browser (`managers/YouTubeRelated*.swift`) | None (anonymous, video ID only); the tab itself is read and switched by AppleScript |
| facebook.com/messages, in a hidden `WKWebView` | Messages tab: chats read from the page's DOM, replies and actions by clicking its controls (`managers/Messages/`) | The user's Facebook sign-in, kept in the web view's own data store; nothing in the Keychain |
| raw.githubusercontent.com, GitHub Releases | Update feed and downloads; AI model pricing (`managers/LLMUsage/pricing.json`) | None (public repository) |

**Data and persistence**: settings in `UserDefaults` through Defaults; secrets
in the Keychain; shelf files and notes under the app's Application Support
folder. There is no database and no server.

**Signing and distribution**: unnotarized, signed with the self-signed
"Notch Island Signing" certificate, hardened runtime on, entitlements in
`DynamicIsland/DynamicIsland.entitlements`; distributed as a zip on GitHub
Releases, updated by Sparkle with EdDSA-signed updates (§7).

## 3. Working with the owner

- **Chat in Vietnamese. Code, comments, UI strings, commit messages and docs in English.**
- The owner tests each change on their own Mac and reports back, often with
  a phone photo or screenshot. Expect several short iterations per feature.
- **UI must look Apple-native** (SF Symbols, system materials, the spacing and
  controls macOS itself uses), consistent with the existing pages.
- **Commit and push only when asked** ("ổn rồi, commit và push lên github").
  Commit only the files of that change. Push to `main` directly (no PRs).
- **Release only when asked.** See §7.
- **Always offer both when a change is done**: end every finished fix or
  update by asking the owner whether to commit and push, and whether to
  publish a release. For a release, offer two kinds: a test pre-release (a
  GitHub pre-release, left out of `appcast.xml`, so nobody is offered it
  in the app), or a real release that every user gets in-app. Wait for the
  answer before doing either. **Recommend a real release**: as of
  29-12-2026 nobody but the owner uses the app, and they test on their
  other Macs (13" Air) by updating in-app, so a pre-release reaches no one.
- **Always propose the next step**: end every reply with a short list of
  concrete next options (what each does, what it risks) and the one you
  recommend; a reply that only reports is not finished.
- After each successful build, quit the running Debug copy and open the new
  one, so the owner always has the latest build to try (§4), without being
  asked.
- **Never use real people's names** (the owner's contacts, chat names,
  workspace ids) in code, comments, tests or commits: the repository is
  public. Use "Test Subject 1", "Test Subject 2"… instead.
- The owner wrote [UniMess](https://github.com/hoangphi01/unimess) (Messenger
  and Instagram in hidden web views, Rust/Tauri): its scripts and approach
  may be ported into the Messages tab freely, without asking anyone.
- **Never commit secrets or personal tokens.** Scan the staged diff before
  every commit. Tokens live in the Keychain; `DynamicIsland/ClickUpOAuth.plist`
  is gitignored (`ClickUpOAuth.example.plist` is its template).
- Don't click macOS permission prompts (Allow, Keychain) for the owner: ask
  them to.
- When something can't be verified (a hardware case, a flow that needs a
  second Mac), say so plainly instead of implying it works.

## 4. Build and run

```bash
xcodebuild -project DynamicIsland.xcodeproj -scheme DynamicIsland -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath <scratch>/dd \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Notch Island Signing" DEVELOPMENT_TEAM="" \
  OTHER_CODE_SIGN_FLAGS="--timestamp=none" build
# relaunch: quit the running copy, copy the build to its fixed spot, open it
osascript -e 'tell application id "com.thawne1506.notchisland.dev" to quit'
sleep 2; pkill -x NotchIsland; pkill -f mediaremote-adapter.pl   # leftovers, if any
rm -rf ~/Applications/"NotchIsland Dev.app"
ditto <scratch>/dd/Build/Products/Debug/NotchIsland.app ~/Applications/"NotchIsland Dev.app"
open ~/Applications/"NotchIsland Dev.app"
```

- **The owner's Mac runs the latest Debug build** (no release copy is
  installed there), so every fix can be tried at once. It lives at
  `~/Applications/NotchIsland Dev.app`: the scratch folder is often in `/tmp`,
  which macOS empties on restart, and Spotlight once opened an old Xcode
  DerivedData copy instead, so a fixed version looked broken. Keep no other
  Debug copy of the app where Spotlight finds it, and after relaunching check
  the running process's path (`ps -axo command | grep NotchIsland`).

- **Always sign with "Notch Island Signing"** (see §7), never ad hoc (`-`).
  An ad-hoc build is a new app to macOS each time, so it re-asks for
  Downloads, Documents and Keychain access on every launch, and the app stays
  blocked until the owner clicks Allow.
- New Swift files are picked up automatically (file-system-synchronized groups).
- In zsh `log` is shadowed: use `/usr/bin/log`. `NSLog` rarely reaches
  `log stream` from this app; for timing or flow questions, write a temporary
  file logger, and remove it before committing.

## 5. Testing

### When a change is done

A change is done when it has been seen working in the running app, not when
it compiles. In order:

1. **Build** (§4). Zero errors; don't add warnings.
2. **Unit tests**, when you touched logic that has them (`DynamicIslandTests/`,
   55 files, 647 tests: lyrics parsing, LLM usage, clipboard, sizing helpers…;
   all passed on 02-01-2027 in about 5 s after the build, so a failure is yours):
   ```bash
   xcodebuild ... -only-testing:DynamicIslandTests test     # same flags as the build
   xcodebuild ... -only-testing:DynamicIslandTests/LRCParserTests test   # one class
   ```
   Add or update a test when you change parsing, sorting, sizing maths,
   migrations or other pure logic. Views are not unit-tested.
3. **Relaunch the app and drive it yourself with the mouse** (required for
   every feature or fix, not optional): post synthetic clicks, drags and
   keys (see "Driving the real app" below), take screenshots, and look at
   them to confirm the feature works end to end. The owner's own test comes
   after this, not instead of it.
   Check the states around it too: notch closed and open, hover in and out,
   with and without music playing, an empty list, a signed-out service.
   **Create temporary test data when the feature needs it** (a calendar
   event, a reminder, a clipboard item, a shelf file, a ClickUp/GitHub item
   only if the owner agrees, since those are visible to others), name it so
   it's clearly a test (e.g. "TEMP Notch Island test"), and **delete it when
   done**. Say in the hand-off what you created and that it was removed.
4. **Check what you might have broken nearby**: the notch still opens on
   hover and click, closes when the pointer leaves, tabs switch, the music
   controls respond.
5. **Every Mac, notch or not**: the UI and the features must work on every
   MacBook with a notch and in Dynamic Island mode (the pill drawn on screens
   without a notch, such as external displays), not only on the owner's Mac.
   The owner's Mac is wider and hides overflow: header buttons once ran past
   the notch on an Air, and the layout broke on a 13" MacBook Air M4.
   - Screens to cover, in points at the default "looks like" scaling (the
     user can pick larger or smaller in Displays):

     | Mac | Default | Smallest ("Larger Text") |
     |---|---|---|
     | MacBook Air 13" (M2–M4) | 1470×956 | 1024×665 |
     | MacBook Air 15" | 1710×1112 | 1280×832 |
     | MacBook Pro 14" | 1512×982 | 1147×745 |
     | MacBook Pro 16" | 1728×1117 | 1312×848 |

     The notch is about 180–200 pt wide and 32–38 pt tall depending on the
     model and scaling: read it from the screen (`safeAreaInsets`,
     `auxiliaryTopLeftArea`/`auxiliaryTopRightArea`), never hard-code it.
   - Check at the open notch's minimum width (`openNotchSize`,
     `currentRecommendedMinimumNotchWidth()` in `sizing/matters.swift`) with
     the most header buttons and tabs turned on, and in Dynamic Island mode.
   - A narrower screen can be tried on the owner's Mac by picking a larger
     text size in System Settings › Displays (with the owner's agreement, and
     put back afterwards). Sizing maths that depends on the screen gets a
     unit test across the sizes above.
   - What can't be checked here (the real Air hardware, the notch height of
     another model) is said plainly in the hand-off.
6. **Settings**: a new setting appears in its pane, is found by the Settings
   search (add it to `SettingsSearchIndex`), and new installs get a sensible
   default (§6, Defaults).
7. **Note it for users**: a change users would notice gets a line under
   **Unreleased** in `CHANGELOG.md` (Added / Changed / Fixed / Removed), in
   plain words about what they see, not file names.
8. **Before committing**: remove temporary logging (`grep -rn "TEMP" DynamicIsland`),
   scan the staged diff for secrets, and say what you verified and what you
   couldn't.
9. **Hand it to the owner** to try on their Mac, with what to look for. They
   test every change and reply with what they see.

For a release, also follow the checks in §7 (anonymous feed and download,
signatures), and ask someone on the previous version to update from inside
the app.

### Driving the real app

Most checks happen on the running app.

- Synthetic input works through small Swift helpers that post `CGEvent`s
  (mouse move/down/up/drag, typing via `keyboardSetUnicodeString`).
  Accessibility is granted to the terminal. Screen points: main display
  1800×1169 at 2x, notch at x≈900, top y=0.
- **Synthetic `mouseMoved` does not trigger the notch's hover**: open the
  notch with a click at its centre instead.
- **Screen recording blocks hover-to-open**: the app detects recording and
  shows a recording indicator instead. Record clicks and drags only, or take
  still `screencapture -R x,y,w,h` shots in a loop.
- `CGWindowListCopyWindowInfo` (owner name "Notch Island") shows the app's
  windows: the notch (layer 27), the pet/badge strip (layer 28, ignores the
  mouse), badge click panels (layer 29), Settings (layer 0).
- Keep the helpers in the scratch folder: a `mouse` tool (move, down, up,
  drag, info), a `keys` tool for typing, and a window lister. Rebuild them
  if they are gone; they are a few dozen lines of Swift each.
- Temporary calendar events and reminders can be made and deleted with
  `osascript` against Calendar/Reminders (macOS asks the owner once for
  access: ask them to click Allow).
- The owner may be using the Mac while you test. Synthetic clicks and keys
  go to whatever is in front: check the frontmost app and the idle time
  (`ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {print int($NF/1e9); exit}'`,
  seconds; wait for 12 s or more) before each burst, and stop if the owner
  is active.
- A `scroll x y n` helper (pixel wheel events) scrolls lists. Move the
  pointer into the list in a couple of steps first: a scroll that lands on
  the notch before the list claims it triggers the swipe-to-close blur.

## 6. Map of the code

| Area | Where |
|---|---|
| App entry, updater, migrations | `DynamicIsland/DynamicIslandApp.swift` |
| Notch window, hover, gestures, open/close | `DynamicIsland/ContentView.swift`, `models/DynamicIslandViewModel.swift` |
| Header (tabs left, buttons and battery right) | `components/Notch/DynamicIslandHeader.swift`, `components/Tabs/TabSelectionView.swift` |
| Home pages (music, calendar, weather, GitHub, ClickUp) | `components/Notch/NotchHomeView.swift` (`enum HomePage`), `NotchGitHubPage.swift`, `NotchClickUpPage.swift`, `NotchWeatherPage.swift` |
| Arrange mode (reorder tabs and pages) | `components/Notch/NotchArrangeMode.swift`, `NotchSwipeNavigation.swift` |
| Badges beside the closed notch, pixel pet | `components/Notch/NotchPetView.swift` |
| Music: sources, lyrics, controls | `managers/MusicManager.swift`, `MediaControllers/`, `models/MusicControlButton.swift` |
| Up Next queue (lyrics panel) | `managers/NowPlayingQueueManager.swift`; helper `mediaremote-adapter/queue/NotchIslandQueue.m`, built by `scripts/build-queue-helper.sh` into `DynamicIsland/MediaQueue/` (commit the `.so`; it runs inside `/usr/bin/perl`, since MediaRemote refuses our own process) |
| GitHub (via the `gh` CLI, nothing stored) | `managers/GitHubPRManager.swift` |
| ClickUp (personal API token in the Keychain) | `managers/ClickUpTaskManager.swift`, `managers/ClickUpOAuth.swift` |
| AI usage (Claude, Codex, Copilot, Cursor…) | `managers/LLMUsage/`, `components/Notch/NotchLLMUsageView.swift` |
| Messages tab (Messenger), photo viewer | `managers/Messages/MessagesManager.swift` (page scripts), `MessengerChat.swift` (models, history merge), `components/Notch/NotchMessagesView.swift`, `MessengerPhotoViewer.swift` |
| Settings window and search index | `components/Settings/SettingsView.swift` (`SettingsSearchIndex`) |
| Every setting and its default | `models/Constants.swift` (`Defaults.Keys`) |
| Notch sizes | `sizing/matters.swift` |
| Trackpad haptics (private MultitouchSupport) | `utils/TrackpadHaptics.swift` |
| Update feed | `Updates/appcast.xml`; channel URLs in `models/UpdateChannel.swift` |

Settings use the `Defaults` package. A setting's default applies only to new
installs: an existing user's stored value wins. To change behaviour for
existing users, write a migration (see `migrateMusicControlSlots`).

## 7. Releases and in-app updates (OTA)

Users install once from GitHub Releases; every later version arrives inside
the app (Sparkle: automatic checks, and Settings › About › Check for Updates…).

```
App (Sparkle) ── reads ──> raw.githubusercontent.com/thawne1506/notch-island/main/Updates/appcast.xml
              ── downloads ──> github.com/thawne1506/notch-island/releases/download/vX.Y.Z/NotchIsland-X.Y.Z.zip
              ── checks the EdDSA signature against SUPublicEDKey (Info.plist), installs, relaunches
```

Two keys, both only in the owner's login Keychain, never in git:

- **"Notch Island Signing"**: a self-signed code-signing certificate (valid to
  2036). Every build is signed with it, so macOS keeps the app's permissions
  across updates.
- **Sparkle EdDSA private key**: signs each update; its public half is
  `SUPublicEDKey` in `DynamicIsland/Info.plist`.

Lose either and installed copies can't update; the owner was asked to back
both up. On a new Mac they must be imported before releasing.

To release (only when asked):

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in
   `DynamicIsland.xcodeproj/project.pbxproj` (all occurrences) and `VERSION`.
   In `CHANGELOG.md`, rename **Unreleased** to `X.Y.Z (DD-MM-YYYY)` and start a
   new empty **Unreleased** above it. Commit and push.
2. `scripts/release.sh`: builds Release with the certificate, removes
   `ClickUpOAuth.plist` from the bundle, re-signs only the outer bundle with
   `--preserve-metadata=entitlements,flags,runtime`, zips, EdDSA-signs, and
   prints the `<item>` for the feed.
3. `git tag vX.Y.Z && git push origin vX.Y.Z`, then
   `gh release create vX.Y.Z <zip> --verify-tag --latest` with notes
   (English): how to install, the version's `CHANGELOG.md` entry as what's
   new, and the zip's SHA-256. Sparkle's update dialog links to these notes.
4. Add the printed `<item>` at the top of `Updates/appcast.xml`, commit, push.
   **Nobody is offered the version until this is on `main`.** To pull a bad
   version, remove its item.
5. Check anonymously: fetch the feed, download the zip, verify it with
   Sparkle's `sign_update --verify`, and `codesign --verify --deep --strict`.

`release.sh` builds without Xcode's injected `get-task-allow` (which lets
any process attach a debugger and read the app's memory) and stops if a
build still has it, or lacks the certificate or the hardened runtime.

Never re-sign with a bare `codesign --force --deep`: it drops the
entitlements and the hardened runtime (3.1.1 and 3.1.2 shipped that way).

History: 3.1.0 had no updater (manual download). 3.1.1 read its feed from
the archived repository `thawne1506/notch-island-releases`, which now points
to 3.1.2. 3.1.3 is the first release signed with the certificate.

## 8. What was built in this fork (recent first)

- 3.1.14 (02-01-2027): YouTube playlists and the user's own Mix beside
  the player (Your Mix / Playlist | Related, read from the page by
  JavaScript or Accessibility); YouTube Music's Up Next with click-to-play
  (Dia: AX focus + Return, §9) and artwork looked up by name; a recede
  animation between tracks (`MusicManager.isChangingTrack`) instead of the
  calendar flashing; the Music page renamed Media; site logos on the
  browser icon (`SiteIcon`).

- 3.1.13 (02-01-2027): Netflix and Disney+ in a browser or a Safari web app
  (poster, title, a Details panel, Previous/Next Episode, progress and
  seeks; §9); the video's or film's title under the closed notch with its
  own pin, running like a marquee when long; the time under the pointer on
  the progress bar; the app's own tooltips in the notch (`NotchTooltip`);
  the notch no longer paints onto a display arranged above; the "Now"
  batch of the January product review (`docs/product-review-2027-01.md`).

- 3.1.12 (01-01-2027): Up Next beside the lyrics for Apple Music (the
  MediaRemote queue read and played by `MediaQueue/NotchIslandQueue.so`
  inside perl; Spotify has none, §9); notifications inside the closed notch
  with blue dots on tabs and page icons; Messenger chats read in the notch
  marked seen; YouTube views/likes/comments under the progress bar; the
  player follows the tab played last; Spotify sign-in with Safari's user
  agent; sender avatars and names in Messages.
- 3.1.11 (29-12-2026): Messages tab for Facebook Messenger, off by default
  (Settings › Messages): chat list, history across the page's stretches
  (Load Earlier Messages), replies with text, emoji, stickers, GIFs, photos
  and files, hover actions (react, reply, forward, unsend, menu), a photo
  viewer with save to Downloads, Forward's list inside the notch.
- 3.1.10: tabs slide as one piece on the first switches after a launch
  (Home flew up over the header, Shelf's AirDrop icon and the Usage cards
  arrived early, the notch dropped from the top when Stats came in); share
  services are found at launch. See the tab-transition traps in §9.
- 3.1.9: YouTube "Up Next" in the lyrics panel while a video plays in
  Safari, Chrome, Arc, Dia, Zigzag, Edge, Brave or Vivaldi (click one to play
  it in that tab; Firefox and Zen can't be scripted); the lyrics panel no
  longer cut off on the first open; the notch returns to the music page
  after a brief gap; calendars added later show (the selection now stores
  the hidden calendars, `CalendarSelectionState.hidden`, migrated from
  `.selected`).
- 3.1.8: onboarding window and Apple Notes sync removed; Check for Updates
  at the top of Settings › General; Atoll leftovers renamed or removed in
  Settings and translations; Export Logs finds the app's own logs and crash
  reports (`utils/CrashReports.swift`).
- 3.1.7: third-party extensions off by default and asked for per app (the
  XPC name stays `com.ebullioscopic.Atoll.xpc`, which AtollExtensionKit
  hard-codes); settings export leaves out GitHub/ClickUp data; ClickUp
  sign-in checks origin and state; GitHub/ClickUp headers, tabs and the
  Usage tab fit a narrow notch; the perl adapter stops on quit; ClickUp
  polls less; no ⌘⇧T/⌘⇧H/⌘⇧A defaults on new installs.
- 3.1.4–3.1.6: layout on the 13" Air (player, header, lyrics width), hover
  with Caps Lock, tab order kept, settings that apply live.
- In-app updates, fixed signing, release script (3.1.1–3.1.3).
- Now Playing as the default music source, so whatever plays shows (a browser
  tab too); falls back to Apple Music where Now Playing is blocked.
- New installs get the full control row (±10 s, previous/next, output,
  sleep timer) and lyrics on.
- Header buttons shrink to fit a narrow notch (13" Air).
- Settings search matches word by word and says when nothing matches.
- Arrange mode: hold a click or two fingers still on the open notch for 2 s;
  the trackpad buzzes, tabs and page icons jiggle and can be dragged; order
  saved (`notchTabOrder`, `homePageOrder`).
- Clickable GitHub/ClickUp badges beside the closed notch open their page.
- ClickUp page: tasks assigned to the user, filters (space, list, status),
  sort with "Set as Default", tracked hours, comments, change notifications.
- GitHub pull requests page with sort and notification badge.
- Home settings pane; page icons in a column beside the pages; the notch
  reopens on the last tab and page.

## 9. Known issues and open ideas

- Hovering the notch sometimes takes over a second to open it; the setting is
  0.3 s and the cause wasn't found (synthetic hover can't reproduce it: §5).
- Mostly verified on the owner's MacBook Pro only. The layout broke on a 13"
  MacBook Air M4 (23-12-2026); every UI change must follow §5 step 5.
- The ad-hoc entitlement loss in 3.1.1/3.1.2 is fixed from 3.1.3, and
  3.1.4–3.1.6 shipped in-app; whether permissions survive an update on
  someone else's Mac is still to be confirmed.
- **Tab transitions (traps found in 3.1.10).** The tab content in
  `ContentView` sits in a `ZStack` with `.geometryGroup()`, then `.id` and
  `.transition`. Don't turn it back into a `Group`: a `Group` passes its
  transition down to the tab's root, where a tab's own transition (Home,
  Timer, Shelf fade or drop in as the notch opens) wins over the slide, and
  SwiftUI uses the one chosen when that view first appeared, so it showed
  only on the first switches after a launch. Without `.geometryGroup()` each
  view animates its own position and anything that appears mid-slide lands
  first. The notch window is sized for the largest tab (`standardNotchWindowSize`)
  because resizing it on a switch showed a frame of the old content pinned
  to the window's bottom edge. To check transitions, relaunch the app, click
  through the tabs and take `screencapture` shots in a loop (synthetic
  clicks; recording blocks hover).
- YouTube's panel shows the playlist whole ("Your Mix" for `RD…`, "Playlist"
  otherwise; only while one plays) beside Related, the playing entry found
  by the tab's `&index=` (a mix repeats videos). A
  mix (`list=RD…`) is made per account, so the anonymous `youtubei/v1/next`
  reply lists other videos: Up Next is read from the page's playlist panel
  by JavaScript (`pagePlaylistJavaScript`) where allowed, else through
  Accessibility (Dia): the rows are `AXLink`s to `watch?v=…&list=…&index=N`
  holding the title and channel as static texts (`upNext(fromPageLinks:)`).
  Only the tab on screen in each window is in the tree.
- Between two tracks (`MusicManager.isChangingTrack`): a "nothing playing"
  report right after a track (a YouTube page loading the next video) is held
  back up to 4 s, so the player neither blanks nor leaves Home (which
  slid the calendar in); the artwork and names recede meanwhile.
- Up Next works only where a browser can be scripted and the playing tab can
  be told apart; verified in Safari (and Dia's permission prompt), not yet
  in Chrome, Arc, Edge, Brave or Zigzag, or with several YouTube tabs open.
- **Messages tab.** Facebook keeps only 10–33 messages in the page and drops
  the rest as it scrolls, so the app merges each stretch it reads into its
  own history (`MessengerThread.merging`); acting on a dropped message
  scrolls the page back to it first. Buttons are found by their labels and
  by position as a fallback: a Facebook redesign can break them. Never send,
  react or forward for real while testing.
- **ClickUp sign-in without a token (looked into 29-12-2026).** The web
  session's Bearer token works only on ClickUp's internal API
  (`frontdoor-prod-…`); `api.clickup.com/api/v2` answers 401 OAUTH_019. The
  workable plan: after sign-in, the window creates a personal token named
  after the Mac on Settings › Apps (never regenerates one: another Mac may
  use it); ClickUp then makes the user confirm it's them. Built and then
  dropped on 30-12-2026: the owner found it not worth it next to today's
  flow (sign in, click Create token, the window picks the token up). Don't
  offer it again unless asked.
- **Keychain prompt on every new build or update**: the app has no Team ID,
  so the login keychain trusts each build by its cdhash and asks once per
  build. Only Developer ID signing (a paid Apple Developer account) ends it.
- **Not yet verified in 3.1.11** (built and unit-tested, never driven end
  to end): reacting, replying or opening the menu on a message the page
  has dropped (after Load Earlier Messages); the photo viewer's save
  button; Forward's Send button and typing in its search field.
- **Next for Messages: Instagram.** Planned in the same tab, switched with
  filter chips (All / Messenger / Instagram) at the top of the chat list,
  never with Home-style page swipes. Lists in the tab must claim scrolling
  (`vm.setScrollGestureSuppression` on hover, `.claimsHorizontalSwipe()`)
  so they don't trigger the notch's swipe gestures.
- **Up Next for Spotify (tried 01-01-2027, dropped for now).** Spotify's
  app and web player publish no queue to MediaRemote (only the playing
  song). `api.spotify.com/v1/me/player/queue` with the web-player token from
  the Canvas sign-in (`sp_dc`) answers 429 "API rate limit exceeded" from
  the first call. What would work: official OAuth with the user's own
  Spotify developer app (`SpotifyOAuthService`, scope
  `user-read-playback-state`); Spotify limits such apps to allow-listed
  users. Dia runs no AppleScript JavaScript without a launch flag, so the
  web page can't be read either. The sign-in window failed with "Oops!"
  while it claimed to be Chrome from WebKit; it now sends Safari's user agent.
- **Netflix and Disney+ (3.1.13, `managers/StreamingTitle*.swift`).**
  Now Playing calls every Netflix title "Netflix", with no position, and
  ignores seeks; Safari sends the Netflix logo as artwork. The title is
  read from the tab's address (AppleScript in browsers) and looked up on
  `netflix.com/title/<id>` (JSON-LD, anonymous with Safari's user agent) or
  Disney+'s entity page (the `/play/<id>` id is the entity id; Wikidata
  picked the wrong film of the same name). Progress and seeks in a browser
  need "Allow JavaScript from Apple Events"; Dia refuses it without a
  launch flag.
- **Safari web apps** (`com.apple.Safari.WebApp.<UUID>`, "Add to Dock")
  take no AppleScript. Through Accessibility only: the address is the
  `AXWebArea`'s `AXURL` (deep in the tree); Netflix's scrubber (an
  `AXSlider` in milliseconds) exists only while its controls show. Keys
  sent with `CGEvent.postToPid` reach it in the background: → / ← skip
  10 s and bring the controls up, Shift only brings them up. Netflix drops
  most keys sent in a row (6 at 250 ms moved 40 s), and ignores writes to
  the slider and clicks posted to the pid, so a longer seek reopens the
  episode with `/watch/<id>?t=<s>` through `NSWorkspace.open(_:withApplicationAt:)`,
  which stays in the same window and behind. While a page reloads it has
  no address for a moment: resolving then must wait, not clear. A stale
  Accessibility entry (toggle on, `AXIsProcessTrusted` false) is fixed by
  removing the app with − and adding it again.
- **YouTube Music Up Next** (`managers/YouTubeMusicQueue.swift`): the
  queue is read from the page, by JavaScript where allowed, else through
  Accessibility (Dia): the `contents` group with class
  `ytmusic-player-queue`, one child per track (`song-title`, `byline`,
  `duration`); the playing row is the one whose thumbnail button reads
  "Pause <title>" where the rest read "Play <title>" (page language). No
  video IDs or thumbnails in the tree. Chromium offers no AXPress there and
  ignores mouse clicks posted to its pid; what plays a track in Dia is
  setting `AXFocused` on its thumbnail button, checking the app's focused
  element is that button, then posting Return to the pid (works with Dia
  in the background, on another display). Setting the tab's URL instead
  reloads it and YouTube Music asks "Leave music.youtube.com?": kept only
  as the last resort (song search on `youtubei/v1/search`, WEB_REMIX,
  matched by title and length).
- Ideas raised, not built: a GitHub Actions release workflow (macOS runners
  are free for public repos), a beta channel in the feed, trackpad-edge gestures.
