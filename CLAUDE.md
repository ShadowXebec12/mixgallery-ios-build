# Mix Gallery iOS app: build workflow

No local Xcode or compiler. Every compile happens in GitHub Actions (`build-ios.yml`, XcodeGen).
Handoff: `HANDOFF.md`. Server side lives in `posting automation\prompt db\gallery_fable_build`.

## Where builds run
- Build on a PUBLIC repo (free macOS minutes): push the branch to `ShadowXebec12/mixgallery-ios-build`,
  set it public for the build, grab the `MixGallery-ipa` artifact, set it back to private.
- Push with the personal token: `git -c credential.helper= push https://x-access-token:$(gh auth token -u ShadowXebec12)@github.com/ShadowXebec12/<repo>.git <branch>`.
- A failed build costs ~10 min of waiting, so check before pushing (below).

## Several features in one round
- Work through the queue, ONE local commit per feature (only that feature's files).
- Push once at the end, one build for the whole round. If it fails, the per-feature commits show which one broke it.

## Self-check before each commit (we can't compile)
- Imports at the top of each touched file (`SwiftUI`, `UIKit`, `Foundation`, `Combine`...).
- Every new call, property, type and enum case matches its real definition in the other files (grep it).
- Every `switch` over an enum you changed still covers all cases.
- New `.swift` files go in `Sources/`; XcodeGen picks them up, no `project.pbxproj` editing.

## Pre-push audit (`git diff <last built commit>..HEAD`)
1. Features in this round don't fight over the same state, views or models.
2. New iOS permissions have their `NS...UsageDescription` key in `project.yml` / Info.plist.
3. No new force-unwraps (`!`) on data from the server or user; UI updates on `@MainActor`.
4. Server routes/params the app now sends exist on the live 8899 server (curl them).

## After the build
- IPA to `C:\Users\Zoro_\Documents local backup of HDD\ios apps\MixGallery\MixGallery.ipa`; previous one to
  `past versions\MixGallery <ver> <commit>.ipa`.
- Close the GitHub issues the round fixed, noting "unverified on phone".
- Long waits (CI, server prewarm): run as a background task and stop it when done, or keep each command
  under ~2 min, so nothing is left listed as running.
