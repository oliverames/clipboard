# Worklog

## 2026-12-26 - background capture, columns and categories

- On a phone, iOS refuses the capture extension and the widget while another app is in front, so neither saves
  background copies. An earlier entry said the extension worked; that was only true in the simulator.
- With a Picture in Picture window up, iOS showed the app two copies made in the background. That code is on the
  `capture-window` branch as a fallback. Results are in `docs/ios-pasteboard-background-access.md`.
- `CopyNotifier` posts a notification for each copy, for a Shortcuts automation to save with the new Add Clipping
  action. On a phone it saved 50 of 50 copies about 5 seconds apart and 4 of 5 about 2 seconds apart. It needs full
  notification permission: with the quiet kind it saved 0 of 4.
- Pulling the banner down saves the copy too, as in Clip: 3 of 3. The extension crashed until it linked
  UserNotificationsUI. For those tests it was built under ClipboardCapture's identifier, because its own has no
  signing profile. Xcode needs a signed-in developer account to make one, and distribution profiles for both.
- Decisions by Oliver: the automation is the main route and should show nothing. With the app open, copies are saved
  directly with no notification. The banner stays as an option. Notifications stay on, and the app says why it needs
  them. Only the chosen method may save, and an update never changes the choice (`BackgroundSavingMethod`).
- The notification is now passive when banners are off. That, saving while locked, and the new limit of 100 clippings
  have not been tried on a phone.
- iOS ended the app once (0x8BADF00D) after it went to the background with Settings open. The side margin could feed
  back into itself during layout, and that is fixed, but the crash didn't happen again on the old build either, so
  the cause isn't proven.
- Next: test the passive notification on a phone, sign in to Xcode for the profiles, then make a TestFlight build.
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
