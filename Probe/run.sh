#!/bin/bash
# Temporary. Drives Clipboard and a probe keyboard with real gestures in simulators.
set -uo pipefail
cd "$(dirname "$0")/.."; mkdir -p out
brew list xcodegen >/dev/null 2>&1 || brew install -q xcodegen
(cd Probe && xcodegen generate -q) || exit 1
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
xcrun simctl list devicetypes | grep -i "duo\|18 Pro\|iPad Pro"; xcrun simctl list runtimes
pick() { xcrun simctl list devices available --json | jq -r --arg n "$1" '[.devices|to_entries[]|select(.key|contains("iOS"))|.key as $k|.value[]|select(.name|test($n))|{k:$k,udid,name}]|sort_by(.k)|last|.udid // empty'; }
phone=$(pick '^iPhone [0-9]+ Pro$'); pad=$(pick '^iPad Pro'); duo=$(pick 'Duo')
echo "phone=$phone pad=$pad duo=$duo"
sign=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=)
xcodebuild build -quiet -project Clipboard.xcodeproj -scheme Clipboard -destination "id=$phone" -derivedDataPath dd "${sign[@]}" || exit 1
xcodebuild build-for-testing -quiet -project Probe/DragProbe.xcodeproj -scheme DragProbe -destination "id=$phone" -derivedDataPath ddp || exit 1
app=$(find dd/Build/Products -maxdepth 2 -name Clipboard.app | head -1)
xctestrun=$(ls ddp/Build/Products/*.xctestrun | head -1)
run() { # name udid only...
  local n=$1 u=$2; shift 2
  for try in 1 2; do rm -rf "out/$n.xcresult"
  xcodebuild test-without-building -xctestrun "$xctestrun" -destination "id=$u" -resultBundlePath "out/$n.xcresult" -collect-test-diagnostics never "$@" > "out/$n.log" 2>&1
  grep -q "Test Case" "out/$n.log" && break; done # The runner sometimes stalls before it starts.
  grep "PROBE|" "out/$n.log" | sed "s/^/$n /"; grep -E "error:|Test Case.*failed" "out/$n.log" | head -20
  xcrun xcresulttool export attachments --path "out/$n.xcresult" --output-path "out/$n-shots" >/dev/null 2>&1; rm -rf "out/$n.xcresult"
}
for d in phone pad duo; do
  u=${!d}; [ -n "$u" ] || { echo "no $d"; continue; }
  case " ${PROBE_DEVICES:-phone pad duo} " in *" $d "*) ;; *) continue;; esac
  xcrun simctl boot "$u"; xcrun simctl bootstatus "$u" >/dev/null; xcrun simctl install "$u" "$app"
  if [ -z "${PROBE_KEYBOARD:-}" ]; then run "$d" "$u" -only-testing:DragProbeUITests/ProbeTests; else
    xcrun simctl install "$u" ddp/Build/Products/*-iphonesimulator/DragProbe.app
    xcrun simctl spawn "$u" defaults write -g AppleKeyboards -array "com.oliverames.dragprobe.keyboard" "en_US@sw=QWERTY;hw=Automatic"
    xcrun simctl shutdown "$u"; xcrun simctl boot "$u"; xcrun simctl bootstatus "$u" >/dev/null
    run "$d-kb-noaccess" "$u" -only-testing:DragProbeUITests/KeyboardTests
    db=~/Library/Developer/CoreSimulator/Devices/$u/data/Library/TCC/TCC.db
    for c in com.oliverames.dragprobe.keyboard com.oliverames.dragprobe; do sqlite3 "$db" "INSERT OR REPLACE INTO access(service,client,client_type,auth_value,auth_reason,auth_version,flags,last_modified) VALUES('kTCCServiceKeyboardNetwork','$c',0,2,2,1,0,strftime('%s','now'))"; done
    xcrun simctl shutdown "$u"; xcrun simctl boot "$u"; xcrun simctl bootstatus "$u" >/dev/null
    run "$d-kb-access" "$u" -only-testing:DragProbeUITests/KeyboardTests
  fi
  xcrun simctl shutdown "$u"
done
