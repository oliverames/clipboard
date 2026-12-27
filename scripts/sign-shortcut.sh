#!/bin/bash
# Has Apple sign the shortcut that ships in the app, from Shortcut/Save Copy.plist. Run it before a release build.
# iOS only imports signed shortcuts. Signing needs a Mac signed in to iCloud, and no key or password.
# The result stays out of git, and scripts/bundle-shortcut.sh copies it into the app.
set -euo pipefail
cd "$(dirname "$0")/../Shortcut"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
plutil -convert binary1 -o "$work/Save Copy.shortcut" "Save Copy.plist"

rm -rf Signed
mkdir Signed
shortcuts sign --mode anyone --input "$work/Save Copy.shortcut" --output "Signed/Save Copy.shortcut"
shasum -a 256 < "Save Copy.plist" > Signed/source.sha256
echo "Signed Shortcut/Signed/Save Copy.shortcut"
