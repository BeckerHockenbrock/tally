# Tally logo and app icon

The mark is a tally: four white strokes crossed by a lime slash, on black. It uses the app's colors (`Theme.swift`): black and grays, with lime (`#C7F54A`) for the accent.

| File | Use |
| --- | --- |
| `mark.png`, `mark.svg` | The mark in its rounded square |
| `logo-dark.png` | Mark and "tally" wordmark on black |
| `logo-light.png` | Mark and wordmark with black text, transparent, for light backgrounds |

The app icon lives in `Tally/Assets.xcassets/AppIcon.appiconset`, with light, dark and tinted versions for iOS 18 and later.

All the PNGs come from one script. Change it and run it again:

```sh
swift scripts/make_icon.swift
```
