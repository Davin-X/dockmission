# Sourced by the other scripts: uses Xcode from the SSD when it is mounted, else the current tools.
if [ -z "${DEVELOPER_DIR:-}" ]; then
  for x in /Volumes/Xcode/*/Xcode.app; do
    if [ -d "$x" ]; then export DEVELOPER_DIR="$x/Contents/Developer"; fi
  done
fi
