# TestFlight builds

Clipboard ships to TestFlight for internal testers only: the Internal Testers group, with no external group, beta review, or App Store release.

Before archiving, run `python3 scripts/configure-diagnostics.py` so the build carries the Sentry DSN, and afterwards `python3 scripts/configure-diagnostics.py --verify-app <archive>/Products/Applications/Clipboard.app`. An archive made without it has crash reporting off.

| Build | Date | Commit | Contents |
|-------|------|--------|----------|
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
