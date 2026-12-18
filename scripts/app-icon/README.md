# App icons from the mark's geometry

The home-screen icon follows the color scheme the athlete picks in Settings › Appearance (#959).
Every icon is drawn by `app_icon.py` from the capybara line in
`CapybaraIOS/App/LaunchIntro/CapybaraMarkGeometry.swift`, the same points the launch intro
draws, so the icon and the intro can't drift apart. Nobody draws an icon by hand.

```bash
python3 scripts/app-icon/app_icon.py           # writes the icon sets into the asset catalog
python3 scripts/app-icon/app_icon.py --check   # exits 1 when a committed icon is stale
python3 -m unittest discover -s scripts/app-icon -t scripts/app-icon
```

It needs only Python 3.9 or later and its standard library (the macOS `python3` is enough): it
parses the Swift literals, flattens the curves (Catmull–Rom runs, bars with rounded tops, the
eye) into line pieces, rasterizes them with anti-aliasing by their distance to each pixel, fills
the nose ellipse and writes opaque RGB PNGs. The output is the same on every machine, so the
tests compare the committed icons byte for byte; "Mac checks" runs them.

## What it writes

One app icon set per scheme in `CapybaraIOS/Assets.xcassets`, each a single 1024 × 1024 image in
three appearances (Xcode's single-size format):

| Set | Scheme | Light | Dark | Tinted |
| --- | --- | --- | --- | --- |
| `AppIcon` (primary) | Lavender | white line on `#5B47E0` | `#AA9DFF` on black | grey on `#1C1C1E` |
| `AppIcon-Graphite` | Graphite | white line on `#141414` | `#F4F4F4` on black | grey on `#1C1C1E` |
| `AppIcon-Fjord` | Fjord | white line on `#0A6A7B` | `#5CCBDD` on black | grey on `#1C1C1E` |
| `AppIcon-Moss` | Moss | white line on `#2C6A43` | `#7BD09A` on black | grey on `#1C1C1E` |
| `AppIcon-Ember` | Ember | white line on `#C2410C` | `#FF8C57` on black | grey on `#1C1C1E` |

Light is the scheme's light accent, dark its dark accent text, as in the design language; the
tinted icon is grey (`#BDBDC2`) for every scheme, because iOS tints it by luminance itself. The
mark sits in the 1024 grid at `translate(512 527) scale(1.18) translate(-510 -542)` with a line 24
wide, without glow, frame or gradient.

The alternate sets are named in the app target's build setting
`ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` (Debug and Release); Xcode writes them into the
built Info.plist. The app switches with `AppIconSwitcher`, which takes the set name from
`AppIconChoice` in the package.

## When something changes

- The mark's geometry: change `CapybaraMarkGeometry.swift`, run the script, commit the PNGs.
- A scheme's colors: change `SCHEMES` in `app_icon.py` with the theme, run the script.
- A new scheme: add it to `SCHEMES`, to `AppIconChoice` and to the build setting.

The primary icon is also the App Store icon, so a change to Lavender's icon shows in the store
with the next release.
