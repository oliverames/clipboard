# Worklog

## 2026-12-27 - what Paste and Pastebot have

- Model 5 went in before any TestFlight build had it, so its fields for titles and list colors could still be added in place.
  Once a build ships it, the next field needs Model 6.
- The Paste Stack lives in the shared defaults, behind a file lock, because the app, the keyboard and Shortcuts can all
  take from it at the same moment.
- Decision by Oliver: Pastebot and Paste are there for ideas, not to copy. The app keeps its own look, closer to Pastebot's
  dense rows than to Paste's tall cards with colored headers.
- A copy can hold any format. One the app knows decides what it shows, and up to 12 others of at most 1 MB each are kept
  so the app they came from gets them back. The PDF or picture many apps add to every copy is left out.
- A keyboard can't have a search field, so it searches for the word before the cursor, and takes that word out when a
  clipping goes in.
- Code is colored by one set of rules for every language instead of a library. It doesn't parse, so it can be wrong about
  unusual syntax.
- What the share sheet sends doesn't pass through the clipboard, so none of the limits on background reading apply to it.

## 2026-12-27 - open issues

- The miss rate counted capture events, not copies, so retries and copies skipped on purpose changed it. Each copy now
  has one outcome, and iOS giving a background copy no number no longer matters.
- Skipping a copy made during a pause relied on a flag that could outlive the pause. It now follows from the pause's dates
  and the last time the app looked at the clipboard or heard a copy. A suspended app hears nothing, so unless it heard one
  after the pause it asks.
- A widget can't write to the clipboard, so tapping a clipping opens the app, which saves the current copy before replacing it.
- Removing old notifications at launch waited for iOS on the main thread, and in the simulator that kept the store from
  loading. `CopyNotifier` now does it on its own queue.
- The secret detector was measured with 3,400 made-up secrets and 107 ordinary texts. Caught went from 58% to 69%, and
  ordinary text skipped by mistake from 18 to 1. Passphrases of plain words, all-lowercase words with digits, and hex keys
  still get through, because ordinary text looks the same. It stays off unless turned on, and setup now offers it.
- Launching with `CLIPBOARD_TEST_STORE=1` gives the app a separate store, ledger and settings until it's launched with `0`.
  `scripts/device-capture-test.sh` uses it, so a phone test no longer touches real clippings.

## 2026-12-26 - a banner by default, gone within seconds

- Decision by Oliver: Show a Banner is the default and Save by Itself is experimental. A stored choice stays, and
  anyone who never chose gets the banner. The method is now stored at first launch, so a later default can't change it.
- The notification leaves Notification Center by itself, and leaves when the phone locks. Rules and signals are in
  `docs/ios-pasteboard-background-access.md`.
- Checked in the simulator by running the app's own copy handler from the debugger: an ignored banner left nothing behind,
  one held open for 19 seconds stayed until it was closed, a swipe saved its copy, and the Lock Screen was empty after a
  copy just before locking and one while locked. The phone still has to confirm all of it (#20).

## 2026-12-26 - build 21 crash while reading HTML

- Build 21 crashed three times on a phone within a minute of opening. It isn't build 20's crash: that one didn't come back.
- `NSAttributedString` reads HTML with WebKit and runs the main run loop until it's done. A history row and the Copy As
  menu both asked for a web copy's text, a finished thumbnail or a merge ran in the middle, and the list updated inside
  its own update, which UIKit answers by ending the app.
- `HTMLReader` now reads the text and basic styling from the bytes, everywhere. It doesn't use WebKit or the run loop, so
  it's also safe on the background contexts that compare copies. Colors, images and page fonts aren't kept in previews or
  in what the share sheet gets. Copying a clipping still gives back the original HTML.

## 2026-12-26 - build 20 crash while merging changes

- Build 20 crashed several times on a phone, once 0.4 seconds after opening. Core Data's undo manager reads a null
  snapshot when it hears about a change to a clipping that is already gone from the store. Disabling undo registration
  doesn't prevent it.
- The view context no longer has an undo manager. `DatabaseManager.saveViewContext()` records what the person changed,
  so Undo and Redo still work after a merge. Clearing the undo manager only during merges also stopped the crash, but it
  threw away the person's Undo each time.
- The place in the history was saved only after a merge, so a crash repeated at the next launch. It is now saved first,
  and a launch starts from the store as loaded instead of replaying old history. Clippings are in the store either way.
- Two refreshes at once merged the same history twice. The second now waits for the first.

## 2026-12-26 - background capture, columns and categories

- On a phone, iOS refuses the capture extension and the widget while another app is in front, so neither saves
  background copies. An earlier entry said the extension worked; that was only true in the simulator.
- With a Picture in Picture window up, iOS showed the app two copies made in the background. That code is on the
  `capture-window` branch as a fallback. Results are in `docs/ios-pasteboard-background-access.md`.
- `CopyNotifier` posts a notification for each copy, for a Shortcuts automation to save with the new Add Clipping
  action. On a phone it saved 50 of 50 copies about 5 seconds apart and 4 of 5 about 2 seconds apart. It needs full
  notification permission: with the quiet kind it saved 0 of 4.
- Pulling the banner down saves the copy too, as in Clip: 3 of 3. The extension crashed until it linked
  UserNotificationsUI. It now has its own development profile, and saved a swiped copy under its own identifier.
- Decisions by Oliver: the automation is the main route and should show nothing. With the app open, copies are saved
  directly with no notification. The banner stays as an option. Notifications stay on, and the app says why it needs
  them. Only the chosen method may save, and an update never changes the choice (`BackgroundSavingMethod`).
- The notification is passive when banners are off. On a phone, hidden, it saved 7 of 7 copies, and no banner showed.
  The order in which the routes were tried is in `docs/ios-pasteboard-background-access.md`.
- A copy marked as private is skipped with the app open. Shortcuts drops the mark, so the automation saves it, and
  Settings says so.
- The review before release found that pins could be purged, a removed clipping could come back, private marks were
  lost, and a failed save could be reported as saved. All fixed in c9943d3.
- On a cold launch the history could show No Clippings Yet although the store was full, because it fetched before the
  store was ready. Fixed in b882f8b and checked on a phone.
- Roxas builds its UserDefaults accessors when it loads, which is too late in a test bundle. The settings are now
  ordinary properties under the same names. Roxas is archived, so it wasn't changed.
- iOS ended the app once (0x8BADF00D) after it went to the background with Settings open. The side margin could feed
  back into itself during layout, and that is fixed, but the crash didn't happen again on the old build either, so
  the cause isn't proven.
- With Settings open, two spells in the background didn't end the app. The cause of the crash stays open in #13.
- TestFlight build 20 went out from f76283b. Next: the phone checks in #20. Other follow-ups are #13 to #19, #21, #23 and #24.
- App Store Connect rejects `FALSEPREDICATE` as an activation rule, though it builds and runs. ClipboardCapture now uses a
  dictionary that supports nothing, and it still stays out of the share sheet.
- The history and Settings say whether background saving is on, paused, off or not set up.
- Added a pause, a widget button that trashes the latest clipping, and skipping of private copies.
- Link previews find sharper icons and show page photos. Trashing a clipping offers Undo and selects the next one.
- The widget's Save button now opens the app, because iOS refused the widget's own read.
- A copy made while Clipboard is on screen but covered, as by the screenshot editor, is saved when it's active
  again. Not yet tested on a phone.
- Images without readable words are no longer given a category.
- With room for it, as on an open iPhone Duo, the app shows a sidebar, the history and one clipping. Folding the
  device keeps the open clipping, collection and filters.
- Clippings are sorted into smart categories on the device, only while the app is on screen.
- Text such as "Note: call Sam" was being saved as a link, because iOS turns it into a URL. Fixed for new copies.
- Clippings no longer record a location, and the map is gone. Coordinates saved by earlier builds are
  erased the first time the store loads.

## 2026-10-29 - device crash audit and detail verification

- Reviewed the retained build-15 Auto Layout abort from the phone crash audit in
  [issue #7](https://github.com/oliverames/clipboard/issues/7). Commit
  `21d3460` had already removed the invalid width constraint between labels in
  different stacks and replaced the old metadata implementation.
- Built current source `3354cc9` into a separate development fixture and exercised
  the unchanged detail controller on a physical iPhone with five synthetic cases:
  text, link, image, code and a long list-name metadata value. Every fresh launch
  reached and rendered the detail and metadata cards. Reports matched each case's
  launch PID and timestamp; screenshots were visually reviewed.
- The fixture used an in-memory database, separate bundle identity, no App Group
  or iCloud entitlements, no embedded extensions, and disabled capture, telemetry
  startup and link previews. Only synthetic records were used. The fixture was
  removed afterward and its absence verified. The historical crash issue is closed;
  no production code change was needed. This was detail-construction verification,
  not a full copy, share or monitoring regression run.

- NEW at wrap-up: [issue #8](https://github.com/oliverames/clipboard/issues/8)
  records the long-list metadata label wrapping observed in the same synthetic
  run. The value remained visible and no crash occurred, but `Lists` broke across
  two lines. It remains separate from the resolved crash. Preserve the existing
  accessibility-size stacked layout when correcting horizontal space allocation;
  shared-device ownership had already passed to another active task.
