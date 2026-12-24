# Capybara

An iOS app to plan, train and review strength training and indoor cycling. No account, no server,
no AI inside the app. Free on the App Store for iPhone with iOS 26.

<a href="https://apps.apple.com/app/id6844118108"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/app-store-badge-white.svg">
  <img src="docs/assets/app-store-badge-black.svg" height="40" alt="Download on the App Store">
</picture></a>

[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/ThomasBirkmaier/capybara/badge)](https://scorecard.dev/viewer/?uri=github.com/ThomasBirkmaier/capybara)

## A look at the app

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/app-preview-dark.png">
  <img src="docs/assets/app-preview-light.png" alt="Three Capybara screens with demo data: today's strength session in front, a finished threshold ride and the power-curve radar behind it.">
</picture>

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screens/today-dark.jpg">
    <img src="docs/assets/screens/today-light.jpg" width="200" alt="Today: the day's strength session with loads from the 1RM">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screens/ride-dark.jpg">
    <img src="docs/assets/screens/ride-light.jpg" width="200" alt="A planned threshold ride with its segments and targets">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screens/estimate-dark.jpg">
    <img src="docs/assets/screens/estimate-light.jpg" width="200" alt="The running squat 1RM estimate with its band">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screens/progress-dark.jpg">
    <img src="docs/assets/screens/progress-light.jpg" width="200" alt="The power curve radar for the month">
  </picture>
</p>

The screens use the app's demo data.

## How it fits together

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/context-diagram-dark.svg">
  <img src="docs/assets/context-diagram-light.svg" alt="Capybara in context: Bluetooth sensors, a Garmin Edge and activity files come in; the app plans, trains, rides, reviews and learns the athlete; calendar events, FIT files, images, PDFs and backups go out on request; Claude plans with the athlete through a folder, outside the app.">
</picture>

## What it does

- **Plan** blocks of strength and ride days (block → cycle → day → exercise), with progression and deloads.
- **Train** set by set, with loads from your 1RM and target RPE, PR detection and a rest timer on the lock screen.
- **Ride** on a smart trainer in ERG mode, with power, cadence and heart rate over Bluetooth, the running
  interval on the lock screen and a light countdown you feel before each interval change.
- **Look** the way you like: five calm color schemes, each with its own app icon, in light and dark, and a
  "This week" widget for the home screen.
- **Import** rides from a Garmin Edge over Bluetooth, from files or from a Strava archive, without duplicates.
- **Review** 1RM trends, each block at a glance, training load across lifting and riding, and your power profile.
- **Learn the athlete**: 1RM from everyday sets, a personal load curve, exercise factors, FTP and LTHR from
  rides. It starts from general rules and adapts as data grows.
- **Plan with Claude**, outside the app: export into a folder, get a plan file back, checked and previewed
  before it is imported.

## Devices

Rides use the open Bluetooth standards, so any device that speaks them should work:

| Role | Bluetooth service | Tested with |
| --- | --- | --- |
| Smart trainer, ERG mode | Fitness Machine Service (FTMS) with its control point | Wahoo KICKR (v6) |
| Power meter, cadence, left/right balance | Cycling Power Service | Favero Assioma pedals |
| Heart rate | Heart Rate Service | Polar H10 |
| Battery level of the strap, the pedals and an electronic shifting | Battery Service | Polar H10, Favero Assioma (both pedals), Shimano 105 Di2 (12-speed) |
| Bike computer, ride import | Garmin's own Bluetooth file protocol (Multi-Link, GFDI), read only | Garmin Edge 840 |

ANT+, trainers without FTMS and stand-alone speed or cadence sensors are not supported. A paired Garmin
Edge hands over the rides Capybara doesn't have yet, also the ones Garmin Connect already synced, and
stays paired with Garmin Connect; Garmin doesn't document this protocol, so a firmware update can break
it. Other rides come in as FIT, GPX or TCX files or a Strava archive; rides and strength days go out as
FIT files. Details: [Compatible devices](https://thomasbirkmaier.github.io/capybara-web/docs/reference/devices/).

## Your data

Training data stays in a local store on the phone. It leaves only when you ask for it: calendar events, a
PDF, a FIT file or image through the share sheet, a backup into a folder you pick, or an export for Claude
into a folder you pick. Once you pick a folder for the backup or for Claude, the app keeps it up to date
after every change until you clear it. The one automatic network request is Apple's map tiles for the map
of an imported ride.

## Specified with ReqSeq

Everything the app does is written down as a requirement in `spec/`, kept with
[ReqSeq](https://thomasbirkmaier.github.io/ReqSeq-web/) ([source](https://github.com/ThomasBirkmaier/ReqSeq)).
Each acceptance criterion names the tests that check it, and every change runs them. Read it at
[thomasbirkmaier.github.io/capybara-web/spec](https://thomasbirkmaier.github.io/capybara-web/spec/).

## Build

Xcode 26+ and the iOS 26 SDK. Open `Capybara-iOS.xcodeproj`, pick the **Capybara-iOS** scheme and a
simulator, `⌘R`. For your own iPhone, set your team under *Signing & Capabilities* and replace the bundle
identifier (`com.thomasbirkmaier.capybara-ios` and its `.LiveActivity` extension) with one of yours.
Tests and linting: [`CONTRIBUTING.md`](CONTRIBUTING.md).

## Layout

| Path | Contents |
| --- | --- |
| `CapybaraIOS/` | SwiftUI app shell, grouped by tab and feature |
| `CapybaraLiveActivity/`, `CapybaraShared/` | the rest timer's and the ride's Live Activities on the lock screen and the "This week" home-screen widget |
| `Packages/CapybaraTraining/` | the whole domain: models, engines, exercise catalog, tests; the app links only this. Its small `CapybaraDesignTokens` library (color schemes, contrast) is shared with the widget extension |
| `Packages/CapybaraMCP/` | optional MCP server for Claude Desktop ([setup](docs/interchange/mcp-server.md)) |
| `docs/interchange/` | file formats and [calculation rules](docs/interchange/calculation-rules.md) |
| `docs/design/` | the design language the UI follows |
| `spec/` | requirements with acceptance criteria, each criterion tied to a test, kept with ReqSeq |
| `tools/recalc/` | a second calculator in Python that recalculates an export from the docs alone |

The Xcode project and scheme are called `Capybara-iOS`, the app itself Capybara. About 2,700 Swift Testing
tests cover the domain package and the MCP server, and SwiftLint is kept clean. Its privacy manifest
(`CapybaraIOS/PrivacyInfo.xcprivacy`) declares no tracking and why each system API is used. [`CLAUDE.md`](CLAUDE.md) holds
the rules the app is built by. Numbers like #593 in comments and docs refer to the private issue tracker
the app is developed in.

## License

A published snapshot of an app I build for my own training, without feature requests or pull requests.
Fork it and make it yours. [MIT](LICENSE) © 2026 Thomas Birkmaier

The MIT license covers the code and docs. The name Capybara, the logo and the app icon
(`docs/assets/logo-*`, `hero-banner.png`, `social-preview.png`, `CapybaraIOS/Assets.xcassets/AppIcon*.appiconset/`)
are not covered: they stay mine, so a fork needs its own name, logo and icon.

Apple, the Apple logo and App Store are trademarks of Apple Inc., registered in the U.S. and other
countries. The App Store badge (`docs/assets/app-store-badge-*.svg`) is Apple's artwork, used as Apple's
marketing guidelines allow, and not covered by the MIT license either.
