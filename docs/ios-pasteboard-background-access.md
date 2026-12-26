# Reading the clipboard in the background on iOS 27

What Clipboard can and can't read while another app is in front, measured on an iPhone Duo running
the iOS 27.4 beta on December 26, 2026. Always location access was on and Paste from Other Apps was set
to Allow.

The iOS simulator allows reads that the phone refuses, so a simulator result says nothing about capture.
Earlier versions of this document relied on the simulator and said app extensions could read in the
background. On the phone they can't.

## The short version

- Clipboard hears every copy in the background, but iOS hides what was copied. The change count reads 0 and the
  pasteboard looks empty.
- iOS shows the pasteboard to Clipboard while Clipboard is on screen and active, or while it has a Picture in
  Picture window up.
- Clipboard's own app extension, its widget, the widget's Save button and a Live Activity button were all refused.

The system log gives the reason: "Not allowing bundle ID … access to the pasteboard while it's not foreground."

## What was measured

| Route | In front | Result |
|-------|----------|--------|
| App active | Clipboard | Saved every test copy, including a 5.5 MB image |
| App opened after a copy | Clipboard | Saves the latest copy. Earlier ones are gone, because the pasteboard holds one item |
| Picture in Picture window | Home Screen | The app saw the new copy |
| Picture in Picture window | Settings | The app saw the new copy |
| The same build, window not showing | Home Screen and Settings | 4 copies, none visible |
| Capture extension started by the app | Home Screen and Settings | Ran for each copy, refused each time |
| Widget timeline | Home Screen, widget in view | Often didn't run. Refused whenever it did |
| Widget Save button | Home Screen | Ran, refused |
| Live Activity button, run in the app's process | Home Screen | Ran, refused |

The Picture in Picture rounds checked the change count and whether there was text. Saving copies through
the window, the window tucked at the screen edge, the lock screen, long runs, battery use, and another app's video
taking the window's place still need testing on a phone.

## What the app does

- **On screen:** it reads each copy itself, and saves the current one whenever it becomes active.
- **Capture window on:** `CaptureWindow` starts a small Picture in Picture window when the app is opened. It shows
  one still picture and plays no sound. While it's up, the app reads each copy itself. iOS only
  lets the window start while the app is active, so if it's closed it returns the next time the app is opened.
- **Capture window off:** the app still starts its `ClipboardCapture` extension for each copy, then asks the widget.
  Both are refused on the phone. They're kept in case an iOS update changes that, and they cost little.

`CaptureLedger` records each change heard, each read and each refusal, with times and change counts but never what was
copied. Settings, then Diagnostics, shows the totals. In the background a change count of 0 means iOS hid the
pasteboard. `scripts/device-capture-test.sh` runs a longer measurement.

## Not tested

These are read about, not measured here.

| Route | Tap needed | Limits |
|-------|------------|--------|
| Control Center control | One per copy | Runs outside the foreground app, so probably refused |
| Clipboard's keyboard with Full Access | Switch keyboards | [Reported](https://github.com/SNMac/SYKeyboard/issues/154) to read while visible |
| Shortcuts automation when an app opens or closes | None after setup | Would catch only the latest copy, if it can read at all |
| Notification per copy with a Shortcuts trigger | None after setup | Posts a notification for every copy |
| Mac app using Universal Clipboard | None | Only copies that reach a nearby Mac on the same account |

## Ruled out

- **`com.apple.Pasteboard.background-access`.** Apple keeps this entitlement for itself. Xcode won't build an app
  with it, and an iPhone rejects an app signed with it by hand. Developer Mode doesn't change that.
- **A configuration profile or supervision.** The only clipboard key in Apple's device management schema,
  `requireManagedPasteboard`, restricts pasting between managed and unmanaged apps. Nothing grants a background read.
- **Silent audio.** An active audio session on its own left the change count at 0.
- **A background daemon.** iOS doesn't let an app install one.

## Surviving the app being closed

Location access keeps the app running so it can hear copies.

| What happened | Capture |
|---------------|---------|
| Another app is in front | The app keeps running and hears copies |
| iOS ended the app, for example to free memory | A significant location change can start it again in the background. The capture window doesn't return until the app is opened |
| Swiped away in the app switcher | Stops until the app is opened |
| Restarted iPhone | Nothing runs until it's unlocked once. After that a significant location change can start the app |

Apple documents the relaunch in
[`startMonitoringSignificantLocationChanges()`](https://developer.apple.com/documentation/corelocation/cllocationmanager/startmonitoringsignificantlocationchanges()).
Stopping after a swipe is an accepted limit. Region monitoring was considered as a way round it and dropped: the
evidence that it works was thin, and `CLMonitor` crashed the app at launch.
