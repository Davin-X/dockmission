#!/bin/sh
# Builds Dockmission.app in the repo folder. Arguments go to swift build.
set -eu
cd "$(dirname "$0")/.."
. scripts/xcode-env.sh
swift build -c release "$@"
bin="$(swift build -c release "$@" --show-bin-path)/Dockmission"
rm -rf Dockmission.app
mkdir -p Dockmission.app/Contents/MacOS Dockmission.app/Contents/Resources
cp "$bin" Dockmission.app/Contents/MacOS/Dockmission
cp assets/AppIcon.icns Dockmission.app/Contents/Resources/
version=0.2.0
# counts up with every commit, so a newer build can be told from an older one
number="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
cat > Dockmission.app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.davin-x.dockmission</string>
  <key>CFBundleName</key><string>Dockmission</string>
  <key>CFBundleExecutable</key><string>Dockmission</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$number</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
# macOS ties the Accessibility grant to the signature: the same certificate each time should keep it.
identity="Dockmission Dev"
if ! security find-identity -p codesigning | grep -q "\"$identity\""; then
  identity="-"
  echo "No \"Dockmission Dev\" certificate (see README), so Accessibility must be granted again after this build."
fi
# hardened runtime: other programs cannot load their code into the app and borrow its permissions
codesign --force --options runtime --sign "$identity" Dockmission.app
echo "Built $PWD/Dockmission.app"
