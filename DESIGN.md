# Design

The look of the app is decided by the maintainer. This page says what it follows, so that a pull request does not have to guess.

- **Two looks:** a dark "cockpit" look (standard) and "Sun mode", bright and high in contrast, for reading outdoors in daylight. Every screen has to work in both. Colors come from `Luxbrake/UI/Theme.swift`, never fixed in a view. Two exceptions use fixed colors in both looks. Over the live camera picture in `Luxbrake/UI/MeterView.swift`, which can be bright or dark itself, the hint, the "Hold" button and the measuring circle have their own colors; only the "Release" button takes its green from the theme. The start sequence in `Luxbrake/UI/LaunchIntro.swift` has the colors of the logo.
- **One accent:** amber, darker in Sun mode so that it stays readable on white.
- **Green and red carry meaning:** a good fit and a warning. Never use them for decoration.
- **Color is never the only sign.** A result also says "Ideal", "Good fit" or "Compromise".
- **Type:** the system font; large values in its rounded form with digits of equal width, so that numbers do not jump.
- **The answer first:** filter, shutter and ISO are readable at a glance; explanations come below.
- **Honest values:** what is assumed is marked "Not verified yet". A compromise is called one. When even the ideal filter misses the exposure, the result has no badge, only its warnings.
- **Nothing for a drone in motion:** no texts or functions that invite you to look at the phone while flying.
- **Accessibility:** layouts hold at the largest text size and on small iPhones, symbols without text have a label, and Reduce Motion is respected.
- **Words:** short and plain. English first, German with "du". Technical terms only where the flight app uses them too.

Name, icons and start sequence are not open for changes; for the license see the [License section of the README](README.md#license).
