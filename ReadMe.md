# Notch Island

A macOS app that turns the MacBook notch into a live, interactive island: music, lyrics, calendar, weather, quick tools, and a pixel pet that lives on the notch edge.

Notch Island is a personal fork of [Atoll](https://github.com/Ebullioscopic/Atoll), which itself derives from [boring.notch](https://github.com/TheBoredTeam/boring.notch). It is not affiliated with or endorsed by either project.

## Features

**Music**
- Now Playing with album-art background, seek ±10 s buttons and swipe navigation
- Synced, interactive lyrics panel (LRCLIB, NetEase, QQ Music and Zing MP3 sources)
- Audio quality label and sleep timer

**Home pages**
- Swipeable home strip: music → calendar → weather
- Calendar: today's meetings with "Now" / "In N min" badges, account per event and a one-click Join button
- Weather: full-bleed sky, hourly and daily forecast, location picker

**Notch pet**
- Pixel mascots (monkey, cat, panda, girl) that crawl along the real notch outline
- They stop at the wall tops to eat, think, and pull a new snack from behind their back
- Adjustable crawl speed and size in Settings

**Everything else from Atoll**
- Live activities, HUDs, clipboard history, shelf, camera button, CPU temperature next to the battery, and more

## Build

Requirements: macOS 14 or later, Xcode 16 or later.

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

Grant the permissions the app asks for on first launch (Calendar, Accessibility, Bluetooth and others). Automatic updates are disabled in this fork.

## License

Notch Island is free software licensed under the [GNU General Public License v3.0](LICENSE), the same license as Atoll and boring.notch. See [NOTICE](NOTICE) for attributions and [TRADEMARKS](TRADEMARKS) for name usage.
