#!/bin/sh
# Tests, then packs a universal Dockmission.app into Dockmission-<version>.dmg and .zip.
set -eu
cd "$(dirname "$0")/.."
. scripts/xcode-env.sh
swift test
scripts/build-app.sh --arch arm64 --arch x86_64
archs="$(lipo -archs Dockmission.app/Contents/MacOS/Dockmission)"
for arch in arm64 x86_64; do
  case " $archs " in *" $arch "*) ;; *) echo "The build lacks $arch (has: $archs)"; exit 1 ;; esac
done
codesign --verify --strict Dockmission.app
version="$(plutil -extract CFBundleShortVersionString raw Dockmission.app/Contents/Info.plist)"
zip="Dockmission-$version.zip"
rm -f "$zip"
ditto -c -k --keepParent Dockmission.app "$zip"
# the disk image shows the app beside a way into Applications
dmg="Dockmission-$version.dmg"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto Dockmission.app "$stage/Dockmission.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -volname Dockmission -srcfolder "$stage" -format UDZO "$dmg"
hdiutil verify -quiet "$dmg"
shasum -a 256 "$dmg" "$zip"
