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
| Automation with the notification hidden | Settings | 7 of 7, 1 to 3 seconds after each: text, a link and an image. Watched for a banner after 4 of them, and none showed |
| Automation, a copy its app marked as private | The test app | Saved. Shortcuts passes the text on without the mark |
| Clipboard open, a copy marked as private | Clipboard | 2 of 2 skipped |
| Pulling the banner down | Settings | 4 of 4: text, a link and a large image |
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
- **Show a Banner, the default:** `CopyNotifier` posts a notification for each copy, and pulling it down saves the copy
  through the `ClipboardNotification` extension. An automation would still start, but Add Clipping saves nothing.
- **Save by Itself, experimental:** a Shortcuts automation runs when the notification arrives, gets the clipboard and
  passes it to `AddClippingIntent`. Without notification permission the app tries its `ClipboardCapture` extension and
  then the widget, which the phone refuses.
- **Don't Save:** nothing is saved until the app is opened.

`UserDefaults.allowsSaving(by:)` holds these rules, and every route asks it before saving.

Provisional permission doesn't start the automation, so the app asks for full permission. The notification is
passive unless Show a Banner is chosen, and a passive one starts the automation without showing a banner. The runs of
50 and 5 copies used ordinary notifications, so long runs with hidden ones are still to be measured. Turning banners
off in iOS's own settings is not tested. The pasteboard holds one item, so when copies come close together a read only gets the newest.
The app counts the others as possibly missed and says so in Settings.

If a copy isn't saved, the app starts the automation again after 6, 20, 45, 120 and 300 seconds, and then counts the copy as
possibly missed. The late tries are for Shortcuts, which can stop running automations for minutes: on December 28 an iPhone
logged one that answered after 67 seconds, just as the next copy arrived, and more than three minutes with none at all.

The notification goes once its copy is saved, 10 seconds after it arrives, when the phone locks, or, if it was pulled
down, when it's closed. A banner stayed up for about 7.3 seconds in the simulator, and still has to be timed on a
phone. `LockMonitor` listens to the lock screen's `com.apple.springboard.lockstate` signal, because the public one is
about protected data, which needs a passcode and can come after the Lock Screen shows. Nothing is posted while the
phone is locked. If a copy arrives then, the automation starts once the phone is unlocked, and gets the last one. An app can
read its Lock Screen and banner style settings but not change them, so Settings explains them and links there.

The Picture in Picture window is on the `capture-window` branch.

`CaptureLedger` records each change heard, each read and each refusal, with times and change counts but never what was
copied. Settings, then Diagnostics, shows the totals. In the background a change count of 0 means iOS hid the
pasteboard. `scripts/device-capture-test.sh` runs a longer measurement.

### Why the shortcut has three actions

Shortcuts turns a link into a file by downloading its page. It does this for any action with a file parameter, whatever
types the parameter lists, and before the action runs. Up to build 23, Add Clipping took files, so each copied link was
opened and its page saved instead, which can also use up a one-time link.

- `AddClippingIntent` takes a `@UnionValue` of a link, text or formatted text, and Shortcuts passes a link on without
  opening it. An image arrives as nothing, and formatted text arrives without its formatting.
- `IsImageOrFormattedTextIntent` takes the same value and answers yes for those two, and for documents. Anything else,
  links to other apps included, is a no.
- `AddImageOrFormattedTextIntent` takes files, documents included and several at once, so it belongs inside an If that checks that answer.

All three get the result of one Get Clipboard, so a newer copy can't send a link to the action that takes files. That
action saves nothing without a recent yes, but it can't stop Shortcuts from opening a link if it's placed outside the If.
The check is a separate action because Shortcuts can ask before it lets a shortcut end with a value, and Add Clipping is
often the last action.

A copy replaced while Shortcuts reads it arrives as nothing, so every content parameter is optional. A required one made
Shortcuts stop and ask for a file, and no later copy was saved until someone answered.

A copy that holds both a web page's text and its address arrives as the address.

Opening the app doesn't paste a copy the shortcut has saved. iOS hides the change count in the background, so the app
compares when it heard the copy with when the shortcut read it. It still pastes when it's unsure, and when the pasteboard
has formatting or an image that the shortcut didn't save.

## Not tested

These are read about, not measured here.

| Route | Tap needed | Limits |
|-------|------------|--------|
| Control Center control | One per copy | Runs outside the foreground app, so probably refused |
| Clipboard's keyboard with Full Access | Switch keyboards | [Reported](https://github.com/SNMac/SYKeyboard/issues/154) to read while visible |
| Shortcuts automation when an app opens or closes | None after setup | Would catch only the latest copy, if it can read at all |
| Any route with the phone locked, and a full day of use | None after setup | [#20](https://github.com/oliverames/clipboard/issues/20) |
| Mac app using Universal Clipboard | None | Only copies that reach a nearby Mac on the same account. [#21](https://github.com/oliverames/clipboard/issues/21) |

## How we got here

In the order it was tried, all on December 26, 2026:

1. **The widget reads the pasteboard.** Builds 17 to 19 relied on this. It worked in the simulator and was refused on a
   phone.
2. **An app extension that Clipboard starts itself** (`ClipboardCapture`). Also refused. It still runs, but only when
   Save by Itself is chosen and notifications are off.
3. **Buttons in the widget and in a Live Activity.** Both ran and were refused. The widget's Save button now opens the
   app instead, and the Live Activity was dropped.
4. **A Picture in Picture window.** iOS showed the app copies while it was up. It was set aside because the window has to
   stay on screen, and is kept on the `capture-window` branch as a fallback.
5. **A notification that starts a Shortcuts automation.** The first route that saved with no taps. Quiet permission
   didn't start it, so the app asks for full permission.
6. **Swiping down on the banner,** as Clip does. It works and needs no automation, so it stays as a choice.
7. **The same automation with the notification hidden.** It works. A banner became the default on December 27, and this
   is experimental.
8. **A shortcut that ships in the app,** which saves links without opening them. Tested in the simulator only.

To try later: catching the first of several quick copies ([#16](https://github.com/oliverames/clipboard/issues/16)), and the routes under Not tested.

## Setting up the automation

The shortcut ships in the app, and Settings hands it to Shortcuts. Its notification trigger travels in the file, already
set to Clipboard, but arrives switched off, and only the person can turn it on. In the simulator:

- Add the Shortcut opens the import screen directly. Adding it and turning on its trigger takes five taps.
- Runs started by the trigger asked no permission questions. Runs started by hand ask once for each action.
- With the file action misplaced, outside its If, Shortcuts asked before loading one website but loaded an App Store link
  without asking. So the question is no safeguard. The finished shortcut loaded nothing.
- Importing it again offers to replace the old copy. Twice that removed it and its trigger stopped, but once both copies
  stayed in the library.
- When two shortcuts have the trigger, both run, and the copy is saved once.

`Shortcut/Save Copy.plist` is the source. iOS only imports signed shortcuts, so run `scripts/sign-shortcut.sh` before
archiving. It needs a Mac signed in to iCloud, and no key or password. The signed file stays out of git, and a release
build for devices fails if it's missing or older than its source. It holds the shortcut's steps, Apple's certificates and
an opaque identifier that changes with each signing.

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
