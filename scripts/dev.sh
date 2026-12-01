#!/bin/sh
# Tests, builds and restarts WindowGrid. A failing test or build leaves the running app alone.
set -eu
cd "$(dirname "$0")/.."
. scripts/xcode-env.sh
swift test
scripts/build-app.sh
app="$PWD/WindowGrid.app/Contents/MacOS/WindowGrid"
pkill -f "$app" || true
while pgrep -f "$app" >/dev/null; do sleep 0.1; done
# macOS can refuse for a moment after the old copy quits
open WindowGrid.app || { sleep 1; open WindowGrid.app; }
echo "WindowGrid restarted. Log: ~/Library/Logs/WindowGrid.log"
