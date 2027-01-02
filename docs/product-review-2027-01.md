# Notch Island: product review (UX/UI, settings, roadmap)

*01-01-2027, version 3.1.12 (`main` at 2b40982). Written from a product
owner's point of view. Based on reading the code: nothing here was driven in
the running app or tried on a 13" Air. Findings marked "likely" come from the
code alone and need checking in the app.*

## 1. Summary

Notch Island does a lot: 8 notch tabs, 5 Home pages, up to 12 header items,
23 Settings panes and about 426 settings keys. Feature depth isn't the
problem. The problems are **first impressions**, **settings that don't keep
their promises**, and **surfaces that are hard to find or read**.

Three things matter most:

1. **A new user sees errors first.** GitHub and ClickUp pages are on by
   default, so someone without `gh` or ClickUp scrolls Home into "GitHub CLI
   not found" and "Not signed in to ClickUp". Since onboarding was removed
   (3.1.8), the only welcome is a sound.
2. **Settings say one thing and do another.** For example, "Swipe between
   tabs" is off by default and its caption says swipes over the content are
   unchanged, but a sideways swipe over the content changes tab anyway.
   About 10 controls do nothing on a default install (§3).
3. **Settings is overloaded.** It has 23 panes, the Lock Screen pane has about
   60 controls, and more than 30 lock-screen controls are copied into Media,
   Calendar and Timer.

Recommended order: **Now** is a quick-wins batch (defaults, copy, guards,
accessibility labels: low risk, about 1–2 days). **Next** is a first-run
screen and a Settings restructure. **Later** are the new features in §4.

## 2. UX/UI findings

Priority: **P1** hurts many users or first impressions; **P2** friction;
**P3** polish.

### 2.1 First run and onboarding

| # | P | Finding | Evidence | Proposal |
|---|---|---|---|---|
| U1 | P1 | GitHub and ClickUp Home pages are on for new installs and open on error states. | `Constants.swift:1163,1175`; `NotchGitHubPage.swift:330-341`; `NotchClickUpPage.swift:483-495` | Off by default. Show them as a "Connect GitHub / ClickUp" card in Home settings, and turn the page on once connected. |
| U2 | P1 | No first-run experience. Nothing teaches hover, click, swipe or the 2 s hold; system permission prompts appear with no context. | `DynamicIslandApp.swift:1297-1301` | A one-screen welcome: 4 gestures with short animations, and a permissions list (status + Grant button per permission). |
| U3 | P2 | Lock-screen weather asks for Location at launch, before the user has seen weather anywhere. | `DynamicIslandApp.swift:1307-1309` | Ask the first time the weather page or widget is shown, with one line explaining why. |
| U4 | P3 | `components/Tips/TipStore.swift` is upstream Atoll code with upsell text ("Upgrade now…"). It isn't used. | `TipStore.swift` | Delete it. |

### 2.2 Gestures and discoverability

| # | P | Finding | Evidence | Proposal |
|---|---|---|---|---|
| U5 | P1 | A sideways swipe over the notch content changes tab whatever "Swipe between tabs" says. The caption promises the opposite. Users switch tabs by accident. | `ContentView.swift:3028-3039` doesn't read `swipeBetweenTabs`; caption at `SettingsView.swift:1507` | Decide the behaviour. Then either guard `handleNotchSwipe` with the setting, or rewrite the setting and its caption. |
| U6 | P1 | Arrange mode (reorder tabs/pages) can only be found by accident: a 2 s hold, with no menu, button or tip. | `NotchArrangeMode.swift:241`, `NotchSwipeNavigation.swift:98` | A right-click menu on the notch ("Edit Tabs…", "Settings…", "Pause Hover"), an "Arrange…" button in Settings › Home, and a hold of about 0.8 s (iOS uses about 1 s). |
| U7 | P2 | Swipe up to close silently does nothing on Home whenever Home has more than one page, which is always true on a new install. | `ContentView.swift:3125`; copy at `SettingsView.swift:1548` | Close when swiping up on the last page, or say in Settings that it doesn't apply on Home. |
| U8 | P2 | The tab bar and the notch content likely map swipe direction differently (one corrects for natural scrolling, the other doesn't). *Likely, needs a trackpad check.* | `TabSelectionView.swift:317-340`; `NotchSwipeNavigation.swift:184` | One shared direction mapping. |
| U9 | P2 | The notch closes 100 ms after the pointer leaves but opens after 300 ms. A small overshoot closes it. | `ContentView.swift:2788` | A grace period of 300–400 ms. |

### 2.3 Header, tabs and layout on small screens

| # | P | Finding | Evidence | Proposal |
|---|---|---|---|---|
| U10 | P1 | The recording and Focus indicators are hidden whenever Settings, Clipboard, Color Picker and Timer buttons are all on, which is the new-install default. Users don't see that they're being recorded. | `DynamicIslandHeader.swift:504-510` | Remove the heuristic. If the header is short of room, drop a button before dropping a status indicator. |
| U11 | P2 | The header never drops buttons. `ViewThatFits` only tightens spacing and hides the temperature. 9 buttons plus the battery need about 1084 pt; the notch may be at most about 964 pt on a 1024 pt Air. | `DynamicIslandHeader.swift:432-436`; `sizing/matters.swift:117-122` | Put the overflow into a `…` menu after the last fallback. Add a unit test across the screen sizes in AGENTS.md §5. |
| U12 | P2 | Small hit areas: page icons are 17×17 pt at 35% opacity; tab icons are as wide as the glyph with gaps down to 12 pt. | `NotchSwipeNavigation.swift:268-276`; `TabSelectionView.swift:207,433` | At least 24×24 pt hit areas; unselected items at 50% opacity or more. |
| U13 | P3 | The minimum-width maths leaves out extension tabs, so the notch is too narrow when extensions add tabs. | `sizing/matters.swift:188-235` | Count extension tabs. |

### 2.4 Visual consistency

| # | P | Finding | Evidence | Proposal |
|---|---|---|---|---|
| U14 | P2 | Empty, error and signed-out states look different on every page: icon sizes, buttons or no button. GitHub says "then refresh" with no Refresh button. Weather doesn't tell "Location denied" apart from a network error. | `NotchGitHubPage.swift:340,431-446`; `NotchClickUpPage.swift:543-567`; `NotchWeatherPage.swift:495-506`; `NotchMessagesView.swift:26,33` | One shared `NotchPlaceholder(symbol:title:detail:action:)` with Retry, "Copy `gh auth login`" and "Open Location Settings" actions. |
| U15 | P2 | About 25 hard-coded font sizes (7, 8, 8.5, 9.5…) and 15 corner radii across the notch; text at 8–9 pt is hard to read. | e.g. `NotchWeatherPage.swift:582-585`, `NotchMessagesView.swift:741`, `YouTubeRelatedListView.swift:112` | A small set of tokens (fonts 10/11/13/15, radii 6/10/14); nothing under 10 pt. |
| U16 | P2 | The clipboard has three names and four surfaces: the "Notes" tab renames itself "Clipboard", a separate clipboard view opens from the header, and there are 4 display modes. | `TabSelectionView.swift:146-149`; `DynamicIslandHeader.swift:140-145` | One Clipboard surface; Notes stays its own tab. |

### 2.5 Accessibility

| # | P | Finding | Evidence | Proposal |
|---|---|---|---|---|
| U17 | P1 | VoiceOver reads nothing for play, previous/next, shuffle, repeat, lyrics and like: `HoverButton`'s label is a clear `Rectangle`, with the icon in an overlay. 7 of the 9 header buttons and the page icons have no label or tooltip, so sighted users get no hover hint either. | `HoverButton.swift:55-63`; `DynamicIslandHeader.swift:156,195,224,246,276,339`; `NotchSwipeNavigation.swift:261-277` | A label parameter on `HoverButton`; `.help` and `.accessibilityLabel` on every icon-only button. |

### 2.6 Settings window

| # | P | Finding | Evidence | Proposal |
|---|---|---|---|---|
| S1 | P1 | 23 panes, some nearly empty (Downloads has 0 search entries, Screen Assistant 1, Messages 1 control) and some overloaded (Lock Screen about 60 controls, Media 38, General 34). | `SettingsView.swift` sidebar | Aim for about 15 panes: merge Battery + Devices + HUD into "Indicators", and Color Picker + Downloads + Screen Assistant into "Tools". |
| S2 | P1 | Settings sit where users won't look: Keep Awake and Clean Screen in General; AI Usage inside Stats; the notch weather unit in Lock Screen › Widgets; "Controls" is really HUD/OSD; Messages under Integrations, but GitHub/ClickUp under Home. | `SettingsView.swift:102,498-511`; `NotchWeatherPage.swift:234,726` | One pane per notch tab (Home, Usage, Messages…), a "Quick Actions" pane, the weather unit under Home › Weather, and rename Controls to "HUD & OSD". |
| S3 | P2 | The window doesn't behave like a native settings window: fixed 700 pt width, a custom glass background, a custom search bar. The detail column gets about 490 pt. | `SettingsView.swift:738-766` | A standard background, a resizable window (at least 760 pt), `.searchable(placement: .sidebar)`. |
| S4 | P2 | Permissions are spread over top-level menus (Focus, Accessibility, Permissions, Tools) and callouts in panes. No single place shows what is granted. | `DynamicIslandApp.swift:1329-1440` | A "Privacy & Permissions" section with live status; the same list as the first-run screen (U2). |
| S5 | P2 | The menu-bar item is still Atoll's: `mountain.2.fill` icon, the title "dynamic.island", "Settings" without an ellipsis, no About or Check for Updates…. | `DynamicIslandApp.swift:49-74` | Notch Island icon and name; Open Notch, Settings…, Check for Updates…, About, Quit. |
| S6 | P2 | Search gaps: typing "download" filters the sidebar to Downloads while the box says "No matching settings". "Enable Custom OSD" points at a control that doesn't exist. The Vertical and Circular HUD styles have no search entries. | `SettingsView.swift:889,893`; search index line 344 | Index Downloads; fix or remove the stale entries. |

## 3. Settings that do nothing, or not what they say

I checked all 426 keys. The keys no code reads are only legacy keys kept for
migrations and aren't shown in the UI, which is fine. The real problem is
controls the user can see. Evidence paths are relative to `DynamicIsland/`;
"SV" is `components/Settings/SettingsView.swift`.

### 3.1 No effect, or hidden behind another setting (fix first)

| Pane | Label | Why it does nothing | Evidence | Conf. |
|---|---|---|---|---|
| Battery | Show battery percentage | The number is drawn only if `showBatteryPercentage && !showBatteryPercentInside`; both default to true, and the number inside the icon ignores this toggle. Turning it off changes nothing on a default install. | `DynamicIslandBattery.swift:462`; `Constants.swift:1343-1344` | confirmed |
| Battery | Percentage, CPU temperature, power icons | Not greyed out when "Show battery indicator" is off; Minimalistic UI's battery reads neither percentage nor temperature. | SV:1763-1771; `DynamicIslandHeader.swift:361,366` | confirmed |
| Media › Lyrics | Side lyrics width / horizontal offset | Hidden whenever the calendar is on (the default), yet the lyrics panel always uses them. Most users can never change them. | SV:3803-3827; `matters.swift:93-94` | confirmed |
| Media › Lyrics | Caption "Turn the calendar off to give them a full panel" | Describes an old layout: the calendar is its own Home page now. | SV:3785-3792; `NotchHomeView.swift:1038` | confirmed |
| Shelf | Allow moving files when dragging out | With "Copy items on drag" on, it does nothing and isn't disabled. | SV:4701; `ShelfItemView.swift:528` | confirmed |
| Stats | Temperature unit | Applies only to the CPU popover; the temperature beside the battery is always °C. | SV:8744; `DynamicIslandBattery.swift:408,411` | confirmed |
| Controls | Volume / brightness step and fine step | Read only while that HUD is on; with the HUD off the steppers stay enabled and do nothing. | SV:2775-2830; `SystemChangesObserver.swift:76-86` | likely |
| Screen Assistant | Enable Screen Assistant | The only way in is a shortcut that has no default, recorded in another pane. Turning it on shows nothing. | SV:9356; `ShortcutConstants.swift:34` | confirmed |
| Appearance › animation editor | Expand notch to follow animation width | Nothing reads it. | `AnimationEditorView.swift:364` | confirmed |
| Appearance › animation editor | Scale, visible width/height | The view is fixed to a square about the notch height, so anything larger is clipped. | `AnimationEditorView.swift:288-305`; `ContentView.swift:1689-1690` | likely |
| Shortcuts | Start Demo Timer | An upstream developer shortcut that starts a fixed 5-minute timer. | SV:7522 | confirmed |
| (none, hidden) | Backlight shortcuts ⌘F1 / ⌘F2 | Defaults exist, but there is no handler and no recorder. | `ShortcutConstants.swift:35-36` | confirmed |

### 3.2 Misleading or partial effect

| Pane | Label | Problem | Evidence |
|---|---|---|---|
| Media | Always show volume control | Caption says "Also on the Lock Screen tab"; it isn't there. | SV:3868 |
| Lock Screen | Reminder widget help | "…which is off in the section above": no such section exists above it. Copied from the Calendar pane. | SV:6507 |
| Controls | Play feedback when volume is changed | Shown only under the Dynamic Island card, but applies to every HUD style. | SV:3141 |
| Controls | HUD style cards | If all four styles are off (e.g. Accessibility revoked), the Dynamic Island card still looks selected, and there's no "macOS default" card. | SV:2207-2411 |
| Appearance | Use music visualizer spectrogram | The Lottie alternative shows only in the closed notch; the toggle is disabled while the Lottie list is empty, which is the default. | SV:5208; `ContentView.swift:2072-2077` |
| Media | Parallax effect (search says "Enable…") | A slider, not a toggle; the step is 1 but the value shows one decimal. | SV:3606-3614 |
| Media | Enable sneak peek | Also gates timer and AirPods sneak peeks, which the Media pane doesn't say. | `ContentView.swift:149-153` |
| Calendar | Hide all-day events | Disabled when the calendar page is off, but still filters reminder live activities. | SV:4097; `ReminderLiveActivityManager.swift:329` |
| Appearance | App icon | Only changes the running icon (shown in the Dock while Settings is open); Finder and Launchpad keep the bundle icon. | `helpers/AppIcons.swift:93-106` |
| Media | Amazon Music, NetEase, QQ, TIDAL, Cider sources | All use Now Playing, yet they're offered where Now Playing is blocked (macOS 15.4+); the fallback only triggers if the controller fails to start. | SV:3952-3958; `MusicManager.swift:925-938` |
| Media | Source footer | Upstream wording ("YouTube Music requires this third-party app…", "'Now Playing' was the only option on previous versions"), shown for any source. | SV:3491-3499 |
| Terminal | Shell path | Applies only when the shell starts; no "Restart Shell" hint. | SV:10045; `TerminalManager.swift:367` |
| Color Picker, Shortcuts | "Use Cmd+Shift+P…", "Ctrl+`" | Shortcut names typed into the text go stale once the user rebinds them. | SV:9537,7611,7634 |

### 3.3 Duplicated controls

| Setting | Where | Proposal |
|---|---|---|
| 9 lock-screen media keys | Media and Lock Screen (the copies already differ) | Keep them in Lock Screen only; put a "Configure in Lock Screen…" link in the others. |
| About 10 lock-screen calendar/reminder keys | Calendar and Lock Screen | Same. |
| Lock-screen timer widget (5 keys) | Timer and Lock Screen | Same. |
| `showCalendar` | Home "Show calendar page" and Calendar "Show calendar" | One place, one label. |
| `externalDisplayStyle` | General "External display style" and Appearance "Main screen style" | One place; a label that matches what it does. |
| Clipboard "Separate Tab" and `enableNotes` | Clipboard and Notes | Separate Tab creates the Notes tab even with Notes off: one owner for that tab (see U16). |
| `useColorCodedVolumeDisplay` | 3 copies in Controls | One. |

### 3.4 Leftovers to delete (no user effect, only confusion for maintainers)

- `updateChannel` (beta/alpha/nightly): no picker, and every channel returns
  the same feed. `CustomUpdaterViews/`, `AtollUserDriver` and
  `UpdaterSettingsView` are never created.
- `terminalMaxHeightFraction`: no control, nothing reads it.
- `appleNotesLastSyncDate`: Apple Notes sync was removed in 3.1.8.
- Unused `@Default` declarations in General and Appearance.
- `DynamicIslandExtrasMenu.swift` (used only by its own preview), `TipStore.swift`.

## 4. What to add

Ranked by value to the current users (the owner and colleagues, mostly
developers on MacBooks) against the effort.

| # | Feature | Why | Effort | Priority |
|---|---|---|---|---|
| F1 | **First-run welcome + Permissions screen** (U2, S4) | Fixes the worst first impression; every new colleague goes through it once. | M | Now |
| F2 | **Right-click menu on the notch**: Edit Tabs…, Settings…, Pause Hover for 1 h, Check for Updates… | Makes arrange mode findable (U6) and gives a way out when the notch gets in the way. | S | Now |
| F3 | **Hide in chosen apps and in full screen** (games, Keynote, video calls) | Every competing notch app has it; today there's no excluded-apps setting. | S–M | Next |
| F4 | **Actions on GitHub and ClickUp items**: approve / re-request review, mark a task done, start/stop time tracking from the row. | The pages are read-only today; acting without opening the browser is the reason to have them in the notch. | M | Next |
| F5 | **Shortcuts / App Intents**: open a tab or page, start a timer, toggle Keep Awake, next song. | Unlocks Shortcuts, Spotlight and Siri automation; there are 0 `AppIntent`s today. | M | Next |
| F6 | **Setting presets** at first run and in General: Minimal / Music / Developer | 426 keys is a lot; a preset sets sensible tabs, pages and header buttons in one click. | S–M | Next |
| F7 | **Focus sessions (Pomodoro) linked to Focus mode** | Timer and Focus detection already exist; linking them is a cheap, visible feature. | S | Later |
| F8 | **Two live activities at once in the closed notch** (e.g. a timer and music side by side, as on iPhone) | Today one activity wins; *check in the app what already happens*. | M–L | Later |
| F9 | **Messages: Instagram** (already planned: chips in the same tab) | Planned in AGENTS.md §9; keep it after the quick wins. | L | Later |
| F10 | **Settings health check**: a "Reset this pane" button and a short "what changed from default" list | Helps when a colleague says "it looks broken" and the cause is a setting. | S | Later |

What I'd **not** build yet: more Home pages or tabs. The notch is already at
its width limit on a 13" Air (U11), and each new surface makes
discoverability worse.

## 5. Suggested plan

**Now: quick wins (about 1–2 days, low risk, one release)**
- U1 (GitHub/ClickUp off for new installs), U5 (swipe setting), U10
  (recording indicator), U9 (close delay), U17 (accessibility labels and
  tooltips), S5 (menu-bar item).
- Everything in §3.1 and §3.2 that is a guard, a disabled state or a caption.
- Delete the §3.4 leftovers.

**Next: structure (one to two releases)**
- F1 + S4 (first run and permissions), F2 (right-click menu).
- Remove the duplicated lock-screen controls (§3.3), then regroup the panes
  (S1, S2).
- The shared placeholder and type tokens (U14, U15).

**Later: growth**
- F3–F10 in the order above, and Instagram in Messages.

## 6. How to know it worked

With only a handful of users, skip analytics and use checks you can run:

- A fresh macOS user account: install, open the notch, and reach a working
  Home page in **under one minute without an error screen**.
- Every Settings control: turning it on and off changes something visible,
  or the control is disabled with a reason (a checklist from §3).
- The header fits on 1024, 1280 and 1470 pt screens with every button on
  (unit test plus a screenshot).
- VoiceOver can play, pause and skip a song from the notch.
- Ask two colleagues on a 13" Air: "How do you reorder tabs?" Success is
  when they find it without being told.
