# Contributing

Capybara is an app I build for my own training. This repository is a published snapshot of it,
updated now and then. It takes no feature requests and no pull requests: if it fits what you need,
use it; if not, fork it and make it yours (MIT license; the name, logo and app icon are
not part of it, so a fork brings its own, see the README). A bug you found or a question the
docs don't answer is welcome as an issue; please keep anything personal out of it.

## Requirements

- macOS with **Xcode 26+** and the **iOS 26 SDK**
- [SwiftLint](https://github.com/realm/SwiftLint) — `brew install swiftlint`

## Build & run

Open `Capybara-iOS.xcodeproj`, select the **Capybara-iOS** scheme and an iOS
simulator, then `⌘R`. All training logic lives in the local Swift package
`Packages/CapybaraTraining`, which resolves automatically. For a device build, set
your own team under *Signing & Capabilities* and change the bundle identifiers to
your own.

## Tests

The domain tests run without a simulator, directly via SwiftPM:

```
cd Packages/CapybaraTraining && swift test
cd Packages/CapybaraMCP && swift test
```

If `xcode-select` points at the Command Line Tools, prefix with
`DEVELOPER_DIR=/Applications/Xcode.app`.

## Linting

`swiftlint` from the repo root; it is kept clean.
