<p align="center">
  <img src="Images/icon.png" width="128" height="128" alt="Clipboard app icon">
</p>

<h1 align="center">Clipboard</h1>

<p align="center">
  <strong>A clipboard history for iOS that can also save what you copy in other apps.</strong>
</p>

<p align="center">
  <code>iOS 27.2+</code> &bull;
  <code>History stays on device</code> &bull;
  <code>39 Copy As formats</code>
</p>

<p align="center">
  <a href="UNLICENSE">
    <img src="https://img.shields.io/badge/license-Unlicense-f5a542?style=flat-square" alt="License: Unlicense">
  </a>
  <a href="https://www.buymeacoffee.com/oliverames">
    <img src="https://img.shields.io/badge/Buy_Me_a_Coffee-support-f5a542?style=flat-square&logo=buy-me-a-coffee&logoColor=white" alt="Buy Me a Coffee">
  </a>
</p>

---

Clipboard keeps a searchable history of what you copy: text, rich text, images, links, code, and documents. Open it and it saves your latest copy, or set up its Shortcuts automation to save copies you make in other apps. The history lives on your iPhone. On an open iPhone Duo it sits beside the clipping you're reading, with a sidebar for collections and categories.

## Why this exists

The iOS clipboard holds one item. Each new copy replaces the last, and iOS offers no public way for an app to keep a history in the background. Most clipboard managers work around this by asking you to open them first, so they miss the copies you made in the moment.

Clipboard is built on [Clip](https://github.com/rileytestut/Clip), Riley Testut's clipboard manager. Clip relies on undocumented system interfaces, so it can't pass App Review and it was never distributed through the App Store. The same goes for this app, and [Private interfaces and workarounds](#private-interfaces-and-workarounds) lists every one it uses. This repository is my version, built for my own iPhone, with the features I use every day: favorites and pins, lists, search, code detection, transforms, and Shortcuts.

## Features

### Capture
- Saves text, rich text, images, links, code, contacts, calendar events, documents and media files, and keeps formats it doesn't recognize so they can be pasted again. Several things copied together stay one clipping. Empty text isn't saved. See [How capture works](#how-capture-works) for when it can.
- Detects code snippets and colors so you can filter for them.
- **Share sheet and drag and drop.** Share a link, text, images or documents to Clipboard from another app, and pick a list for them. Beside another app, drag clippings in and out. Touch and hold a clipping in the history, on its detail screen or in the Paste Stack, then move your finger.
- Shows link previews with the page's photo and its sharpest icon, or the App Store icon for a site's app. Previews are cached on disk, so they're only fetched once.

### Browse
- **List or grid.** Read the history as a list, or as a grid of cards that preview text, links, and images.
- **Detail.** Open a clipping to see all of it, with selectable text, colored code, Live Text in images, and its size, category, and lists. A color shows in hex, RGB, HSL and SwiftUI. Formats lists everything a copy came with, and copies one alone. Documents and sets of images open in Quick Look.
- **Context menus and swipes.** Touch and hold a clipping to copy, transform, share, favorite, pin, or file it. Swipe to copy, pin, favorite, or trash.

### Organize
- **Favorites and pins.** Mark clippings as favorites to find them in one place. Pinned clippings stay at the top of the history.
- **Smart categories.** Apple's on-device model sorts clippings by what they're about: contacts, places, dates and plans, orders, money, travel, food, reading, messages, notes, and passcodes. Touch and hold a clipping to correct it. Without Apple Intelligence, only phone numbers, addresses, email addresses, and sign-in codes are sorted.
- **Lists.** Group related clippings into named lists, each with its own symbol and color. A smart list fills itself with clippings that match its type, category, age and text. On an iPad or an open iPhone Duo, drag clippings onto a list in the sidebar.
- **Keyboard shortcuts.** With a keyboard on an iPad, the arrow keys move through the history, ⌘C copies the selected clipping, ⌘1 to ⌘9 copy one of the first nine, and ⌘⌫ moves it to the Trash. ⌘F searches, ⌘N writes a new clipping, and ⌘, opens Settings.
- **Locked lists.** Lock a list, and only Face ID, Touch ID or your passcode opens it, until you leave the app. Until then its clippings are out of the history, search, other lists, the Trash, the keyboard, the widget, Spotlight and Shortcuts. The lock keeps them out of sight. It doesn't encrypt them separately from the rest of the history.
- **Titles, notes and edits.** Give a clipping a title or a note, change its text, or write a new one.
- **Select.** Choose several clippings to merge, add to a list, move to the Trash, or line up in the Paste Stack. Each shows its number, because the order you choose them in is the order they're used in.
- **Filters.** Chips above the history show only text, rich text, images, links, code, colors, or documents.
- **Search.** Fuzzy search matches words even when you skip letters, ignoring case and accents. Type the start of Links, Food or Last Week to narrow the search to that. It also looks through titles, notes, and the words in images. An optional setting lets Spotlight find clippings from the Home Screen.
- **Trash.** Deleted clippings move to Trash. Restore them, or empty Trash when you're done.
- **Older clippings.** The history keeps up to 500 clippings. Ones past your limit stay in Older Clippings for up to 30 days, or until they take more than 200 MB, and you can restore them.

### Use
- **Shelf.** Turn on Use as a Shelf for a list, and it holds things for a while. Clippings leave it once you drag them into another app or share them, one at a time or all together, and stay in the history.
- **Paste Stack.** Line up clippings, or turn on Collect Copies in Order and copy a few things. The keyboard then pastes them one after another, and stays up until the last one. Show All lists what's left, to reorder it, take something out or drag a clipping into another app.
- **Placeholders.** Write `{{date}}`, `{{time}}`, `{{uuid}}` or `{{clipboard}}` in a clipping, and Fill In Placeholders replaces them.
- **Writing tools.** With Apple Intelligence on, Copy As can also summarize, proofread, or turn text into bullet points on the device. You see the result before you copy it.
- **Live Activity.** The Paste Stack shows what's next and how many are left in the Dynamic Island. The Lock Screen shows the kind of clipping, not what's in it. It needs Always location access, which keeps Clipboard running.
- **My Filters.** Save several changes under one name, such as a find and replace followed by a trim, or write your own in JavaScript, and use them from Copy As and the keyboard.
- **Plain text.** An optional setting leaves the formatting behind whenever you copy a clipping, and Copy As can still bring it along.
- **Copy As.** Copy a clipping after a transform, with a preview of each result: UPPERCASE, lowercase, Title Case, camelCase, snake_case, kebab-case, Pretty JSON, Minified JSON, URL Encode, URL Decode, Base64 Encode, Base64 Decode, Escape for JSON, Strip Markdown, Markdown Quote, Rich Text and HTML from Markdown, Smart Punctuation, Single Line, Trim Whitespace, Sort Lines, Remove Duplicate Lines, SHA-256, and, where they apply, Plain Text, Markdown from formatted text, Markdown Link, Clean Link, the links, email addresses or phone numbers alone, a decoded JWT, the text of HTML, dates to and from Unix time, and a color in four notations. An image has Copy Text from Image.
- **Keyboard.** A keyboard extension shows your recent, pinned and favorite clippings and your lists. Tap text to type it into any app without changing the clipboard, or touch and hold it for Insert As. To search, type a word with another keyboard, switch to this one, and tap the word. Tap an image, or a clipping's copy button, to copy it.
- **Shortcuts.** Save Clipboard saves the current clipboard. Get Latest Clipping returns the newest text clipping, Find Clippings searches the history, your favorites, pins or one list, and Get Next from Paste Stack takes the next one. Those three are off until you turn on Allow Shortcuts Access, and they require an unlocked device. Apply Filter changes any text with one of the Copy As changes or My Filters.
- **Pause.** Stop saving for 10 minutes or until you resume, from the app or the widget. The widget can also move the latest clipping to the Trash. An optional setting, also offered during setup, skips text that looks like a password or a code. It's a guess: it catches most random passwords and codes, but not passwords made of plain words.
- **Control Center.** One control pauses saving for 10 minutes without opening the app. Another opens Clipboard and saves the current copy. Both also work on the Lock Screen and the Action button.
- **Export and import.** Save the history, lists and My Filters to a file, or send one list to someone else who has Clipboard. Importing adds what's missing and replaces nothing. Locked lists and sign-in codes are never in the file, and the file isn't encrypted.
- **Repeated copies.** Copy text or a link that's already in the history, and it moves to the top with its title, note, pin and lists, instead of appearing twice. You can turn this off.
- **Clean links.** An optional setting takes trackers such as `utm_source` and `fbclid` out of a copied link before it's saved.
- **Sign-in codes.** An optional setting keeps a code for 5 minutes, or until you copy it from Clipboard, and then deletes it without putting it in the Trash. Clear Last 15 Minutes, in Settings under History, deletes what you just copied.
- **Settings.** Choose how many clippings to keep, choose how copies from other apps are saved, turn link previews on or off, and reopen the setup guide.

## How capture works

iOS hides the clipboard from an app in the background, so what Clipboard can save depends on what's on screen.

- **Clipboard is open.** It saves each copy as you make it. Opening it also saves whatever is on the clipboard at that moment, but only that one copy.
- **Closed, with Show a Banner chosen.** This is the default. Clipboard posts a notification for each copy, and it appears as a banner. Swipe down on it to save the copy, or tap it to open Clipboard. Shortcuts that use Add Clipping save nothing.
- **Closed, with Save by Itself chosen.** This is experimental. An automation in Shortcuts starts when the notification arrives, and passes the clipboard to Clipboard. The shortcut comes with the app, and it saves links without opening them. A shortcut you made before build 24 saves links and text but no images, so replace it. On a phone it saved 50 of 50 copies made about 5 seconds apart, but 4 of 5 made 2 seconds apart, so leave about 5 seconds between copies. If a copy isn't saved, Clipboard starts the shortcut again up to five times in the next five minutes. A copy that reaches your iPhone while it's locked waits until you unlock it. The notification stayed out of sight in a short test: 7 of 7 copies were saved, and no banner showed.
- **Closed, with Don't Save chosen.** Nothing is saved until you open Clipboard.

Both need notifications to stay on. The notification never says what you copied and makes no sound. It's removed once the copy is saved, about 10 seconds after it arrives, or when your iPhone locks, and none is posted while it's locked. iOS doesn't let an app keep its notifications off the Lock Screen altogether, so Clipboard's settings point to the switch that does. If a copy may have been missed, only the app says so.

Clipboard only saves in the way you chose, and an update keeps your choice.

Always location access keeps Clipboard running so it notices copies. Your location is never saved. Swiping Clipboard away in the app switcher stops it until you open it again. Copies you make from within Clipboard are ignored.

The app extension and the widget were both refused on a phone, although the iOS simulator allows them. The measurements, and the routes that were ruled out, are in [docs/ios-pasteboard-background-access.md](docs/ios-pasteboard-background-access.md).

## Private interfaces and workarounds

iOS has no public way to keep a clipboard history in the background. This is how Clipboard does it, and why it couldn't be in the App Store. The app says the same in Settings, then How Clipboard Works, and links to it during setup.

### Private interfaces

App Review's rules allow only public interfaces ([guideline 2.5.1](https://developer.apple.com/app-store/review/guidelines/#software-requirements)). These aren't public, and any iOS update can change or remove them.

| Interface | What it's for | Without it | Code |
|-----------|---------------|------------|------|
| `PBServerConnection` and the `com.apple.pasteboard.changed` notification | Hearing that something was copied while another app is in front. It says that there was a copy, not what it was | No copy is noticed in the background | [PasteboardMonitor.swift](Clipboard/Pasteboard/PasteboardMonitor.swift) |
| `PBServerConnection` and `PBItem` | Reading a copy, in every format it has, while Clipboard is on screen | `UIPasteboard`, the public way, reads it | [PasteboardDaemonReader.m](Clipboard/Pasteboard/PasteboardDaemonReader.m) |
| `com.apple.springboard.lockstate` | Knowing that the iPhone locked, to take the notification off the Lock Screen, and that it unlocked, to save a copy that arrived meanwhile | The public signal is used, which needs a passcode and can come later | [LockMonitor.swift](Clipboard/Pasteboard/LockMonitor.swift) |
| `NSExtension`'s host methods | Starting Clipboard's own extension to read a copy. It's only tried with Save by Itself chosen and notifications off, and iPhones have refused the read so far | The widget is asked to try instead | [CaptureExtensionClient.m](Clipboard/Pasteboard/CaptureExtensionClient.m) |
| `UIApplication.sharedApplication` from the keyboard | Opening Clipboard from its keyboard, which extensions aren't allowed to do | Open the app from the Home Screen | [Keyboard.swift](ClipboardKit/SwiftUI/Keyboard.swift) |
| `JSContextGroupSetExecutionTimeLimit` | Stopping a script in My Filters that never ends | Scripts don't run | [FilterScript.swift](ClipboardKit/Logic/FilterScript.swift) |

The app looks these up by name while it runs, and the first is assembled from pieces, as in Clip. They're all named here so nobody has to find them in the code.

### Public features, used differently

- **Location.** Always access and the `location` background mode keep the app running. It asks for updates only for that, and drops them. Apple allows background modes only for what they're meant for ([guideline 2.5.4](https://developer.apple.com/app-store/review/guidelines/#software-requirements)), so this alone would fail App Review.
- **Notifications and Shortcuts.** iOS shows a copy to a notification that's pulled down and to a Shortcuts automation, but not to a closed app. Clipboard's notification is there to start one or the other. Both use public interfaces.
- **The widget.** It tries to read the clipboard whenever it runs, and Clipboard reloads it for that when its own extension fails. iPhones have refused that read too.

### What it doesn't do

Clipboard needs no jailbreak and doesn't get around iOS's protections. It asks for the same paste, location and notification permissions as any app, and it can't read a copy that iOS hides from it.

## Setup

Install Clipboard on your iPhone (see [Building from source](#building-from-source)), then open it and follow the onboarding steps:

The guide starts by saying what the app does behind the scenes, then:

1. **Allow paste access.** Go to Settings, then Privacy & Security, then Paste from Other Apps, then Clipboard, and choose Allow. The option appears after Clipboard reads the clipboard once.
2. **Keep Clipboard running.** Go to Settings, then Clipboard, then Location, and choose Always.
3. **Optional: save copies from other apps.** Allow notifications, then swipe down on the banner that follows each copy. For the experimental way, open Background Saving in Clipboard's settings, choose Save by Itself, then Set Up the Shortcut. Add the shortcut from there, and turn on its automation in Shortcuts, which iOS doesn't let an app do. iOS only starts the automation when notifications are fully allowed. The automation can't tell when an app marks a copy as private, so pause saving before you copy a password.
4. **Optional: Shortcuts access.** In Clipboard's settings, open Spotlight & Shortcuts and turn on Allow Shortcuts Access.

### Adding the widget

The widget is optional. The small size shows your newest clipping, the medium four as tiles, and the large five or six, with the newest as a card. Images and links show a picture where there's room. Tap one in the medium or large size, and Clipboard opens and copies it. To show your favorites, your pinned clippings or a list instead of the newest ones, touch and hold the widget and choose **Edit Widget**. Save opens Clipboard too, which saves what you last copied, because iOS refuses the widget's own read on a phone. Long-press a home screen, tap **Edit**, then **Add Widget**, and pick **Clipboard**.

## Privacy

- Clipboard history stays on your device, in an App Group container shared by the app and its extensions.
- Clipboard has no accounts and no analytics. Sync with iCloud, not in TestFlight builds yet, is off until you turn it on, and uses your private iCloud storage. It sends crash, freeze and error reports to Sentry, which never include what you copied, item titles, links or file names, and you can turn them off in Settings. [PRIVACY.md](PRIVACY.md) lists what a report contains.
- Location access only keeps Clipboard running in the background. Your location is never saved or sent anywhere.
- Smart categories use Apple's on-device model, so nothing you copy leaves your iPhone to be sorted. You can turn them off in Settings. The words in images are read on your iPhone too.
- Link previews contact the page you copied. For App Store icons, Clipboard searches Apple's iTunes Search API for the site's brand name, such as "github", and downloads the icon. Turn off link previews in Settings to stop these requests.

## Building from source

**Requirements**

- Xcode 27.2 or later
- An iPhone running iOS 27.2 or later
- An Apple developer team for code signing

**Steps**

```bash
git clone --recurse-submodules https://github.com/oliverames/clipboard.git
cd clipboard
open Clipboard.xcodeproj
```

Then, in Xcode:

1. Set your development team for the Clipboard, ClipboardCapture, ClipboardNotification, ClipboardKeyboard, ClipboardReader, ClipboardShare, and ClipboardKit targets.
2. Replace the bundle identifier prefix `com.oliverames.clipboard` with one you own. Replace `group.com.oliverames.clipboard` in the `.entitlements` files and `Info.plist` files to match. All targets must share the same App Group.
3. Run the Clipboard scheme on a physical iPhone.

### Crash reporting

The app reports crashes, freezes and non-fatal errors to the `clipboard` Sentry project through `sentry-cocoa`, pinned to 9.31.0 in the Xcode project. The widget and keyboard extensions don't load it, and it doesn't change how the clipboard is monitored. Reports carry no clipboard contents, item titles, links, file names or IP address, and system exception messages are dropped unless they match a known technical format. People can turn reporting off with Share Crash Reports in Settings.

The DSN stays out of Git. `python3 scripts/configure-diagnostics.py` writes it from 1Password (`op://Development/Clipboard Sentry DSN/credential`) into the ignored `Config/Diagnostics.local.xcconfig` without printing it. Run it before archiving a TestFlight build, then check the archive with `--verify-app PATH.app`; `--remove` deletes the local file. A build without the file, including a fork, has reporting off.

Debug builds report only when launched with `-ClipboardCrashReports YES` or `-ClipboardSentryTest message` (also `error`, `exception`, `crash` or `hang`). The test argument sends a fixed check whose breadcrumb and exception carry made-up clipboard text, a link, a file path and coordinates, so the received event shows whether scrubbing worked.

## Architecture

| Target | Role |
|--------|------|
| `Clipboard` | The app: history, clipping detail, settings, onboarding, Shortcuts intents, and pasteboard monitoring |
| `ClipboardKeyboard` | Keyboard extension that lists recent clippings |
| `ClipboardCapture` | Extension the app starts for a copy it can't read itself. iOS refuses its read on a phone; it's kept in case that changes |
| `ClipboardNotification` | Notification extension that saves the current copy when its notification is pulled down |
| `ClipboardReader` | Widget that lists the latest clippings, and opens the app to copy one or save the current copy |
| `ClipboardShare` | Share extension that saves what another app shares |
| `ClipboardKit` | Shared framework: the Core Data model, code detection, fuzzy search, transforms, link previews, and SwiftUI keyboard views |
| `Dependencies/Roxas` | Utility framework, included as a Git submodule from [oliverames/Roxas](https://github.com/oliverames/Roxas/tree/clipboard-ios16), a fork of Riley Testut's Roxas with the iOS deployment target raised to 16.0 for current Xcode |

The Core Data model has three entities. `PasteboardItem` holds each clipping, with its kind and its favorite, pin, trash, and expiry state. `PasteboardItemRepresentation` holds each format of each item a clipping was copied in. `ClippingList` groups clippings into named lists.

## Status

Everything listed under Features is implemented. Capture while Clipboard is open works on a phone. Saving copies from other apps, through a notification and a Shortcuts automation, also works on a phone. In a short test the notification stayed out of sight. Saving while the phone is locked, and a full day of use, still have to be tested. Settings, then Diagnostics, counts how many copies were saved, skipped and missed, and can copy, share or clear the logs. They never hold what you copied.

**iCloud sync** is only in builds made with Xcode for now, until it has been tested against iCloud. It uses `CKSyncEngine`, because Core Data's own sync would send the whole store, and sign-in codes and locked lists have to stay on the device. A copy that Universal Clipboard and iCloud both bring is kept once. The device a copy was made on decides how long iCloud keeps it: once it's past that device's history limit for 30 days, it goes everywhere.

## Credits and license

Clipboard is based on [Clip](https://github.com/rileytestut/Clip) by Riley Testut. Both projects are released under [The Unlicense](UNLICENSE), which places the work in the public domain.

---

<p align="center">
  <a href="https://www.buymeacoffee.com/oliverames">
    <img src="https://img.shields.io/badge/Buy_Me_a_Coffee-support-f5a542?style=for-the-badge&logo=buy-me-a-coffee&logoColor=white" alt="Buy Me a Coffee">
  </a>
</p>

<p align="center">
  <sub>
    Built by <a href="https://ames.consulting">Oliver Ames</a> in Vermont
    &bull; <a href="https://github.com/oliverames">GitHub</a>
    &bull; <a href="https://linkedin.com/in/oliverames">LinkedIn</a>
    &bull; <a href="https://bsky.app/profile/oliverames.bsky.social">Bluesky</a>
  </sub>
</p>
