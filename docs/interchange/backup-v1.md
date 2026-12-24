# Backup format `capybara.backup`, version 1

The automatic backup (issue #558) writes a complete copy of all training data into the folder chosen
under **Settings › Backup**. Its only purpose is to restore the data after the app was deleted or on a
new iPhone. It is not meant for Claude: Claude keeps reading the export from Settings › Claude
exchange (`export-v2.md`), which has a folder of its own.

Code: `Packages/CapybaraTraining/Sources/CapybaraTraining/Backup/`
(`TrainingBackup` = value types and coding, `TrainingBackupBuilder` = reading from SwiftData,
`TrainingBackupRestorer` = checking and replacing, `TrainingBackupPolicy` = timing, file names,
cleanup). App: `CapybaraIOS/Backup/` and `CapybaraIOS/Settings/BackupScreen.swift`.

## When a backup is written

- right after every finished strength session and every finished ride,
- when the app goes to the background and something changed since the last backup, at most every
  30 minutes while a session is open,
- with "Back up now".

The app reads the store in steps of a few hundred entries and lets the screen run in between
(performance review H5). If anything saves meanwhile, it stops reading, because what it has read no
longer fits together, and tries again after two seconds (up to three times in a row, then at the next
occasion). Before writing, it checks the backup as a restore would (issue #895): when a change that
wasn't saved yet left a link pointing at an entry it didn't read, that backup couldn't be restored, so
it isn't written; the app reads again the same way and shows the error once the retries ran out.
While a backup is being read or written, restoring is locked.

After a reinstall no folder is chosen yet, so nothing is written. If the newly chosen folder already
holds backups, the app pauses automatic backups until the athlete restores or chooses "Keep this
iPhone's data".

## Files

`Capybara-Backup yyyy-MM-dd HH-mm-ss'Z'.capybackup`, compressed JSON (performance review H5): the four
bytes `CPBC`, the CRC-32 (as in zip, 4 bytes, big-endian) of what follows, then the JSON from
"Content" as raw DEFLATE (`NSData.compressed(using: .zlib)`). A file whose checksum doesn't fit is
refused as damaged (issue #1114). Compressed backups from before start with `CPBZ` and have no
checksum. The compression
shrinks the JSON to about a tenth, which is what every backup after a session uploads to iCloud.
Backups from before are uncompressed JSON (starting with `{`) and still read; the app tells the two
apart by the first byte. `formatVersion` stays 1, because the JSON itself is unchanged. The time in
the name is UTC, so the order holds across time zones and daylight saving changes; the app shows it in
local time.

The app keeps the 3 newest files, the newest of each of the last 14 days and the largest file, however
old (issue #895): if most data was lost by mistake, two weeks of small backups would otherwise push out
every backup that still held it. It deletes older backup
files, but only those this installation wrote itself: backups of another iPhone or an earlier
installation stay until the athlete deletes them. It never touches other files in the folder.

Before a restore, the app keeps the current data in its own storage (`Application Support/Before
restore/`, not in the folder, the 5 newest). Next to them, in `Before restore/Activities/`, lie the
series of all activities (issue #637), one file per activity shared by all copies, so a copy also
brings back the series of rides that never reached the backup folder. Series that no kept copy names
any more are deleted once old copies go. Settings › Backup lists these copies under "Kept before a
restore", so a wrong restore can be undone. After a restore, the app writes the restored data into
the folder right away as the newest backup.

## Content

Compact JSON with sorted keys. Dates are seconds since 1 Jan 2001 (UTC) as a number, binary values
(`…Data`) Base64, so a restore returns exactly the stored values. A number JSON has no literal for is
written as the string `"NaN"`, `"Infinity"` or `"-Infinity"`, so a single such value can't make the
whole backup fail.

```json
{
  "format": "capybara.backup",
  "formatVersion": 1,
  "schemaVersion": 4,
  "createdAt": 785664000.5,
  "appVersion": "1.4 (52)",
  "profiles": [ … ],
  "categories": [ … ],
  "exercises": [ … ],
  "strengthSnapshots": [ … ],
  "blocks": [ … ],
  "cycles": [ … ],
  "days": [ … ],
  "plannedExercises": [ … ],
  "loggedSets": [ … ],
  "activities": [ … ],
  "settings": { … },
  "appliedDataFixes": [ … ]
}
```

Each list holds one entry per object of the SwiftData model of the same name (`AthleteProfile`,
`ExerciseCategory`, `Exercise`, `StrengthSnapshot`, `TrainingBlock`, `TrainingCycle`, `TrainingDay`,
`PlannedExercise`, `LoggedSet`, `ExternalActivity`). The fields are named exactly like the model's
stored properties. Empty optional values are left out. Links:

| List | Link | points to |
|---|---|---|
| `profiles` | `exerciseIds`, `categoryIds` | `exercises`, `categories` |
| `categories` | `profileId`, `parentId` | `profiles`, `categories` |
| `exercises` | `profileId`, `categoryId` | `profiles`, `categories` |
| `strengthSnapshots` | `profileId` | `profiles` |
| `blocks` | `profileId` | `profiles` |
| `cycles` | `blockId` | `blocks` |
| `days` | `cycleId` | `cycles` |
| `plannedExercises` | `dayId`, `exerciseId`, `loggedExerciseId` | `days`, `exercises` |
| `loggedSets` | `exerciseId` | `plannedExercises` |

The models' other list relationships (e.g. `TrainingBlock.cycles`) are the other side of these links
and are rebuilt from them. The ride sensor data is in `days[].rideSamplesData`.

`days[].plannedStartMinute` (issue #942, schema version 2) is the start time a plan gave the session,
in minutes after local midnight (0 to 1439). Backups from before #942 and days without a start time
don't have the field.

`loggedSets[].planSetIndex` (issue #1125, schema version 4) is the planned set a logged row stands
for, once deleting or adding a set has moved the row's `setIndex` away from it; without the field the
row stands for the planned set at its `setIndex`. `blocks[].pinsBeforeAdoptionData` (issue #1125,
schema version 4) holds, per exercise id as JSON, the planned 1RMs that estimates the athlete adopted
into the block replaced, oldest first (0: the block had none), so deleting one of those change points
brings back what the block planned with before. Backups
from before #1125 don't have the fields.

`activities` (issue #592) are the imported activities (Strava archive, FIT, GPX and TCX files) with
their figures. They hang on no other entry. Backups from before #592 don't have the list.

`settings` (issue #637) are the app's training settings, each only if it was ever set on the device:
`unitSystem` (`kg`/`lb`), `weightStepKg`, `weightStepLb`, `restTimerSound`, `restDurations` (remembered
rest times per exercise), `calendarTravelTimeMinutes`, `calendarStrengthStartMinute`,
`calendarRideStartMinute`, `freeRideLastErgWatts`. A restore takes every value present and leaves the
others as they are. `calendarTravelTimeMinutes` is still written and restored, but since issue #913 the
app has no travel time and reads it nowhere.

`appliedDataFixes` (issue #637) names the one-time data fixes (their `UserDefaults` flags) that have
already run on the file's data. After a restore, the app sets its flags to exactly this state and runs
the missing fixes right away. Without the field (backups from before #637), the two fixes older than
backups (#430, #502) count as done and every later one as open.

`profiles[].powerProfileHistoryData` (issue #631) is the power profile's history (FTP, MAP, max HR,
LTHR with "valid from") as JSON, exactly the stored bytes. Backups from before #631 and profiles whose
values haven't changed since don't have the field; the app then reads the entered profile as the only
entry from its test date.

`profiles[].customRideTemplatesData` (issue #463) is the athlete's own interval library as JSON, exactly
the stored bytes, each template in the format of `rideTemplates` in `plan-v1.md`, since #856 with its
`basedOn`.

`profiles[].focusHistoryData` (issue #658) is the focus history (every adopted version with "adopted
on", see `plan-v1.md` › "Focus") as JSON, exactly the stored bytes; since #1146 a version's focus may
carry its start day `from` inside them. Backups from before #658 and
profiles without a focus don't have the field.

`profiles` holds the own profile and all coached athletes (issue #579). A coached athlete carries
`isCoachedAthlete: true`, the own profile `false`. Backups from before #579 don't have the field, so
their profile is restored as the own one.

`profiles[].exportAccentRaw` (issue #751) is the color of this athlete's printed weekly sheets
(`purple`, `blue`, `teal`, `green`, `orange`, `raspberry`, `graphite`). Empty, unknown or missing
(backups from before #751) means purple.

## Series of imported activities

The per-second values of an imported ride (`ExternalActivity.seriesData`, compressed, about
50–100 KB per ride) are not in the JSON, so the backup after each session stays small. Instead the
entry carries `hasSeries: true`, and the series lies in the backup folder's subfolder `Activities/` as
`<id>.capyseries`, containing exactly the stored bytes. A series almost never changes after the
import, so the app writes each file only once and adds only the missing ones with every backup. The
one exception (issue #593): if importing a ride again brings the left-right balance the first import
didn't read yet, the ride gets a new series, and the next backup writes its file again. These files
are never deleted; those of a deleted activity stay and do no harm. A file whose size is wrong after
writing is deleted right away, so it doesn't count as backed up (issue #637).

The binary format (`ActivitySeries.encoded()`): a version byte (2), then raw DEFLATE of: number of
seconds and number of lap starts (UInt32 each), the lap starts in seconds (UInt32 each), then nine
columns with one Int32 per second in this order: power (W), heart rate (bpm), cadence (rpm), speed
(mm/s), altitude (dm), distance since the start (dm), latitude and longitude (1e-7 degrees), left-right
balance as the left leg's share (0.1 %, 0–1000). Version 1 (before #593) has only the first eight
columns and is still read, without balance. Everything little-endian, `Int32.min` for a gap. Altitude,
distance and position are stored as the difference to the previous present value (the first to 0).
Second `n` is the `n`th second after the start by the clock, so pauses are gaps.

## Restoring

The app reads the chosen file and checks it before it changes anything: the right `format`, no newer
`formatVersion` or `schemaVersion`, at least the own profile (one without `isCoachedAthlete: true`), no duplicate `id`s,
every link points to an entry of the file. After confirmation it deletes all data and creates the
backup's, both in a single save. If that fails, the old data stays.

For the activities' series it takes, first, the one of the same activity on the iPhone (a series only
ever gets richer, so the existing one is the newest), else the one from `Activities/` in the folder,
else the one from `Before restore/Activities/`. How many series are still missing then is shown in the
confirmation already (issue #637). An activity without its series comes back with its figures and
keeps the expectation (`ExternalActivity.seriesMissing`): the following backups keep carrying
`hasSeries: true` for it, and the app loads the series as soon as the file is readable (at launch,
after every backup, when Settings › Backup opens and when returning to the app). Until then Settings ›
Backup shows how many series are still missing; with "Stop waiting" the athlete gives up the
expectation when a file can't come any more.

Then it applies `settings`, completes the exercise catalog and runs missing one-time fixes (see
above). Locked while a session or ride is open or a backup is being written.

## What is not included

- Settings that only apply to one device: the chosen calendar (EventKit identifier), the paired sensors
  (Bluetooth identifiers), the chosen folders (backup, Claude exchange). After a device change they are
  chosen again.
- A running stopwatch, a running rest timer and a running ride recording.
- The state of the Claude export (when it last exported); the app simply exports again.
- The figures of an imported ride that are computed from its series and stored with it
  (`ExternalActivity.fingerprintData`: NP, bests, power curve from 15 s to 60 min, seconds per watt and
  per heartbeat, route; performance review H3). The app recomputes them from the series in the
  background after a restore.
- Calendar events stay on a new device, but are no longer linked to their days there.

## Extending

Every new stored property of a model goes into the matching entry as an optional field
(`TrainingBackup`, builder, restorer, this table). `TrainingBackupTests` compares the fields with the
SwiftData schema and fails until that is done. Older backups without the field still read, and the
field gets the model's default value. A breaking change to the format raises `formatVersion`.

`schemaVersion` (issue #895) says which stored data the writing app knew; backups from app 2.6 and
before have none and always read. Every new stored property or backup field raises it
(`TrainingBackup.currentSchemaVersion`), and an app refuses a backup with a higher one ("Update the app
first"), since restoring it would silently drop the fields it doesn't know. The test
`StoredDataSnapshotTests` holds the schema and the backup's fields to
`Tests/CapybaraTrainingTests/Fixtures/stored-data-snapshot.txt`: nothing may be removed, renamed or
retyped, a new property needs a default or must be optional, and each addition goes into a new
version section there. `FrozenBackupTests` restores a backup as each release wrote it
(`Fixtures/Backups/`). A
property that is only derived from others and comes back after a restore stays out; it is then listed
above under "What is not included" and in `TrainingBackupFixture.derived`.
