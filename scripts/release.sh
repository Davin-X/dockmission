#!/bin/sh
# Tests, then packs a universal Dockmission.app into Dockmission-<version>.zip.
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
shasum -a 256 "$zip"
