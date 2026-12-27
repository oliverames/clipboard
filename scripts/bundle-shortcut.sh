#!/bin/bash
# Build phase: copies the signed shortcut into the app. A release for devices fails without a current one, because its
# button in settings would do nothing. Other builds go on without it, and settings hides the button.
set -euo pipefail
folder="$SRCROOT/Shortcut"
destination="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Save Copy.shortcut"
rm -f "$destination"

if [ -s "$folder/Signed/Save Copy.shortcut" ] &&
   [ "$(shasum -a 256 < "$folder/Save Copy.plist")" = "$(cat "$folder/Signed/source.sha256" 2>/dev/null)" ]; then
  install -m 644 "$folder/Signed/Save Copy.shortcut" "$destination" # Signing leaves it private to its owner.
elif [ "$CONFIGURATION" = Release ] && [ "$PLATFORM_NAME" = iphoneos ]; then
  echo "error: The signed shortcut is missing or out of date. Run scripts/sign-shortcut.sh."
  exit 1
else
  echo "note: Building without the signed shortcut. Run scripts/sign-shortcut.sh to include it."
fi
