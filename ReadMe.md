# Notch Island

A macOS app that turns the MacBook notch into a live, interactive island: music, lyrics, calendar, weather, GitHub pull requests, ClickUp tasks, AI usage, quick tools, and a pixel pet that lives on the notch edge. On a Mac without a notch it draws a Dynamic Island pill instead.

## Install

Download `NotchIsland-X.Y.Z.zip` from the latest [release](https://github.com/thawne1506/notch-island/releases/latest), unzip it and move `NotchIsland.app` to Applications. The app is not notarized: the first time, right-click it and choose **Open**. Later versions arrive inside the app (Settings › About › Check for Updates…).

## Features

**Music**
- Now Playing with album-art background, seek ±10 s buttons and swipe navigation
- Synced, interactive lyrics panel (LRCLIB, NetEase, QQ Music and Zing MP3 sources)
- Audio quality label and sleep timer

**Home pages**
- Swipeable home strip: music, calendar, weather, GitHub and ClickUp, in the order you choose
- GitHub: your open pull requests through the `gh` CLI, with sort and a badge beside the closed notch
- ClickUp: tasks assigned to you, with filters, tracked hours, comments and change badges
- Calendar: today's meetings with "Now" / "In N min" badges, account per event and a one-click Join button
- Weather: full-bleed sky, hourly and daily forecast, location picker

**Notch pet**
- Pixel mascots (monkey, cat, panda, girl) that crawl along the real notch outline
- They stop at the wall tops to eat, think, and pull a new snack from behind their back
- Adjustable crawl speed and size in Settings

**AI usage**
- Usage and limits for Claude, Codex, Copilot, Cursor and other providers in their own tab

**Everything else from Atoll**
- Live activities, HUDs, clipboard history, shelf, camera button, CPU temperature next to the battery, and more

## Build

Requirements: macOS 14.6 or later, Xcode 16 or later.

```bash
git clone https://github.com/thawne1506/notch-island.git
cd notch-island
open DynamicIsland.xcodeproj
```

Select the `DynamicIsland` scheme, choose your own signing team under **Signing & Capabilities**, then build and run. The built app is `NotchIsland.app`.

To build from the command line without a signing team:

```bash
xcodebuild -project DynamicIsland.xcodeproj -scheme DynamicIsland -configuration Debug \
  -destination 'platform=macOS' CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" build
```

Grant the permissions the app asks for on first launch (Calendar, Accessibility, Bluetooth and others). A build made this way is signed ad hoc, so macOS asks for some permissions again after each rebuild.

## License

Notch Island is free software licensed under the [GNU General Public License v3.0](LICENSE). It builds on [Atoll](https://github.com/Ebullioscopic/Atoll) and [boring.notch](https://github.com/TheBoredTeam/boring.notch), and is not affiliated with or endorsed by either project. See [NOTICE](NOTICE) for attributions and [TRADEMARKS](TRADEMARKS) for name usage.
