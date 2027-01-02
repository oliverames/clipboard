#!/bin/zsh
# Makes one kind of copy in a simulator, to test what Save by Itself does with it.
# Usage: scripts/copy-tester.sh <simulator UDID> <kind> [address of a link]
# Kinds: text link image pdf rtf htmlonly htmltext vcard ics custom empty emptytext lazytext5 lazytext20 lazynever lazyimagenever
# The lazy ones promise content that comes late or never, as a copy from another device can.
set -e
device=$1 kind=$2
source=${0:A:h}/copy-tester
app=$(mktemp -d)/CopyTester.app
mkdir "$app"
cp "$source/Info.plist" "$app"
xcrun -sdk iphonesimulator swiftc -suppress-warnings -target arm64-apple-ios27.0-simulator -o "$app/CopyTester" "$source/main.swift"
codesign -s - "$app"
xcrun simctl install "$device" "$app"
xcrun simctl launch --terminate-running-process "$device" com.oliverames.copytester -kind "$kind" ${3:+-url} ${3:+"$3"}
