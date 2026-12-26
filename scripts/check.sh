#!/bin/bash
# Runs the ClipboardKit tests in an iPhone simulator, then checks that the whole app builds.
# Usage: scripts/check.sh [result bundle path]
set -euo pipefail
cd "$(dirname "$0")/.."

# The app needs a recent iOS, so take an iPhone from the newest version installed.
device="$(xcrun simctl list devices available --json |
  jq -r '[.devices | to_entries[] | (.key | capture("iOS-(?<v>[0-9-]+)$").v // empty | split("-") | map(tonumber)) as $v
    | .value[] | select(.name | startswith("iPhone")) | {v: $v, udid}] | max_by(.v).udid // empty')"

if [ -z "$device" ]; then
  echo "No iPhone simulator is available." >&2
  exit 1
fi

xcodebuild test -quiet -project Clipboard.xcodeproj -scheme ClipboardKit \
  -destination "id=$device" ${1:+-resultBundlePath "$1"} CODE_SIGNING_ALLOWED=NO

xcodebuild build -quiet -project Clipboard.xcodeproj -scheme Clipboard \
  -destination "id=$device" CODE_SIGNING_ALLOWED=NO
