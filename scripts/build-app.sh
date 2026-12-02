#!/bin/sh
# Builds WindowGrid.app in the repo folder.
set -eu
cd "$(dirname "$0")/.."
. scripts/xcode-env.sh
swift build -c release
bin="$(swift build -c release --show-bin-path)/WindowGrid"
rm -rf WindowGrid.app
mkdir -p WindowGrid.app/Contents/MacOS WindowGrid.app/Contents/Resources
cp "$bin" WindowGrid.app/Contents/MacOS/WindowGrid
cp assets/AppIcon.icns WindowGrid.app/Contents/Resources/
version=0.2
# counts up with every commit, so a newer build can be told from an older one
number="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
cat > WindowGrid.app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.windowgrid</string>
  <key>CFBundleName</key><string>WindowGrid</string>
  <key>CFBundleExecutable</key><string>WindowGrid</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$number</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
# macOS ties the Accessibility grant to the signature: the same certificate each time should keep it.
identity="WindowGrid Dev"
if ! security find-identity -p codesigning | grep -q "\"$identity\""; then
  identity="-"
  echo "No \"WindowGrid Dev\" certificate (see README), so Accessibility must be granted again after this build."
fi
codesign --force --sign "$identity" WindowGrid.app
echo "Built $PWD/WindowGrid.app"
