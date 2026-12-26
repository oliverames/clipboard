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
- Shortcuts can read the clipboard in the background, so an automation started by Clipboard's notification saves
  copies with no taps. A notification content extension can read it when the banner is pulled down.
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
| Automation, notifications fully allowed | Settings | 2 of 2 single copies, about 2 seconds after each |
| Automation, 50 copies about 5 seconds apart | Settings | 50 of 50, each once with the right text |
| Automation, 5 copies about 2 seconds apart | Settings | 4 of 5. The first was missed, and the app recorded it |
| Automation, quiet (provisional) permission | Settings | 0 of 4. The notifications arrived but never started it |
| Pulling the banner down | Settings | 3 of 3: text, a link and a large image |
| Tapping the banner | Settings | 1 of 1. The app opens and saves the copy |
| Capture extension started by the app | Home Screen and Settings | Ran for each copy, refused each time |
| Widget timeline | Home Screen, widget in view | Often didn't run. Refused whenever it did |
| Widget Save button | Home Screen | Ran, refused |
| Live Activity button, run in the app's process | Home Screen | Ran, refused |

The Picture in Picture rounds checked the change count and whether there was text. Saving copies through
the window, the window tucked at the screen edge, the lock screen, long runs, battery use, and another app's video
taking the window's place still need testing on a phone.

## What the app does

- **On screen:** it reads each copy itself, and saves the current one whenever it becomes active.
- **Save by Itself, the default:** `CopyNotifier` posts a notification for each copy. A Shortcuts automation
  runs when it arrives, gets the clipboard and passes it to `AddClippingIntent`. Without notification permission the app
  tries its `ClipboardCapture` extension and then the widget, which the phone refuses.
- **Show a Banner:** pulling the notification down saves the copy through the `ClipboardNotification` extension. The
  automation still starts, but Add Clipping saves nothing.
- **Don't Save:** nothing is saved until the app is opened.

`UserDefaults.allowsSaving(by:)` holds these rules, and every route asks it before saving.

Provisional permission doesn't start the automation, so the app asks for full permission. The notification is
passive unless Show a Banner is chosen. Every result above came from ordinary notifications that showed a
banner: whether a passive one, or one with its banners turned off in iOS's settings, starts the automation is not
tested. The pasteboard holds one item, so when copies come close together a read only gets the newest.
The app counts the others, and any copy not read within a minute, as possibly missed and says so in Settings.

The Picture in Picture window is on the `capture-window` branch.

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
| The automation with a hidden notification | None after setup | Built, not tested. [Clip 1.3b1](https://www.patreon.com/rileyshane/posts/clip-1-3b1-true-176282946) says it works |
| Any route with the phone locked | None after setup | Not tested |
| Mac app using Universal Clipboard | None | Only copies that reach a nearby Mac on the same account |

## Setting up the automation

An app can't create an automation. On iOS 27 a shared shortcut can carry one, and MacStories
[reports](https://www.macstories.net/stories/ios-and-ipados-27-review/13/) that it arrives switched off, so the person
adds the shortcut and turns on one switch. Clipboard doesn't offer a shared shortcut yet.

## Ruled out

- **`com.apple.Pasteboard.background-access`.** Apple keeps this entitlement for itself. Xcode won't build an app
  with it, and an iPhone rejects an app signed with it by hand. Developer Mode doesn't change that.
- **A configuration profile or supervision.** The only clipboard key in Apple's device management schema,
  `requireManagedPasteboard`, restricts pasting between managed and unmanaged apps. Nothing grants a background read.
- **A notification service extension.** An earlier version of this document said one had read copies here. The Git
  history has no such extension, only the original content extension, which runs when a notification is pulled down.
  iOS starts service extensions for remote notifications, not for ones an app posts itself.
- **Silent audio.** An active audio session on its own left the change count at 0.
- **A background daemon.** iOS doesn't let an app install one.

## Surviving the app being closed

Location access keeps the app running so it can hear copies.

| What happened | Capture |
|---------------|---------|
| Another app is in front | The app keeps running and hears copies |
| iOS ended the app, for example to free memory | A significant location change can start it again in the background |
| Swiped away in the app switcher | Stops until the app is opened |
| Restarted iPhone | Nothing runs until it's unlocked once. After that a significant location change can start the app |

Apple documents the relaunch in
[`startMonitoringSignificantLocationChanges()`](https://developer.apple.com/documentation/corelocation/cllocationmanager/startmonitoringsignificantlocationchanges()).
Stopping after a swipe is an accepted limit. Region monitoring was considered as a way round it and dropped: the
evidence that it works was thin, and `CLMonitor` crashed the app at launch.
