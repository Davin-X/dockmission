#!/bin/sh
# Builds WindowGrid.app in the repo folder. Uses Xcode from the SSD when it is mounted, else the current tools.
set -eu
cd "$(dirname "$0")/.."
if [ -z "${DEVELOPER_DIR:-}" ]; then
  for x in /Volumes/Xcode/*/Xcode.app; do
    [ -d "$x" ] && export DEVELOPER_DIR="$x/Contents/Developer"
  done
fi
swift build -c release
bin="$(swift build -c release --show-bin-path)/WindowGrid"
rm -rf WindowGrid.app
mkdir -p WindowGrid.app/Contents/MacOS
cp "$bin" WindowGrid.app/Contents/MacOS/WindowGrid
cat > WindowGrid.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.windowgrid</string>
  <key>CFBundleName</key><string>WindowGrid</string>
  <key>CFBundleExecutable</key><string>WindowGrid</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
# shortcut: ad-hoc signature, so Accessibility must be re-granted after each rebuild; sign with a certificate to keep it.
codesign --force --sign - WindowGrid.app
echo "Built $PWD/WindowGrid.app"
