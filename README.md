<div align="center">

<img src="assets/icon.png" width="128" alt="Dockmission logo">

# Dockmission

**Mission Control where every window keeps its seat.**

Swipe up with three or four fingers (or press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>G</kbd>) and see every app and window at once; swipe down to close.
Point at an app in the Dock and its windows pop up above the icon.

[**Website**](https://davin-x.github.io/dockmission/) · [**Download**](https://github.com/Davin-X/dockmission/releases/latest)

[![CI](https://github.com/Davin-X/dockmission/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Davin-X/dockmission/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-orange?logo=swift)
[![MIT license](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

</div>

---

## Demo

### Stage Strip

The app in front stays on screen; the rest wait in a strip at the left edge. Switch it on in Settings.

<img src="assets/strip.png" alt="The Stage Strip at the left edge of the screen: a card for each other app, with a picture of its window" width="320">

### Mission grid

Every app and window at once.

<img src="assets/demo.gif" alt="The Dockmission grid: an app fans out its windows, resting on a card shows a preview, and search finds a window by its title" width="900">

**Rest on a card** to read the window before you switch to it.

<img src="assets/preview.jpg" alt="Five window cards fanned out from the Preview app, with a preview of the chosen one" width="900">

### Dock cards

**Point at the Dock** to get the same cards above the icon. Rest on one and the preview opens medium, then large (or choose only one, or neither, in Settings).

<img src="assets/dock.gif" alt="Pointing along the Dock shows window cards with a label naming their app; resting on a card opens a medium preview, then a large one" width="900">

## Why

Mission Control reshuffles your windows every time you open it. Dockmission does not. Apps keep their order in the grid, and windows keep their **seat numbers**, so you build muscle memory: `B`, then `2`.

## Features

| | |
|---|---|
| **Stage Strip** | Keeps the app in front on screen and parks the others in a strip at the left edge, with window previews and groups. `⌥Tab` switches apps and `` ⌥` `` cycles windows. Off until you switch it on. |
| **Full grid** | Every running app with windows, alphabetical the first time, then in the same order. When an app quits, the ones after it move up. |
| **Window cards** | Hover or click an app to fan out its windows, up to 7 in a row. Past 14, a "more" card shows the rest. Cards show pictures of each window. |
| **Dock cards** | Point at an app in the Dock to see its windows above or beside the icon. Rest on a card for a medium, then a large preview. Red and yellow buttons close or minimise. |
| **Second menu bar** | Off by default. On a Mac with a notch, rest the pointer on the notch to get a small bar with the menu bar items of other apps that do not fit. Click one to open its menu |
| **Fast switching** | An app with one window switches straight to it on click. Resting on another Dock icon swaps the open cards, or closes them if it has no windows. Switching apps closes them too. |
| **Keyboard first** | Letters pick an app, numbers pick a window, `Tab` steps through apps, `/` searches, `Space` previews, arrows and `Return` work, `Esc` goes back. |
| **Stable seats** | A window you close in its app leaves its seat empty, and the app's next window takes the first empty seat. The grid's own red button moves later windows up instead. |

## Quick start

Needs **macOS 14+**, on Apple silicon or Intel. There are two ways to get Dockmission:

| | Install the download | Build from source |
|---|---|---|
| **Xcode needed** | No | Yes (the Command Line Tools alone cannot build it) |
| **First opening** | Blocked by macOS until you choose **Open Anyway** | Opens normally |
| **Updating** | The menu bar menu says when there is a newer release: quit, then replace the app with it | `git pull`, then `scripts/dev.sh` |

### Install the download

1. Download `Dockmission-<version>.dmg` from the [latest release](https://github.com/Davin-X/dockmission/releases/latest).
2. Open it and drag `Dockmission.app` onto **Applications** in the same window, then eject the disk image.
3. Open it. The app is not notarized (Apple's malware check), so macOS blocks it the first time. Click **Done**, not **Move to Bin**.
4. Allow it, once:
   - **macOS 15 or later:** open **System Settings → Privacy & Security**, scroll down to **Security**, click **Open Anyway** next to the message about Dockmission, and confirm with your password or Touch ID.
   - **macOS 14:** in Applications, Control-click `Dockmission.app`, choose **Open**, then **Open** again.
5. Allow the [permissions](#permissions) it asks for.

If **Open Anyway** is not there, open the app again and go straight back to that page. You can instead remove the download mark in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Dockmission.app
```

Either way you are skipping Apple's check, so only do it for a copy from someone you trust. Leave Gatekeeper itself switched on.

If a permission shows as on after an update but Dockmission does not have it, remove its entry with **−** in that list and add the app again.

### Build from source

```bash
git clone https://github.com/Davin-X/dockmission.git
cd dockmission
scripts/make-cert.sh   # once per Mac: a local signing certificate, so permissions survive rebuilds
scripts/dev.sh         # runs the tests, builds Dockmission.app, and (re)starts it
```

Open the app with `open` or Finder, not by running the binary, so macOS gives the permissions to Dockmission and not to your terminal.

### Permissions

| Permission | What it is for | Required |
|---|---|---|
| **Accessibility** | Reading, raising, closing and minimising windows | Yes |
| **Screen Recording** | The window pictures on the cards | No. Without it cards show the app icon and title |

On first launch Dockmission asks for both. It opens Settings at launch while Accessibility is missing. If an entry is missing from the Screen Recording list, add `Dockmission.app` with **+**. After granting Screen Recording, **quit and reopen** the app.

Pictures are taken when you visit an app and when the grid opens. They stay in memory and are never saved.

## Using it

| Key / gesture | Does |
|---|---|
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>G</kbd> or 3/4-finger swipe up | Open the grid (shortcut changeable in Settings) |
| 3/4-finger swipe down | Close the grid |
| Hover or click an app | Show its windows |
| Click a window | Bring it up |
| Letter, then number | Pick an app in grid order (`A` is the first place), then a window |
| `/` | Search app names and window titles. Non-matches dim and never move |
| Hold `Space` | See the pointed-at window large |
| `Tab`, `Shift`+`Tab` | Show the next or previous app's windows, the first one chosen |
| Arrows, `Return`, `Esc` | Move, open, go back or close |

Settings (the **Settings** button at the bottom right of the grid, <kbd>⌘</kbd><kbd>,</kbd> while the grid is open, or the Dock-shaped menu bar icon → Settings…) has the shortcut, the swipe and its finger count, the Stage Strip, Dock cards, what resting on a card does, both permissions, opening at login, and the update check.

<img src="assets/settings.png" alt="The Dockmission Settings window: the shortcut and swipe, the grid background, the new Stage Strip switch, Dock cards and permissions" width="420">

### Previews, privacy and navigation

Use **Refresh** to rescan the grid. Hover for a full title or hold the preview key for a larger view. If a preview is unavailable, restore the window on its desktop and refresh. Check **Settings → Permissions** for Screen Recording access. Some apps prevent capture.

**Settings** includes the grid shortcut recorder, search and preview key choices, hover delays and exclusions. VoiceOver users can use the adjustable match count to move through search results and the actions on each card to read its title or select it for arrangement. Escape exits search, then backs out of open cards and the grid.

**Private previews** clears cached images, uses a solid grid background and stops new captures. Icons and titles remain visible. Images are held in memory only. Clearing the cache while previews are enabled allows new pictures to be taken. Excluding a display excludes apps with a window centred there because Stage Strip hides whole apps.

### Arrange windows

**Drag a window card** from Stage Strip, a Dock preview or Mission Grid into a panel in the layout bar at the top of the screen. Release over the panel you want. The window moves immediately. Click a preview in the next empty panel to fill it. Click × to stop and keep the windows already placed.

**Alternatively, pick specific windows** by ⌘-clicking window cards in Stage Strip (including expanded previews), Dock previews or Mission Grid. Mix sources in any order. To leave Mission Grid and keep picking, close the grid with its shortcut. Click a numbered layout in the floating bar to arrange the windows in selection order. Click an app icon in the bar to remove that window, or × to cancel. When Stage Strip is enabled, the selected apps become a group.

**For automatic selection**, with no windows picked, choose **Arrange Windows** from Dockmission’s menu bar icon on the display you want to use. Split two windows left and right, put one above or below two others, or fill four corners. The frontmost eligible window takes the left half, the wide panel, or the top-left corner. Remaining windows follow front-to-back order.

Minimized, full-screen and fixed-size windows are skipped. If too few windows qualify, choose windows from the previews in each remaining panel. Some apps enforce minimum sizes that can cause overlap.

Menu layouts and numbered picks show a preview first. Choose **Apply** or **Cancel**. During a drag, the outlines show the layout and releasing the card applies it. **Undo Window Arrangement** restores the previous positions for the last arrangement, including a partially filled layout.

**Workspaces → Save Current Workspace** stores visible resizable window positions by display and app. Restore moves the same windows back; a window reopened since then takes the nearest saved position of its app. It previews the result on connected displays, so check the titles before applying if windows were reopened. A workspace stores its name and positions locally without screenshots or window titles. It does not launch closed apps.

## Stage strip

Switch it on with **Stage Strip** in Settings or in the menu bar icon's menu. The app in front stays on screen; the others are hidden and wait as pictures in a strip on the left of the main screen, which comes out when the pointer is pushed against the left edge (or crosses it onto a monitor there), or two fingers swipe in from the trackpad's left edge. The app or group on screen has a card too, at the top with a green outline; drop another card on it to bring that app beside it. Click a card to switch. Rest the pointer on a card with two or more windows to see a preview of each beside it, and click one to go to that window (⇧-click to add its app). As the strip starts, apps already hidden are shown for a moment to take their pictures. To group apps, drop a card onto another card in the strip, and they wait there as one stack. Or drag a card out of the strip and drop it where you want that window, on any monitor, or ⇧-click it, to put the app on screen with the one in front. A group stays one when you switch away: it waits in the strip as a single stack with each app's icon, and picking it brings them all back. ⇧-clicking one of its apps onto another stage, or dropping its card onto another card, moves it there. Groups last until you switch the strip off or Dockmission quits. An app with several windows shows as a stack: click the edge of a card behind to bring that window forward (up to three; more are counted). Scroll the strip when the cards do not all fit. Drag the handle on the strip's right side to resize it. Tick **Keep Strip Visible** to have it stay; windows under it are then moved aside, and those on other monitors are left where they are. Switching it off again, or quitting Dockmission, shows the apps the strip hid (not ones you hid with ⌘H while it was on) and breaks up the groups; after a crash or force quit, apps can stay hidden.

While the strip is on, it also switches from the keyboard. <kbd>⌥</kbd><kbd>`</kbd> goes round the windows of the app or group on stage, passing over minimized ones: each tap of <kbd>`</kbd> brings the next window forward at once, and no cards come out. With no other window on stage, it only shows a short note saying so; <kbd>⌥</kbd><kbd>Tab</kbd> switches apps. (While the strip is on, those keys cannot type a grave accent, or accented letters such as à and è that start with it.) Hold <kbd>⌥</kbd> and:

| Keys | What happens |
|---|---|
| <kbd>Tab</kbd> | The strip comes out with the app or group used before highlighted, so a quick tap goes back to it; tap again to move down, <kbd>⇧</kbd><kbd>Tab</kbd> to move up. If the highlight stays for a moment on a card with two or more windows, previews of them show beside it |
| <kbd>`</kbd> | Steps through the highlighted app's or group's windows, bringing each forward at once if it is on stage |
| Let go of <kbd>⌥</kbd> | Switches to the highlight |
| <kbd>Space</kbd> | Puts it beside the current app instead |
| <kbd>Esc</kbd> | Cancels; windows already brought forward stay |

## Good to know

- macOS only lists windows on the current desktop, so Dockmission remembers the ones it has seen. “No windows” means no accessible windows were found. “App busy” means the app did not respond. Open a window and refresh the grid.
- Seats are kept in memory only and start over when Dockmission restarts.
- Dock cards work for a Dock at the bottom or the side, on any screen, and only for apps with a window Dockmission has seen.
- The background is your desktop picture, as in Mission Control. Without Screen Recording it is a blur of what is behind the grid, which can include open windows. Settings also offers Blur and Solid.

### Updates and the network

At launch and about once a day Dockmission asks `api.github.com` for its latest release. If that is newer, the menu bar menu shows **Update available**, which opens the releases page; nothing is downloaded or installed for you. **Check for Updates…** in the same menu asks right away. GitHub sees your IP address and the usual request headers, which include the app's name and build number and the version of macOS's network layer and kernel (from which the macOS version can be told). This is the only thing Dockmission itself sends over the network, and **Check for updates automatically** in Settings turns the automatic asking off.

### Private APIs

- The **swipe** uses Apple's private MultitouchSupport framework, so a macOS update can break it and the app cannot go in the Mac App Store. `⌃⌥G` does not depend on it. Use 3 or 4 fingers, whichever macOS does not already use for Mission Control; Settings shows which is free. A trackpad connected after launch needs a restart of Dockmission.
- **Window pictures** use `_AXUIElementGetWindow` to tell apart windows that share a title and place. If it disappears, matching falls back to place and title.

## Project layout

```
Sources/Dockmission/
  App.swift         menus, full-screen panel, launch
  Grid.swift        the screen: apps, fan, grid, keyboard
  GridModel.swift   grid state and the preview cache
  Dock.swift        cards shown when you point at an app in the Dock
  DockCards.swift   how the Dock cards and the large preview look
  Windows.swift     listing, seats, switching, log
  Previews.swift    window pictures
  Layout.swift      card placement and arrow-key rules
  Settings.swift    the Settings window and saved choices
  HotKey.swift      the system-wide shortcut
  Strip.swift       the stage strip
  Swipe.swift       trackpad swipes (private framework)
  ExtrasBar.swift   the second menu bar under the notch
  Updates.swift     asking GitHub for a newer release
  Stall.swift       records what the app was doing when it stopped responding
Tests/DockmissionTests/   unit tests
scripts/                  dev.sh, build-app.sh, release.sh, make-cert.sh, make-icon.swift
design/index.html         the design mockup
docs/                     the website; its workflow copies the images from assets/
```

## Development

```bash
scripts/dev.sh      # tests, build, restart. A failing test leaves the running app alone
swift test          # tests only (run `. scripts/xcode-env.sh` first if it fails on a SwiftUI macro)
```

- GitHub Actions runs `scripts/release.sh` on pull requests and on `main`, and keeps the disk image for 14 days. That build is signed ad hoc, so macOS asks for the permissions again after installing it.
- The version is set in `scripts/build-app.sh`. The icon is `assets/AppIcon.icns`, redrawn with `swift scripts/make-icon.swift` (the README logo `assets/icon.png` is a 256 px export of it).
- `scripts/make-cert.sh` adds a `Dockmission Dev` certificate to your login keychain so builds get a stable signature and macOS keeps your permissions. If macOS asks whether `codesign` may use the key, enter your Mac password and choose **Always Allow**. On another Mac it makes a different certificate, so use that one for local builds only: [releases](#distribution) need the original.
- Opening at login starts the copy of the app you switched it on from.

### Logs

`~/Library/Logs/Dockmission.log` records app names and result codes, never window titles. At about 1 MB it moves to `Dockmission.log.old`. If the app stops responding for over a second, the log says so and `~/Library/Logs/Dockmission-stall.txt` records what the code was doing.

## Distribution

```bash
scripts/release.sh   # tests, then builds Dockmission-<version>.dmg for Apple silicon and Intel
```

Releases are signed with the maintainer's own `Dockmission Dev` certificate, and macOS ties the permissions to it. A release signed any other way makes everyone grant them again, and the script warns about that. Keep a backup of the certificate and its key.

Then make a draft, fill in what's new, and publish it on GitHub:

```bash
gh release create v<version> Dockmission-<version>.dmg Dockmission-<version>.dmg.sha256 --draft --target main --title "Dockmission <version>" --notes-file .github/release-notes.md
```

Tag each release with its version, such as `v0.2.0`: the update check ignores any other form. Publish it as a normal release: the check does not see drafts or pre-releases. Opening without the **Open Anyway** step needs a paid Apple Developer membership (Developer ID and notarization).

## Feedback

Dockmission is early, and reports of what does and does not work are welcome: [open an issue](https://github.com/Davin-X/dockmission/issues/new). Questions and ideas go in [Discussions](https://github.com/Davin-X/dockmission/discussions). It helps to say, in an issue:

- your macOS version and Mac model, and which trackpad you use
- whether installing and the permissions went smoothly
- whether the shortcut, the swipe and the Dock cards work, and anything slow or odd

For a bug, `~/Library/Logs/Dockmission.log` usually shows what happened. It names the apps you run, so read it before attaching it.

## More Mac apps by me

| | App | What it does |
|:-:|---|---|
| <a href="https://davin-x.github.io/project-purge/"><img src="https://davin-x.github.io/project-purge/icon.svg" width="40" alt=""></a> | [**Project Purge**](https://davin-x.github.io/project-purge/) | See what's eating your developer disk, and clean it safely |
| <a href="https://davin-x.github.io/visto-gallery/"><img src="https://davin-x.github.io/icons/vistogallery.png" width="40" alt=""></a> | [**VistoGallery**](https://davin-x.github.io/visto-gallery/) | Photo viewer, RAW editor and duplicate cleaner, with no cloud lock-in |
| <a href="https://davin-x.github.io/mergefolders/"><img src="https://davin-x.github.io/icons/mergefolders.png" width="40" alt=""></a> | [**Merge Folders**](https://davin-x.github.io/mergefolders/) | Merge folders from Finder or Terminal without overwriting files |
| <a href="https://github.com/Davin-X/nymbra"><img src="https://davin-x.github.io/icons/nymbra.png" width="40" alt=""></a> | [**Nymbra**](https://github.com/Davin-X/nymbra) | A native terminal emulator written from scratch |

All of them: [davin-x.github.io](https://davin-x.github.io/)

## License

[MIT](LICENSE). Dockmission is a personal project and is not affiliated with Apple. Mission Control and macOS are Apple's trademarks.
