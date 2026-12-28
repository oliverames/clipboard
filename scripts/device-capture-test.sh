#!/bin/bash
#
# device-capture-test.sh — measure Clipboard's background capture on a real iPhone.
#
# The simulator allows pasteboard reads that an iPhone refuses, so capture can only be proven
# on a device. This script does not test anything by itself: it resets the
# capture ledger, walks you through copying N items across apps in each of the ways the
# app can be "closed", then pulls the ledger back off the phone and prints the miss rate
# for each phase.
#
# It never installs or launches anything without you running it. Installing the Debug
# build on the phone is a separate step you do in Xcode first.
#
# Requirements:
#   - A Debug build of Clipboard installed on the iPhone (Settings > Diagnostics on).
#   - The phone connected and trusted; `xcrun devicectl list devices` shows it.
#   - Paste permission Allowed and Location set to Always (the app's onboarding).
#
# Usage:
#   scripts/device-capture-test.sh                 # auto-pick the one connected device
#   scripts/device-capture-test.sh <device-udid>   # or name the device
#   N=10 INTERVAL=30 scripts/device-capture-test.sh # override copies-per-phase / seconds
#
set -u

BUNDLE_ID="com.oliverames.clipboard"
N="${N:-10}"
INTERVAL="${INTERVAL:-30}"
OUT_DIR="${OUT_DIR:-$HOME/Desktop/clipboard-capture-test-$(date +%Y%m%d-%H%M%S)}"

DEVICE="${1:-}"
if [ -z "$DEVICE" ]; then
  # Pick the single connected device, if there is exactly one.
  DEVICE=$(xcrun devicectl list devices 2>/dev/null | awk '/connected/{print $(NF-2)}' | head -1)
fi
if [ -z "$DEVICE" ]; then
  echo "No connected device found. Pass a UDID: scripts/device-capture-test.sh <udid>"
  echo "List devices with: xcrun devicectl list devices"
  exit 1
fi

mkdir -p "$OUT_DIR"
echo "Device:    $DEVICE"
echo "Bundle:    $BUNDLE_ID"
echo "Per phase: $N copies, $INTERVAL s apart"
echo "Output:    $OUT_DIR"
echo

pause() { read -r -p "$1" _; }

launch_env() { # launch_env KEY [VALUE] — launch the app once with an env var
  local output status
  output=$(xcrun devicectl device process launch --terminate-existing \
    --device "$DEVICE" --environment-variables "{\"$1\":\"${2:-1}\"}" "$BUNDLE_ID" 2>&1)
  status=$?
  if [ "$status" -ne 0 ]; then
    echo "Failed to launch $BUNDLE_ID with $1=1 (exit $status):" >&2
    echo "$output" >&2
    return 1
  fi
}

pull_ledger() { # pull_ledger <label>
  local label="$1"
  echo "  Staging the ledger from the app (launching with CLIPBOARD_EXPORT_LEDGER=1)…"
  if ! launch_env CLIPBOARD_EXPORT_LEDGER; then
    echo "  WARNING: the staging launch failed, so the ledger pulled below may be stale." >&2
  fi
  sleep 3
  local dest="$OUT_DIR/ledger-$label.jsonl"
  if xcrun devicectl device copy from \
        --device "$DEVICE" --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
        --source Documents/capture-ledger.jsonl --destination "$dest" >/dev/null 2>&1; then
    echo "  Pulled -> $dest"
  else
    echo "  Could not pull the ledger with devicectl."
    echo "  Open the app on the phone: Settings > Diagnostics and read the miss rate there."
  fi

  # The report doesn't depend on the ledger, which has nothing in it before the first copy.
  local report="$OUT_DIR/report-$label.txt"
  if xcrun devicectl device copy from \
        --device "$DEVICE" --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
        --source Documents/capture-report.txt --destination "$report" >/dev/null 2>&1; then
    # The app counts each copy, including the background ones iOS gives no number.
    grep -E '^Copies:' "$report" | sed 's/^/    /' || true
  else
    echo "  Could not pull the report with devicectl."
  fi
}

cat <<EOF
Before you start:
  1. Install the Debug build on the phone from Xcode (this script won't install it).
  2. Open Clipboard, finish onboarding: Allow Paste, Location = Always. In Clipboard's
     settings choose Save by Itself and set up the shortcut to measure background capture.

The test uses its own clippings and settings. Your own come back when it ends.
EOF
pause "Press Enter when that's done… "

trap 'echo "Putting your clippings and settings back…"; launch_env CLIPBOARD_TEST_STORE 0 || echo "Run the app once with CLIPBOARD_TEST_STORE=0 to finish." >&2' EXIT
if ! launch_env CLIPBOARD_TEST_STORE; then exit 1; fi
sleep 3
pull_ledger "start"
if ! grep -q '^Test store: on' "$OUT_DIR/report-start.txt" 2>/dev/null; then
  echo "The app isn't using its test store, so stopping before anything touches your clippings." >&2
  exit 1
fi

run_phase() { # run_phase <label> <instruction>
  local label="$1"; shift
  echo
  echo "=== Phase: $label ==="
  echo "$1"
  pause "Press Enter to start the $N-copy sequence for '$label'… "
  for i in $(seq 1 "$N"); do
    echo "  [$label $i/$N] COPY something now (switch apps between copies: Safari URL, a Note, a Message)."
    sleep "$INTERVAL"
  done
  echo "  Sequence done."
  pull_ledger "$label"
}

run_phase "foreground" "Keep Clipboard in the FOREGROUND the whole time (split-screen or glance back)."
run_phase "backgrounded" "Press Home so Clipboard is BACKGROUNDED (do NOT swipe it away). Copy from other apps."
run_phase "forcequit" "Swipe Clipboard AWAY in the App Switcher (force-quit). Then copy from other apps. Expected: nothing saves until you reopen Clipboard."
echo
echo "=== Phase: reboot ==="
echo "Reboot the phone. Do the copies AFTER you unlock it the first time."
pause "Press Enter once you've rebooted, unlocked, and are ready… "
run_phase "reboot" "Copy from other apps now (app still force-quit from the previous phase, unless you reopened it)."

echo
echo "All phases done. Per-phase ledgers and miss rates are in: $OUT_DIR"
echo "Reminder: 'foreground' should capture everything. 'backgrounded' can only save copies through the"
echo "Shortcuts automation. 'forcequit' misses every copy until the app is opened again, and copies the app never hears aren't counted."
