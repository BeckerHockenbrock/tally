# Tally logo and app icon

The mark is a tally: four chalk strokes crossed by a fifth, on blackboard black. Black and white only. The chalk grain, ragged edges and drag marks are drawn by the script, which uses a fixed random seed so it draws the same image every run.

| File | Use |
| --- | --- |
| `mark.png` | The icon in its rounded square |
| `logo-dark.png` | Icon and chalk "tally" wordmark on black |
| `logo-light.png` | Icon and dark chalk wordmark, transparent, for light backgrounds |

The app icon lives in `Tally/Assets.xcassets/AppIcon.appiconset`, with light, dark and tinted versions for iOS 18 and later.

All the PNGs come from one script. Change it and run it again:

```sh
swift scripts/make_icon.swift
```
