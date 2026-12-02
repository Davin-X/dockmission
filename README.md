# Dockmission

A Mission Control alternative where every window keeps its seat. Working name.

Swipe up with three fingers, or press ⌃⌥G (changeable in Settings), to cover the screen with your apps. Hover an app (or click it) to see its windows,
as a fan for up to 7 seats and a still grid from 8. Click a window to bring it up. Arrow keys move,
Return opens, Esc goes back or closes.

- Point at a running app in the Dock to see its window cards above the icon, and click one to switch to it.
  The card you point at grows a little. Rest on it to see a medium preview just above it, then a large one; choose one size or neither in Settings. Red and yellow buttons on the card you point at close or minimise its window; if the window does
  not close (usually because the app is asking about unsaved work), Dockmission brings it forward.
  Only for a Dock at the bottom of the main screen, and only for apps with a window Dockmission has seen.
  The keys and search work in the full grid only.
- Settings (▦ → Settings…) has the keyboard shortcut, the swipe and Dock cards on or off, what resting on a card
  does, both permissions, and opening at login. It opens by itself at launch while Accessibility is not allowed.
  Opening at login starts the copy of the app you switched it on from, here the one in this folder.
- Letters pick an app in grid order (A is the first place, gaps included), like clicking its icon. Then type a
  window number. Numbers work on chosen cards (letter, click or keys), not on ones opened by hovering.
- Press / to search app names and window titles. Windows that do not match are dimmed, never moved. Return
  opens the match, up and down arrows change it, Esc clears.
- Hold Space to see the pointed-at or selected window large.
- Closing a window leaves its seat empty. The app's next new window takes the first empty seat, else the end.
  A window's number is its seat, so it stays the same while the window is open.
- Apps start in alphabetical order, then keep their places. A quit app leaves a gap that a new app can take.
- Seats are kept in memory only. They start over when Dockmission restarts, and an app's seats also start
  over once Dockmission knows of no windows for it.
- macOS only lists windows on the current desktop, so Dockmission remembers the ones it has seen.
  It cannot know a window until its desktop has been shown while the app runs. An app with no window
  seen yet has no number and says "not seen yet"; clicking it opens the app.
- The swipe uses Apple's private MultitouchSupport framework, so a macOS update can break it and the app
  cannot go in the Mac App Store. ⌃⌥G does not depend on it. In Trackpad settings, three-finger swipe up
  must not already do something (move Mission Control to four fingers). A trackpad connected after launch
  (and maybe any trackpad after sleep) needs a Dockmission restart.
- Window pictures use one more private call, `_AXUIElementGetWindow`, to tell windows apart that share a title and
  a place. If a macOS update removes it, matching falls back to place and title, and such windows get no picture.
- The background is a blur of what is behind the grid, which can include open windows.

Cards show a picture of each window once Dockmission has Screen Recording access (System Settings > Privacy &
Security); quit and reopen it after granting. Pictures are taken when you visit an app and when
the grid opens; they stay in memory and are never saved. Without access, or for
a window that cannot be told apart from another, the card shows the app icon and title.

The design mockup is `design/index.html`.

## Layout

- `Sources/Dockmission/App.swift`: menus, full-screen panel, launch
- `Sources/Dockmission/HotKey.swift`: the system-wide keyboard shortcut
- `Sources/Dockmission/Settings.swift`: the Settings window and saved choices
- `Sources/Dockmission/Windows.swift`: listing, seats, switching, log
- `Sources/Dockmission/Grid.swift`: the screen (apps, fan, grid, keyboard)
- `Sources/Dockmission/Dock.swift`: the cards shown when you point at an app in the Dock
- `Sources/Dockmission/DockCards.swift`: how the Dock cards and the large preview look
- `Sources/Dockmission/Layout.swift`: card placement and arrow-key rules
- `Sources/Dockmission/Previews.swift`: window pictures for the cards and the large preview
- `Sources/Dockmission/Stall.swift`: records what the app was doing when it stops responding
- `Sources/Dockmission/Swipe.swift`: three-finger swipe up (private framework)

There is no update check yet: the repo is private, and a download for another Mac needs a paid Apple Developer
membership to be signed. Add one once there is something to share.

## Build and run

Needs macOS 14 or later and Xcode (the Command Line Tools alone cannot build it).

    scripts/dev.sh

It runs the tests, builds `Dockmission.app` and restarts it. The version is set in `scripts/build-app.sh`; the
app icon is `assets/AppIcon.icns`, redrawn with `swift scripts/make-icon.swift`. If a test or the build fails, the running app is
left alone. (`scripts/build-app.sh` only builds.)

Open it with `open` (or Finder), not by running the binary, so macOS gives the Accessibility
permission to Dockmission and not to your terminal. Grant it in System Settings, Privacy & Security,
Accessibility.

### Keep the permission across rebuilds

Without a certificate the app gets a throwaway signature, and after each rebuild you have to remove
Dockmission from the Accessibility list and add it again. To avoid that, once per Mac:

1. Run `scripts/make-cert.sh`. It adds a `Dockmission Dev` code-signing certificate to your login keychain.
2. Run `scripts/dev.sh`. If macOS asks whether `codesign` may use the key, enter your Mac password and
   choose Always Allow.
3. Remove Dockmission from the Accessibility list and add it one more time.

The certificate stays in your keychain and is only for local builds, not for giving the app to others.

Log (app names and result codes, no window titles): `~/Library/Logs/Dockmission.log`. At about 1 MB it moves to
`Dockmission.log.old`, replacing the one before.

If the app stops responding for over a second, the log says so and `~/Library/Logs/Dockmission-stall.txt`
records what the code was doing (latest time only).

## Tests

    scripts/dev.sh

runs them before building. To run only the tests, `swift test` needs Xcode rather than the Command Line
Tools; if it fails on a SwiftUI macro, run `. scripts/xcode-env.sh` first.
