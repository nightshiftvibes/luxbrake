# Contributing to Luxbrake

Thanks for your interest! Bug reports, ideas and pull requests are welcome.

- **Maintainer decides.** Only the maintainer merges changes. Product and design decisions (including name, icons and look) stay with the maintainer.
- **Sign off your commits** with the [Developer Certificate of Origin](https://developercertificate.org/): add `Signed-off-by: Your Name <your email address>` to each commit (`git commit -s`). By doing so you confirm that you have the right to submit the change under the project's license. There is no separate contributor agreement (CLA).
- **Your email address becomes public** with every commit. If you do not want that, use the [noreply address](https://docs.github.com/en/account-and-profile/setting-up-and-managing-your-personal-account-on-github/managing-email-preferences/setting-your-commit-email-address) that GitHub offers.
- **No accounts, ads or tracking.** Contributions that add any of these are not accepted.
- **No GPL-family dependencies.** Please do not add libraries under GPL, LGPL or AGPL; they conflict with App Store distribution. Prefer no new dependencies at all.
- **No personal data** in issues, logs or test files (locations, vehicle IDs, emails, keys).

## Adding or correcting a drone

A drone is one JSON file in `Luxbrake/Profiles/`. It describes the main camera for video. The format is explained in `Luxbrake/Core/DroneProfile.swift`.

1. Try the values first: in the app, open Settings, copy a similar profile and adjust it.
2. Copy an existing JSON file, name it after its `id` and fill it in. An `id` that has been released is never renamed or removed.
3. Give every value an honest `source`: `official` (published by the maker), `field` (read on the drone or in its flight app), `secondary` (retailer or review) or `assumed`.
4. For a new drone, add the `id` to `builtInIDs` in `Luxbrake/Core/DroneProfile.swift`.
5. Add or change the row in `LuxbrakeTests/BuiltInProfilesTests.swift`. Type it from your source, not from the JSON file, so that the test finds typing errors. `testValuesMatchResearchTable` in the same file also expects full ISO steps and the same list of shutter speeds for every drone; if yours differs, change that expectation too and say so in the pull request.
6. If you change the Mini 5 Pro, make the same change in `miniFiveProFallback` in `Luxbrake/Core/DroneProfile.swift`. This copy in the code is used if the file cannot be read, and a test compares the two.
7. In the pull request, link the maker's page or say in which app, at which frame rate and color profile you read the values. If a screenshot helps, crop it to the camera values: no map, no home point, no live picture.

Use model names only as plain text. No logos or pictures of drone makers.

## Code

- Swift and SwiftUI, English code and comments, no third-party libraries.
- New texts: English in the code, German in `Luxbrake/Localizable.xcstrings`. If you do not speak German, say so in the pull request; the check then fails until the maintainer adds the translation.
- Changes to the recommendation need a test that shows the case they improve.
- Changes to the backup or profile format must keep `LuxbrakeTests/Fixtures/backup-v1.luxbrake` and `LuxbrakeTests/Fixtures/profile-v1.json` readable. Do not change these two files.
- Run `scripts/check.sh` before you open a pull request. It needs a Mac with Xcode, creates its own simulator "Luxbrake Test iPhone" on the first run and expects the original bundle ID. If you set your own in `Config/Local.xcconfig`, run `EXPECTED_BUNDLE_ID=<your own bundle ID> scripts/check.sh`.
