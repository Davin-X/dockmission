# WindowGrid

A Mission Control alternative where every window keeps its seat. Working name.

Step 1 (now): ⌃⌥G shows a plain list of open windows by app. Click one to bring up that window.
macOS only lists windows on the current desktop, so WindowGrid remembers the ones it has seen
(in memory only). It cannot know a window until its desktop has been shown while the app runs.
Next: app icons, fan, grid and fixed seats. The design mockup is `design/index.html`.

## Build and run

    scripts/build-app.sh
    open WindowGrid.app

Open it with `open` (or Finder), not by running the binary, so macOS gives the Accessibility
permission to WindowGrid and not to your terminal. Grant it in System Settings, Privacy & Security,
Accessibility. After a rebuild, remove WindowGrid from that list and add it again.

Log (app names and result codes, no window titles): `~/Library/Logs/WindowGrid.log`

## Tests

    swift test
