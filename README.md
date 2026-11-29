# Capybara

An iOS app to plan, train and review strength training and indoor cycling. No account, no server,
no AI inside the app.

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
  <img src="docs/assets/context-diagram-light.svg" alt="Capybara in context: sensors and activity files come in; the app plans, trains, rides, reviews and learns the athlete; calendar events, FIT files, images, PDFs and backups go out on request; Claude plans with the athlete through a folder, outside the app.">
</picture>

## What it does

- **Plan** blocks of strength and ride days (block → cycle → day → exercise), with progression and deloads.
- **Train** set by set, with loads from your 1RM and target RPE, PR detection and a rest timer on the lock screen.
- **Ride** on a smart trainer in ERG mode, with power, cadence and heart rate over Bluetooth.
- **Review** 1RM trends, blocks, training load across lifting and riding, and your power profile.
- **Learn the athlete**: 1RM from everyday sets, a personal load curve, exercise factors, FTP and LTHR from
  rides. It starts from general rules and adapts as data grows.
- **Plan with Claude**, outside the app: export into a folder, get a plan file back, checked and previewed
  before it is imported.

## Your data

Training data stays in a local store on the phone. It leaves only when you ask for it: calendar events, a
PDF, a FIT file or image through the share sheet, a backup into a folder you pick, or an export for Claude.
The one automatic network request is Apple's map tiles for the map of an imported ride.

## Build

Xcode 26+ and the iOS 26 SDK. Open `Capybara-iOS.xcodeproj`, pick the **Capybara-iOS** scheme and a
simulator, `⌘R`. For your own iPhone, set your team under *Signing & Capabilities* and replace the bundle
identifier (`com.thomasbirkmaier.capybara-ios` and its `.LiveActivity` extension) with one of yours.
Tests and linting: [`CONTRIBUTING.md`](CONTRIBUTING.md).

## Layout

| Path | Contents |
| --- | --- |
| `CapybaraIOS/` | SwiftUI app shell, grouped by tab and feature |
| `CapybaraLiveActivity/`, `CapybaraShared/` | the rest timer's Live Activity on the lock screen |
| `Packages/CapybaraTraining/` | the whole domain: models, engines, exercise catalog, tests; the app links only this |
| `Packages/CapybaraMCP/` | optional MCP server for Claude Desktop ([setup](docs/interchange/mcp-server.md)) |
| `docs/interchange/` | file formats and [calculation rules](docs/interchange/calculation-rules.md) |
| `docs/design/` | the design language the UI follows |
| `spec/` | requirements with acceptance criteria, each criterion tied to a test |
| `tools/recalc/` | a second calculator in Python that recalculates an export from the docs alone |

The Xcode project and scheme are called `Capybara-iOS`, the app itself Capybara. About 2,300 Swift Testing
tests cover the domain package and the MCP server, and SwiftLint is kept clean. Its privacy manifest
(`CapybaraIOS/PrivacyInfo.xcprivacy`) declares no tracking and why each system API is used. [`CLAUDE.md`](CLAUDE.md) holds
the rules the app is built by. Numbers like #593 in comments and docs refer to the private issue tracker
the app is developed in.

## License

A published snapshot of an app I build for my own training, without feature requests or pull requests.
Fork it and make it yours. [MIT](LICENSE) © 2026 Thomas Birkmaier

The MIT license covers the code and docs. The name Capybara, the logo and the app icon
(`docs/assets/logo-*`, `hero-banner.png`, `social-preview.png`, `CapybaraIOS/Assets.xcassets/AppIcon.appiconset/`)
are not covered: they stay mine, so a fork needs its own name, logo and icon.
