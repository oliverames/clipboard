# TestFlight builds

Clipboard ships to TestFlight for internal testers only: the Internal Testers group, with no external group, beta review, or App Store release.

Before archiving, run `python3 scripts/configure-diagnostics.py` so the build carries the Sentry DSN, and afterwards `python3 scripts/configure-diagnostics.py --verify-app <archive>/Products/Applications/Clipboard.app`. An archive made without it has crash reporting off.

Also run `scripts/sign-shortcut.sh`, which needs a Mac signed in to iCloud. Without the signed shortcut, the archive fails.

| Build | Date | Commit | Contents |
|-------|------|--------|----------|
| 1.2 (29) | 2026-12-28 | 3674857 | Keeps trying a missed copy for about five minutes, and saves one that arrived while the iPhone was locked after it's unlocked. Combine Repeated Copies moves a repeated copy to the top, Always Copy Plain Text leaves formatting behind, and Shortcuts can find clippings and apply filters. iCloud sync is hidden. Crash reporting is on. |
| 1.2 (28) | 2026-12-28 | ee0ddc0 | Opening the app no longer pastes a copy the shortcut saved within a second, and waits for a shortcut that's still running. Settings has pages, the history is on cards, the keyboard has more room, and the medium widget shows tiles. The history and lists can be exported and imported. Adds iPad layout fixes and keyboard shortcuts. The history moves to Core Data Model 6. iCloud sync is hidden. Crash reporting is on. |
| 1.2 (27) | 2026-12-27 | 16c5311 | Paste Stack with a count in the Dynamic Island, lists locked with Face ID, shelves, a new widget that can show one list, editing, titles and notes, a share sheet, Spotlight, Copy As filters with JavaScript, and many more kinds of copies kept in their own format. Settings explains the private parts of iOS the app uses. Crash reporting is on. |
| 1.2 (26) | 2026-12-27 | a325947 | Saves documents and sets of images, runs the shortcut again after a missed copy, keeps older clippings for up to 30 days, catches more passwords, copies from the widget, finishes the iPhone Duo layout and the wider icon, and asks about copies that may be from a pause. Crash reporting is on again. |
| 1.2 (25) | 2026-12-27 | 92e6595 | Opening the app doesn't paste a copy the shortcut already saved. Formatting is kept when an older shortcut saves the words first, late answers get their own message, and missed copies are reported more accurately. Crash reporting is off. |
| 1.2 (24) | 2026-12-27 | 3e6bf6b | The shortcut saves a copied link without opening it, and ships in the app with its trigger. A note tells people with an older shortcut that images need the new one. Links stored in iOS's own format keep their address. Crash reporting is off. |
| 1.2 (23) | 2026-12-27 | 409ac7e | Stops the history sliding sideways on a closed iPhone Duo. A banner is the default way to save, and its notification goes within about 10 seconds and when the phone locks. Save by Itself is marked experimental. Crash reporting is off. |
| 1.2 (22) | 2026-12-26 | 9f6814d | Fixes the crash while reading copied web pages. Previews of them no longer show page fonts, colors or pictures. Crash reporting is off. |
| 1.2 (21) | 2026-12-26 | 99b5e9b | Fixes the crash while merging changes from the widget and extensions. Undo covers changes made in the app only. Crash reporting is off. |
| 1.2 (20) | 2026-12-26 | f76283b | Saves copies in the background through a hidden notification and a Shortcuts automation, or a swipe on a banner; columns and smart categories; link pictures, Undo and a pause; locations no longer recorded; fixes for purged pins, returning clippings and an empty history on a cold launch. Crash reporting is off. |
| 1.2 (19) | 2026-10-26 | 4f18c2d | Sentry crash and error reporting with privacy filtering and a Share Crash Reports setting; removed saved-clipping coordinate log output. |
| 1.2 (18) | 2026-10-25 | 9f32254 | Liquid Glass icon; redesigned history list and grid, detail, Copy As, Settings, onboarding, map, keyboard, and widget; fix for the crash when opening a clipping; capture ledger and Settings > Diagnostics (off by default in release builds); change-count de-duplication and reload coalescing; place names stored on the clipping (Core Data Model 2, lightweight migration). |
| 1.2 (17) | 2026-10-25 | 9b80ff9 | Background capture through the Clipboard widget; cached link previews; clipboard contents no longer logged. |

Before calling any build ready, and again after testing it on a phone, list the phone's crash reports and look for new ones from Clipboard and its extensions. Do this for test builds left on a phone too: build 20's crash had already happened twice in one.

```bash
xcrun devicectl device info files --device <device> --domain-type systemCrashLogs | grep -i clipboard
```

Before uploading, run `xcrun altool --validate-app` on the exported app. It found a setting that built, signed and ran but that App Store Connect rejects.

## Build 29 delivery

Archived December 28 from `2ec6b9f`, whose files are identical to main `3674857`, and uploaded after the tests passed on that commit. The app and its five extensions report 1.2 (29), share the App Group, and pass strict signature checks. The exported app holds the signed shortcut, and `--verify-app` passes on the archive. Apple's validation and upload succeeded (delivery `3b209674-c215-4258-a89b-f58d43572920`). IPA SHA-256: `e3029c54cbba17ad79d193c07703d0f0495d92cebde2b1dca8a826e74fcc168f`.

App Store Connect confirms the build is `VALID`, for internal testing only, and `IN_BETA_TESTING` for the group's two testers, with its testing notes saved. It shipped without a simulator or phone test of the changes to saving copies. The phone checks are in #20.

## Build 27 delivery

Archived December 27 from clean main `16c5311`, and uploaded after the tests passed on that commit. The app and its five extensions report 1.2 (27), share the App Group, and pass strict signature checks. The exported app holds the signed shortcut, and `--verify-app` passes on the archive. Apple's validation and upload succeeded (delivery `9c0b9552-e1e4-470c-8853-43a38f915eba`). IPA SHA-256: `5e67fc6b14abc716430b6e0980a380d684df0cba8cbb87298503abfafc477292`.

App Store Connect confirms the build is `VALID`, for internal testing only, and `IN_BETA_TESTING` for the group's two testers, with its testing notes saved. It shipped without a phone test, and the notes say so. The phone checks are in #20.

## Build 26 delivery

Archived December 27 from clean main `a325947`, and uploaded after the tests passed on that commit. The app and its four extensions report 1.2 (26), share the App Group, and pass strict signature checks. The exported app holds the signed shortcut, unchanged since build 25, and `--verify-app` passes, so crash reporting is on for the first time since build 19. Apple's validation and upload succeeded (delivery `dc65735d-99d4-4add-98df-484b52368a34`). IPA SHA-256: `b1c17c2cabdf20ac06644e71dc1600506001bdc311b551967ecd4d4e683c1476`.

App Store Connect confirms the build is `VALID`, for the internal group only, with its testing notes saved. It shipped without a phone test, and the notes say so. The phone checks are in #20.

## Build 25 delivery

Archived December 27 from clean main `92e6595`, after the tests passed on that commit. The app and its four extensions report 1.2 (25), share the App Group, and pass strict signature checks. The exported app holds the signed shortcut, which is unchanged in what it does since build 24. Apple's validation and upload succeeded (delivery `1183fdcd-2eac-4b52-b21c-a8ed5f0d6b00`). IPA SHA-256: `3e12702ee5995fa0b8532b9e18c8026afb96be89bf6a7a51b78ffa2b80e78db2`.

App Store Connect confirms the build is `VALID`, for the internal group's two testers only, with its testing notes saved. It shipped without a phone test, and the notes say so.

In the simulator, opening the app after the shortcut had saved text, a link, an image or formatted text didn't paste. It did paste for part of a web page, for a copy opened before the shortcut ran, and for one made while the app was closed. The other fixes are covered by tests, not tried by hand.

## Build 24 delivery

Archived December 27 from clean main `3e6bf6b`, after the tests passed on that commit. The app and its four extensions report 1.2 (24), share the App Group, and pass strict signature checks. The exported app holds the signed shortcut. Apple's validation and upload succeeded (delivery `41f9cc65-ed87-4757-bf76-cccfa17aecf9`). IPA SHA-256: `3b8ba76ba7ac8a50011f39a899fc88ea616c4bb5ac06805a4ae3a68ba02eb9a1`.

App Store Connect confirms the build is `VALID`, for internal testing only, and `IN_BETA_TESTING` for the group's two testers, with its testing notes saved. It shipped without a phone test, and the notes say so. The phone checks for the shortcut are in [#14](https://github.com/oliverames/clipboard/issues/14), and the rest are in [#20](https://github.com/oliverames/clipboard/issues/20).

In the simulator, 29 kinds of copy were saved in the right form through the shortcut's own trigger, and a local web server saw no requests. After the last change to saving, 15 of them ran again: 19 runs without an error. The stress test for builds 22 and 23 wasn't repeated.

## Build 23 delivery

Archived December 27 from clean main `409ac7e`, after the tests passed on that commit. The app and its four extensions report 1.2 (23), share the App Group, and pass strict signature checks. Apple's validation and upload succeeded (delivery `0edfa48f-db76-4f95-84dc-ce85eb405603`). IPA SHA-256: `6c7e79d5caa5907c42865b6db38d13f44966e0e680f343310808cd7d00c7a670`.

App Store Connect confirms the build is `VALID`, for internal testing only, and `IN_BETA_TESTING` for the group's one tester, with its testing notes saved. It shipped without a phone test, and the notes say so. The phone test is in [#20](https://github.com/oliverames/clipboard/issues/20).

It went through the same simulator stress test as build 22, on code identical to the merged commit, without a crash. Several runs skipped steps because of faults in the test script, so the coverage comes from the last two: scrolling, Copy As, trash, permanent deletion, text sizes, and leaving and returning ran in both, and undo in one. Folding wasn't part of these runs. Relaunching was covered by 24 launches, run twice, though most were stopped before the app finished opening.

## Build 22 delivery

Archived December 26 from clean main `9f6814d`, after the tests passed on that commit. Build 21's code fails the new test. The app and its four extensions report 1.2 (22), share the App Group, and pass strict signature checks. Apple's validation and upload succeeded (delivery `c241e728-95eb-46d0-9079-f23975c611d0`). IPA SHA-256: `c664d75a9291da5338813e6d78e69da364906c7e0a7cc8fb048253645c552c34`.

App Store Connect confirms the build is `VALID`, for internal testing only, with its testing notes saved. It shipped without a phone test because build 21 kept crashing, and the notes say so. The phone test is in [#20](https://github.com/oliverames/clipboard/issues/20).

Both builds went through a stress test in the simulator first: 300 made-up clippings, more arriving every half second, and scrolling, Copy As, trash, undo, permanent deletion, text sizes, folding, and leaving and returning. Build 21 crashed in both scrolling runs and in 6 of 24 launches. Build 22 didn't crash in five full rounds or 48 launches, and memory stayed under 200 MB. Its first launch froze for up to 2.6 seconds while sorting the clippings, which build 21 also does ([#29](https://github.com/oliverames/clipboard/issues/29)).

## Build 21 delivery

Archived December 26 from clean main `99b5e9b`, after the tests passed on that commit. Build 20's merge code crashes in the same tests, in the same place as on the phone. The app and its four extensions report 1.2 (21), share the App Group, and pass strict signature checks. Apple's validation and upload succeeded (delivery `250bb285-5eee-4921-95ba-6f28fe26dd75`). IPA SHA-256: `73e1ffab69442d982b97d92f4f9998a26492aa1ad4da4c550e9d0ded471d015e`.

App Store Connect confirms the build is `VALID`, for internal testing only, and `IN_BETA_TESTING` for the group's one tester, with its testing notes saved. It shipped without a phone test because build 20 kept crashing, and the notes say so. The phone test is in [#20](https://github.com/oliverames/clipboard/issues/20).

## Build 20 delivery

Archived December 26 from clean main `f76283b`, after the tests passed on that commit. The app and its four extensions report 1.2 (20), share the App Group, and pass strict signature checks. Xcode made store profiles for ClipboardNotification and ClipboardCapture by itself. Apple's validation and upload succeeded (delivery `2ce4e025-ed2e-4bee-9f14-791a47997859`). IPA SHA-256: `9c0a1b7abc6a5572a585bb5498a10aa346884964bf4e23e8072326a4a71819bc`.

App Store Connect confirms the build is `VALID`, for internal testing only, and `IN_BETA_TESTING` for the group's one tester, with its testing notes saved. The Sentry key was missing from 1Password, so the build can't send crash reports ([#24](https://github.com/oliverames/clipboard/issues/24)), and no symbol files were uploaded to Sentry.

## Build 19 delivery

Build 19 was archived October 26 from clean, pushed main `4f18c2db2804002fb293b82f70d2de5fc0e0834d`. The archive and exported app passed Sentry DSN verification. The exported app, widget and keyboard extension all report 1.2 (19), share the intended App Group, and pass strict signature, active-team and distribution-profile checks. Xcode-managed profiles required automatic export; the export explicitly sets internal testing only. Apple validation and upload succeeded (delivery `47a29223-1d55-43e6-b781-f10180bcc1a5`). IPA SHA-256: `e6329748699d204f09a7afc579dda88746a8a421bee3a0252e311a0b79634770`.

Five available app, extension and shared-framework symbol files were uploaded and verified in Sentry. The symbol helper reports no matching Sentry framework dSYM. Oliver's group membership is still `INVITED`; account acceptance, installation and real-report symbolication are unverified. No tests were run because the release route requires none.

App Store Connect confirms build 19 is `VALID`, `IN_BETA_TESTING` in Internal Testers, and `NOT_APPLICABLE` externally. Export compliance matches build 18 (`usesNonExemptEncryption=false`). Exact English testing notes were saved and read back. The app has no other beta group, and no beta review was submitted.
