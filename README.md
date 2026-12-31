# Luxbrake

An iPhone app that recommends an ND filter, a shutter speed and an ISO for filming with a camera drone.

**[Get Luxbrake on the App Store](https://apps.apple.com/app/id6850844095)** (free, iPhone only)

## Features

- **Find the light value.** Measure the scene with the iPhone's back camera, let the drone hover with ISO and shutter on Auto and enter the values it shows, or pick a scene such as "Sunny" or "Golden hour".
- **Get a recommendation.** The app compares filters, shutter speeds and ISO values and aims for the 180° rule: a shutter time of about half a frame, for natural-looking motion blur.
- **Use what you own.** Tick your ND filters from ND4 to ND1000. The app picks the best one and says when it is a compromise.
- **Match your drone.** Ten DJI models are built in: Mini 3, Mini 3 Pro, Mini 4 Pro, Mini 5 Pro, Air 3, Air 3S, Flip, Mavic 3 Classic, Mavic 3 Pro and Mavic 4 Pro. For another drone, copy a similar profile and adjust it.
- **Keep it safe.** Save your profiles, filters and settings to one backup file, for example to move to a new iPhone.

There is also a bright, high-contrast "Sun mode" for daylight. The app is in English and German.

## Requirements

- **To use the app:** an iPhone with iOS 26 or later.
- **To build it:** a Mac with an Xcode that has the iOS 26 SDK or later (last built with Xcode 27.3). There are no third-party libraries to install.

### Safety

- The values are recommendations. Check the exposure in your flight app before you record, and measure again when the light changes.
- Choose filter and settings before take-off. Do not use the app while the drone is moving. To copy values from your flight app, let the drone hover safely first.
- **Not all camera values are verified.** They come from public manufacturer data and, for the DJI Mini 5 Pro, also from readings in DJI Fly. The rest are assumptions, marked "Not verified yet" in the settings.
- Built-in profiles describe the main camera only, not the tele cameras.
- The app is for video, not for photos.
- It does not connect to the drone and does not change its settings.
- iPhone only, iOS 26 or later.

Not affiliated with, or endorsed by, DJI. DJI, Mavic and other product names belong to their owners and are only used to say which drones the app has values for.

## Build

1. Clone this repository and open `Luxbrake.xcodeproj`.
2. Choose the scheme `Luxbrake` and an iPhone simulator, then run. The simulator has no camera; use "Drone" or "Scene" there.
3. For a real iPhone, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and enter your own Apple team ID. Add a line `LUXBRAKE_BUNDLE_ID = <your own bundle ID>`. Git ignores this file.

`scripts/check.sh` runs the text and privacy checks, the build and the unit tests. On its first run it creates a simulator called "Luxbrake Test iPhone". It expects the original bundle ID; if you set your own, run `EXPECTED_BUNDLE_ID=<your own bundle ID> scripts/check.sh`.

## Privacy

- Your data stays on your device unless you choose to send it somewhere.
- No account, no tracking, no ads.
- No Google, no Meta, no data brokers.
- Every line of code is open and honest.
- The camera is only used to measure brightness. No images are saved.

The privacy policy is on the [app's page](https://nightshiftvibes.github.io/apps/luxbrake.html#privacy) ([Deutsch](https://nightshiftvibes.github.io/de/apps/luxbrake.html#privacy)).

## Support and contributing

- **Questions:** see [Support](https://nightshiftvibes.github.io/apps/luxbrake.html#support) on the website ([Deutsch](https://nightshiftvibes.github.io/de/apps/luxbrake.html#support)).
- **Bugs and missing drones:** open an [issue](https://github.com/nightshiftvibes/luxbrake/issues). Issues are public, so leave out locations and other personal data.
- **Pull requests:** read [CONTRIBUTING.md](CONTRIBUTING.md) and [DESIGN.md](DESIGN.md) first.

## License

The source code of Luxbrake is licensed under the [Apache License 2.0](LICENSE).

**Not covered by that license:** the name "Luxbrake", the app icons and the other brand assets of nightshiftvibes. They remain © 2026 nightshiftvibes.de, all rights reserved. If you publish or pass on your own version, use your own name and your own icon (see also Section 6 of the Apache License).

This also applies where the source code draws them, for example in the launch sequence: that code is open, but the logo and the name it draws are not. Replace both in your own version.

Documentation and test data in this repository are licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) unless stated otherwise.

Our own drone profiles are licensed under the Apache License 2.0, like the code.

## Credits

Built with the help of Claude (Anthropic).

---

*From the first light in Hamburg to the world*
