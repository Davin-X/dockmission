#!/bin/sh
# Tests, builds and restarts Dockmission. A failing test or build leaves the running app alone.
set -eu
cd "$(dirname "$0")/.."
. scripts/xcode-env.sh
swift test
scripts/build-app.sh
app="$PWD/Dockmission.app/Contents/MacOS/Dockmission"
pkill -f "$app" || true
while pgrep -f "$app" >/dev/null; do sleep 0.1; done
# macOS can refuse for a moment after the old copy quits
open Dockmission.app || { sleep 1; open Dockmission.app; }
echo "Dockmission restarted. Log: ~/Library/Logs/Dockmission.log"
