#!/bin/sh
# Tests, then packs a universal Dockmission.app into Dockmission-<version>.dmg.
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
# the disk image shows the app beside a way into Applications
dmg="Dockmission-$version.dmg"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto Dockmission.app "$stage/Dockmission.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -volname Dockmission -srcfolder "$stage" -format UDZO "$dmg"
hdiutil verify -quiet "$dmg"
shasum -a 256 "$dmg" | tee "$dmg.sha256"
# macOS ties users' permissions to the certificate that signed v0.2.0
if ! codesign -d -r- Dockmission.app 2>&1 | grep -qi 0e804496e6f9d0d7fc8226f94199f4edcba07efb; then
  echo "Do not publish this build: it is not signed with the release certificate, so users would have to grant the permissions again." >&2
fi
