# Capybara iOS

A native iOS training app: plan a block (Block → Cycle → Day → Exercise), log it set by
set, and review it in statistics. Strength training, and bike rides on a KICKR with power,
cadence and heart rate read from Bluetooth sensors, and the KICKR held at the planned watts in ERG
mode (or steered to hold a heart rate); outdoor rides come in from a Garmin Edge over Bluetooth, from
activity files or a Strava archive. No account, and no AI inside the app. Data leaves the device only when the
athlete explicitly asks for it: calendar events via EventKit ("Add to Calendar", "Add week to
calendar", afterwards kept in step with their sessions), the
PDF export, a FIT file for Strava via the share sheet ("Send to Strava"), a ride's summary
image via the share sheet ("As image") or into Photos ("Save to Photos"), a block review's
image via the share sheet (the block page's "As image"), and the Claude
exchange, a data export into a folder the athlete picks (e.g. iCloud Drive), which the app keeps up
to date there after every change once it is picked, and through which Claude plans blocks with the athlete. Claude's finished plan comes back as a `.capyplan` file
(folder, "Open in Capybara" or clipboard) that the app validates and, after a preview, imports
as a new block (or in place of a block that hasn't begun yet), as a week plan that only moves days of the running block and sets their
notes and start times, as a revision that changes only the open days of the running block (never a trained one), as past training (closed blocks), as the sets of a hand-filled, scanned weekly sheet
that Claude read (only days with nothing logged yet), or as the athlete's focus per main lift and
the bike (shown in Progress, block plans are checked against it); block and week plans may also adjust
variations' 1RM factors and exercises' systemic load and muscle shares. From the same folder the app only reads the coach notebook Claude keeps
there (`Coach/coach-notes.json`) and shows it as "Coach notes". Once the athlete picks a backup folder (Settings ›
Backup, apart from the Claude folder), the app also writes a complete backup there after every session and when it goes to the
background, and can restore one after a reinstall. These two are the automatic ways out, each switched
on only by choosing its folder. The one exception Thomas accepted (#593): an imported ride's map loads
Apple's map tiles for the area it shows; the route itself stays on the phone. A tapped link to the product page's privacy policy opens the browser and sends nothing with it. When the store can't be opened, the error screen can hand its files to the share sheet on the athlete's tap (#894). These file formats are documented in `docs/interchange/`. Privacy
is the product's core promise, so any other way out needs Thomas's decision.

## Layout

- `CapybaraIOS/` is the SwiftUI app shell, grouped by tab and feature.
- `Packages/CapybaraTraining/` holds the whole domain: the SwiftData models, the pure
  engines, the exercise catalog, the session store and their Swift Testing suite, plus the
  small Foundation-only library `CapybaraDesignTokens` (color schemes, roles, contrast, the
  widget's week snapshot, the ride Live Activity's status) that the app and its extension
  share. The app links only against this package. Put new logic here as pure, testable code
  and keep the views thin; the shell has no tests.
- `CapybaraLiveActivity/` is the widget extension: the rest and ride Live Activities, the
  "This week" widget, the "Next session" Lock Screen widget and the "Today's session" control.
  It links only `CapybaraDesignTokens` and reads the week from a file the app writes into their
  shared App Group container (`group.com.thomasbirkmaier.capybara-ios`, registered for both App
  IDs); `CapybaraShared/` is compiled into both, including every intent the extension runs.
- `Packages/CapybaraMCP/` is the optional MCP server for Claude Desktop on the Mac. It reads
  the exchange files, serves the planning guide and format docs packed into it from
  `docs/interchange/`, and saves plans into that folder after checking them with the package's
  own validators; the app doesn't link it, but its build phase packs the extension into the app,
  which copies it into the exchange folder (`Claude Desktop/`). See `docs/interchange/mcp-server.md`.
- `tools/recalc/` is a second calculator in Python that knows only `docs/interchange/` (above all
  `calculation-rules.md`) and recalculates an export. When a calculation rule changes, change that doc
  and the tool with it; see its README.
- `spec/` holds the app's requirements as a ReqSeq workspace (needs, system requirements with
  acceptance criteria, decisions, glossary). Requirements are English "The app SHALL …" sentences
  in plain words, and each acceptance criterion has a test whose function name carries its
  reference (`func sr_c67baa_ak_k7f3_…()`). A change of behaviour changes its requirement and
  test with it.
- `docs/design/design-language.md` is the binding design language. Follow it for UI.
- `CapybaraIOS-Support/Info.plist` sits outside the synchronized app folder on purpose, see
  the README next to it.

## Commands (on the Mac)

```bash
cd Packages/CapybaraTraining && swift test     # domain tests, no simulator needed
cd Packages/CapybaraMCP && swift test          # MCP server tests (when it or the formats change)
swiftlint                                      # repo root; must stay clean
```

Prefix with `DEVELOPER_DIR=/Applications/Xcode.app` if `xcode-select` points at the Command
Line Tools. The app builds via the `Capybara-iOS` scheme; DEBUG launch arguments such as
`-seedDemoData` and `-openSettings` are listed in `CapybaraIOSApp`.

## Persistence rules

There is no schema migrator, and the store holds real training history, so every change to
a `@Model` has to stay compatible with stores already on the phone.

- Every stored property has a default or is optional.
- Never rename a persisted property without `@Attribute(originalName:)`.
- Persist enums as their raw value in a `…Raw`/`…RawValue` property and read them through a
  typed accessor (`kindRaw` → `kind`). Reserve that suffix for persisted storage so it's
  always clear which names must never change.
- One-time data fixes run at launch behind a write-once `UserDefaults` flag that is only
  stamped once the pass succeeded. Register each in `OneTimeDataFixes.all`, which a restore
  runs again for a backup that predates it, so the fix must be safe to repeat.
- Save with `modelContext.saveChanges()`, which logs failures. `try? save()` hides data loss.
- Don't put predicates on optional relationships in `@Query`. Fetch all and filter in a
  computed property instead.
- A new stored property also goes into the backup (`TrainingBackup`, its builder and restorer,
  `docs/interchange/backup-v1.md`); `TrainingBackupTests` fails until it does. It, and any new
  backup field, also goes into a new version section of the stored-data snapshot
  (`Tests/CapybaraTrainingTests/Fixtures/stored-data-snapshot.txt`) with
  `TrainingBackup.currentSchemaVersion` raised; `StoredDataSnapshotTests` fails until it does.
- In tests, build containers with `TestSchema.makeContainer()` and keep the container in a
  local (`let container = …`) for the whole test, or the models are used after free.

## Hard-won decisions

These look like they could be simplified. They can't, without bringing back old bugs.

- Session mutations (logging, PR detection, finish, reopen, skip) live in `SessionLogStore`
  in the package, not in the view, so they can be tested.
- The stopwatch is one global slot shared by all training days. Change it only through
  `WorkoutStopwatchSlot`'s ownership rules, so one day can never erase another's time.
- What the app does around the stopwatch slot (open, back, launch, start, take-over, finish,
  skip, delete, a ride picked up at launch) belongs in the package (`SessionCoordinator`,
  `StrengthSessionFlow`, `RideRecordingFlow`), so the session walk plays every short action
  sequence through the code the app runs (#676). The views and the sensor hub only call it; a
  slot write of their own would be one the walk never sees.
- Each tab has one `NavigationStack(path:)` in `AppRouter`, and every dynamic push appends
  to it. Separate `.navigationDestination(item:)` optionals landed pushes at the wrong depth.
- Card lists scroll freely as a plain `ScrollView`/`LazyVStack`. Snapping uneven cards one
  at a time with a focused card broke on real devices (#231, #253) and never felt native even
  as plain `.viewAligned` (#806), so don't bring it back.

## Conventions

SwiftLint enforces no force unwraps, no `DispatchQueue.main.async` and no `try? save()`.
Beyond that:

- No personal data in code, tests or docs: no real names besides Thomas in comments (examples and tests use "Alex" and "Anna"),
  no health details, mail addresses, home or machine paths, or links to Claude sessions and
  artifacts.
- Confirm destructive actions with a `confirmationDialog`. Use `.alert` only where iOS 26
  shows a single destructive action without a Cancel row.
- Disable Save/Confirm while required fields are empty.
- When a change makes this file wrong, fix the affected line. Describe features in issues,
  PRs and code comments, not here.
