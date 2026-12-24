# Exchange format `capybara.export`, version 1

> **No longer written.** Since issue #507 Capybara writes version 2 (`export-v2.md`): a compact
> context file and a history file. The meanings of the fields below (exercises, sets, days, rides)
> still apply there, unless `export-v2.md` says otherwise.

Capybara writes a complete overview of the training data as the JSON file `capybara-export.json` into
a folder the user picks once in **Settings › Claude exchange** (recommended: iCloud Drive ›
"Capybara-Claude"). Claude reads the file directly from the folder on the Mac, and on the iPhone as an
attachment in the chat ("Share…" in the same Settings row). Issue #441; the way back, importing a plan,
is described in `plan-v1.md` (#442).

Code: `Packages/CapybaraTraining/Sources/CapybaraTraining/Interchange/`
(`InterchangeExport` = value types, `InterchangeExportBuilder` = SwiftData graph → value,
`InterchangeExportEncoder` = JSON).

## When the file is written

- automatically after every save in the app (debounced, about 3 s of quiet), so also after every
  finished or skipped training day and every change between Planning, Active and Closed;
- right away when the app goes to the background and a change is still pending;
- by hand with "Export now".

The file is overwritten atomically (never half written).

## Ground rules

- **Weights always in kg**, whatever `unitPreference` says (that is information only).
- **Dates in ISO 8601 with time zone** and milliseconds, e.g. `2026-11-02T18:09:02.000+01:00`. Readers
  should also accept `Z` and values without milliseconds.
- **Missing optional values are left out** (no `null`): a missing key means "unknown" or "not set".
- **Raw data comes first.** The derived values `tonnageKg` and `performedSetCount` per day are for
  convenience only and follow the app's rules exactly.
- **Versioning:** changes that break the format raise `formatVersion`. New fields may be added without
  raising it, so readers must ignore unknown keys.
- Enum values are the raw values the app persists (e.g. `kind` = `main_lift`).
- Keys are sorted alphabetically; unchanged data gives the same file except for `exportedAt`.

## Structure

### Header

| Field | Type | Meaning |
|---|---|---|
| `format` | String | always `"capybara.export"` |
| `formatVersion` | Int | `1` |
| `exportedAt` | Date | time of the export |
| `appVersion` | String | version (build) of the app, information only |
| `unitPreference` | `kg` \| `lb` | display unit in the app, information only |
| `profile` | Object | `id`, `name`, `createdAt` of the active profile; `power` (power profile) and `maxHeartRate` once entered (see "Rides") |
| `exercises` | Array | the profile's exercise library |
| `rideTemplates` | Array | interval library (since #463): built-in templates, then the athlete's own (see "Rides") |
| `oneRepMaxHistory` | Array | 1RM history, ascending by `effectiveDate` |
| `blocks` | Array | all blocks (open, closed, archived), ascending by `startDate` |

### `exercises[]`

| Field | Meaning |
|---|---|
| `id` | UUID that every other place refers to |
| `name` | display name |
| `catalogKey` | `capy.exercise.<slug>` for built-in exercises, missing for the athlete's own |
| `kind` | `main_lift`, `variation`, `accessory`, `warm_up`, `mobility`, `stretch`, `rehab` |
| `target` | `reps` (repetitions) or `time` (hold), resolved, never empty |
| `load` | `loaded` (external load, counts toward tonnage), `bodyweight`, `bodyweightPlus` (bodyweight plus optional added weight, no tonnage) |
| `muscleShares` | muscle group → share (the sum need not be 1); empty = not assigned |
| `categoryName` | library category, missing = uncategorized |
| `oneRepMaxBaseExerciseId`, `oneRepMaxFactor` | variation: effective 1RM = the base's 1RM × factor |
| `weightStepKg` | the exercise's own smallest weight step in kg (e.g. `1` on a machine, since #510); missing = the global step from the settings. The app rounds its weight suggestions for this exercise to it |

### `oneRepMaxHistory[]`

Each snapshot applies from `effectiveDate` until a later one replaces it. `values[]`: `exerciseId`,
`valueKg`, `source` = `entered` (entered or actually lifted) or `projected` (an adopted RPE estimate).

### `blocks[]`

| Field | Meaning |
|---|---|
| `id`, `name`, `startDate`, `createdAt` | |
| `status` | `planning` (not running yet: a draft, or scheduled with its first day in the future, #574), `active` (begun), `closed` (finished, under "Earlier blocks") |
| `isArchived` | archived (always also `closed`) |
| `trainingWeekdays` | calendar weekdays, 1 = Sunday … 7 = Saturday |
| `plannedOneRepMaxes[]` | 1RMs frozen when the block was created (`exerciseId`, `valueKg`), which the block plans against |
| `cycles[]` | cycles, by `sortOrder` |
| `holdsFreeRides`? | only `true` for the container "free rides" (rides started in the Ride tab without a running block, since #502). Not a training block: don't review or plan it as a block; the rides themselves count as usual. |

**`cycles[]`:** `id`, `name`, `sortOrder`, `iterations` (repetitions of the base pattern), `isRoot`
(base week), `generatedFromCycleId` (if generated from another cycle), `progression` (main lifts) and
`accessoryProgression` (everything else), each with `type` (`none`, `moreWeight`, `moreSets`,
`moreReps`) and `config` (`weightDeltaAbsolute` kg, `rirDelta`, `setsDelta`, `repsDelta` per iteration),
`rideScalePercent`? (since #465: increase of this week's library rides in percent, added to the day's
`scalePercent`; since #1062 no longer written by the app, which moved it into each ride's
`scalePercent` once, so only an older store or export still carries it), `deload`? (since #516: `true` for a week marked as deload, missing otherwise), `days[]`.

**`days[]`:**

| Field | Meaning |
|---|---|
| `id`, `date`, `sortOrder`, `iterationIndex` | `iterationIndex` 0 = template, > 0 = generated repetition |
| `sessionType` | kind of session: `strength` or `cycling` (since #446). **Readers must tolerate unknown values** |
| `cycling` | only with `sessionType = "cycling"`, see "Rides" |
| `status` | `planned`, `completed`, `skipped` |
| `note` | note for the day |
| `startedAt` | when the stopwatch was started |
| `startTime` | since #942: the planned start time `"HH:mm"` of a planned, not started day without a log; missing otherwise |
| `durationSeconds` | training duration (without pauses) |
| `timeToFirstSetSeconds` | time from the start to the first work set |
| `averageSetGapSeconds`, `setGapSampleCount` | mean gap between finished sets and the number of gaps behind it |
| `tonnageKg` | *derived:* Σ reps × weight over performed sets of `loaded` exercises |
| `performedSetCount` | *derived:* number of performed sets of the day |
| `exercises[]` | exercise slots, by `sortOrder` |

The time fields are missing for days never started, and for days from before they were introduced.

**`exercises[]` (a day's slot):**

| Field | Meaning |
|---|---|
| `id`, `sortOrder` | |
| `exerciseId` | planned exercise (missing if it was deleted from the library) |
| `loggedExerciseId` | the exercise actually done, only present if swapped during training |
| `exerciseName` | name of the exercise actually done (kept after a deletion) |
| `status` | `planned` or `skipped` (exercise skipped during training; logged sets stay) |
| `note` | note for the exercise |
| `plannedSets[]` | resolved plan per set: `setIndex`, `reps`, `rpe`, `weight` (kg, only weights planned by hand; main lifts derive their weight from 1RM + RPE), `durationSeconds` (target hold), `isAMRAP` (`reps` is then the minimum) |
| `loggedSets[]` | `setIndex`, `reps`, `weight` (kg; for `bodyweightPlus` the added weight, 0 = bodyweight only), `rpe`, `durationSeconds`, `completedAt`, `isSkipped` |
| `dailyForm` | the athlete's answer to the day-form suggestion: `accepted` or `dismissed`; missing while unanswered or never offered (since #1117) |

As in the app, a set counts as **performed** (`isSkipped = false`) when its measure is above 0: the
weight for `loaded`, the duration for `target = time`, else the reps. Planned weights refer to the
*planned* exercise; after a swap to an exercise with a different `load` they don't carry over.

## Rides

Version 1 defines the structure for rides. Since #446 the app writes ride days with
`sessionType = "cycling"` and the planned part of `cycling`, since #448 also with `cycling.result` for
ridden sessions, and since #449 with the readings of the Bluetooth devices (`source = "trainer"`).
Code: `InterchangeCyclingSession`, `InterchangeRidePlan`.

**Day:** `sessionType` is `"strength"` or `"cycling"`. A day is either a strength or a ride session;
with `"cycling"`, `exercises` is empty and the day carries `cycling`.

All values are absolute (watts, rpm, beats per minute), times in seconds, ranges as `[min, max]`.

**Plan:** `cycling`

| Field | Type | Meaning |
|---|---|---|
| `name` | String | name of the session |
| `segments[]` | Array | planned segments in order |
| `segments[].name` | String | |
| `segments[].seconds` | Int > 0 | duration |
| `segments[].mode` | `"erg"` \| `"free"` | `erg`: the trainer holds the power (`ergWatts`, else the middle of `power`); `free`: the rider controls it. Plan segments under about 30 s as `free`: ERG needs a few seconds until the power settles |
| `segments[].power` | `[minW, maxW]`? | power range, required for `erg` |
| `segments[].ergWatts` | Int? | ERG target; missing = middle of `power` |
| `segments[].cadence` | `[minRpm, maxRpm]`? | cadence range |
| `segments[].heartRate` | `[minBpm, maxBpm]`? | heart-rate range |
| `segments[].note` | String? | |
| `segments[].heartRateHold` | Bool? | since #936, only `true`: the trainer held the heart rate in `heartRate` (a library ride's segment with `heartRateHold`), starting at `ergWatts`; its steps are in `result.formChanges` |
| `templateId` | String? | since #463: the day plans a template from `rideTemplates`; before the start `segments` is then empty |
| `scalePercent` | Int? | since #463: adjustment of all the template's values in percent (−20 … +10) |
| `result` | Object? | only for a ridden session, missing otherwise |
| `resultKept` | Bool? | since #638 only present (`true`) on a reopened or skipped session that keeps its saved result for the next finish; `result` is missing then, but a week plan can't move the day |
| `origin` | `"free"` \| `"library"`? | since #856, export only (an import ignores it), only with `result`: a session started on the Ride tab, as a free ride or a library ride started right away; missing for a planned ride. A free ride is compared with nothing |
| `unitKey` | String? | since #856, export only (an import ignores it), only with `result`: 16 hex digits, the first 8 bytes of SHA-256 over the app's comparison key of the session (`template:<first template of the lineage>\|<segment seconds>` or `plan:<name in lower case>\|<segment seconds>`, see "Interval library" below). Rides with the same `unitKey` are the same workout; missing for a free ride and a session whose structure isn't known |

**Result:** `cycling.result`

| Field | Type | Meaning |
|---|---|---|
| `startedAt`, `finishedAt` | Date (ISO 8601) | start and end |
| `durationSeconds` | Number | ridden duration |
| `source` | `"trainer"` \| `"manual"` | recorded in the app with devices (trainer, pedals or just a heart-rate strap) or entered by hand afterwards |
| `powerSource` | `"pedals"` \| `"trainer"`? | where the power values come from: power-meter pedals or smart trainer |
| `cadenceSource` | `"pedals"` \| `"trainer"`? | where the cadence values come from |
| `rpe` | Number? | effort 1–10 ("How hard was it?", since #473 also after the ride) |
| `note` | String? | since #473: the rider's note after the ride |
| `avgPower` | Number? | mean power (W); missing for a manual entry without a power value |
| `normalizedPower`, `maxPower` | Number? | W |
| `kilojoules` | Number? | work done |
| `avgCadence` | Number? | rpm |
| `avgHeartRate`, `maxHeartRate` | Number? | beats per minute |
| `segments[]` | Array | per planned segment: `index` (position in `cycling.segments`), `actualSeconds`, `skipped` (Bool), `modeUsed` (`"erg"` \| `"free"` \| `"mixed"`)? (what was actually ridden, e.g. `mixed` or `free` when ERG was overridden), `avgPower`?, `avgCadence`?, `avgHeartRate`?, `timeInTarget` { `power`?, `cadence`?, `heartRate`? } as the share 0–1 of time in the target range (since #936 a segment with `heartRateHold` has no `power` share: its watts followed the heart rate; since #847 a power target planned as one value counts with ±5 %, at least ±5 W; the first 5 s of power or 3 s of cadence of the segment are left out, and each later second counts with the mean of its last 3 s after that start; since #1059 a power second outside the band counts in part, less the farther it lies, and not at all 10 % of the target, at least 10 W, beyond the band, so `power` is the mean credit; an interval counts as in target from 0.9), `balanceLeft`? (since #495, as for the result) |
| `samples` | Object? | raw data: `intervalSeconds` (10), `power`, `cadence`, `heartRate`, each an array of Int or `null` (gap) |
| `formChanges` | Array? | since #468: changes of the day's form adopted during the ride, each with `segmentIndex` (it applies from this segment), `atSecond` (ridden second) and `percent` (e.g. `-5`); missing without a change. `segments` shows the watts without this change. Since #852 also the steps of the heart-rate brake: `percent` 0 and `watts` (e.g. `-5`, or `5` back up), which move the targets of segment `segmentIndex` alone; their sum per segment is the cut in force. Since #936 the same for the steps of the heart-rate hold in a segment with `heartRateHold` (also upward, above the start target). Since #1144 also the efforts the athlete moved by hand during the ride: `percent` 0, `effortPercent` (e.g. `-10`, `5`, or `0` back to the plan) and `effortSegments` (the running and every later effort at that moment); from `atSecond` on the power targets of those segments stand at that percentage of the plan. The last change that names a segment counts, they don't add up, and recoveries stay |
| `decouplingPercent` | Number? | since #468: decoupling of heart rate and power (Pa:HR) over the work seconds (intervals, else the whole ride), first against second half in percent; positive = heart rate rose at the same power. Missing with less than 2 min of power and heart rate |
| `bests` | Object? | since #469: best mean power of the ride in W: `fiveSecondsWatts`, `oneMinuteWatts`, `fiveMinutesWatts`, `twentyMinutesWatts` (each Int?, missing for a shorter ride); missing without recorded power |
| `balanceLeft` | Number? | since #495: the left leg's share of the power in percent (e.g. 49.2 = 49 / 51), only seconds with pedaling; only with dual-sided power-meter pedals, missing otherwise |
| `work` | Object? | since #856, export only (an import ignores it): the figures over the work seconds (as for `decouplingPercent`: the intervals, segments whose power target, as ridden but before efforts moved by hand, reaches 90 % of the hardest one's, else the whole ride), from the 1 Hz recording: `power` (mean W), `heartRate` (mean bpm), `cadence` (mean rpm while pedaling), `wattsPerBeat` (power ÷ heart rate over the work seconds with both, 3 decimals, missing below 2 min), `heartRateRecovery` (mean drop in bpm in the minute after each interval), `cadenceFades` (only `true`: the cadence fell by at least 5 rpm from the first to the last third). Each is missing when the recording lacks it; `work` is missing for a manual entry. Rules: `calculation-rules.md` › "Figures" |

Optional fields are missing when no sensor delivered them. A manual entry
(`source = "manual"`, since #448) holds `startedAt`/`finishedAt`, `durationSeconds`, per segment `index`, `actualSeconds` and
`skipped`, and the entered values `avgPower`, `avgHeartRate` and `rpe` where present. A recorded ride
(`source = "trainer"`, since #449) also has the measured figures, per segment the means and
`timeInTarget`, and `samples` as 10-second means of the 1 Hz recording; the time axis is the ridden
time without pauses. `modeUsed` (since #450) says how the trainer actually rode the segment: `erg`
throughout at target power, `free` without, `mixed` partly, e.g. after the ERG | Free switch or when
another app held the trainer; it is missing for a manual entry and for rides from before #450.
`result` only appears on a done day (`status = "completed"`).

**Profile (since #462):** `profile.power` is the athlete's power profile with `sprintWatts`
(about 5 s), `anaerobicWatts` (anaerobic capacity, about 1 min), `mapWatts` (maximal aerobic power,
about 5 min), `thresholdWatts` (threshold power/FTP, about 60 min) and `testedAt` (date of the test).
`profile.maxHeartRate` (Int?) is the maximum heart rate. Both are missing until the athlete enters
them. The app derives the zones of the ride view from them: power from the FTP (Z1 < 55 %,
Z2 55–75 %, Z3 75–90 %, Z4 90–105 %, Z5 105–120 %, Z6 > 120 %), heart rate from the max HR
(Z1 < 60 %, Z2 60–70 %, Z3 70–80 %, Z4 80–90 %, Z5 > 90 %). The formerly reserved `ftpWatts` is gone.

**Day's form (since #462):** before a ride, the athlete can set the day's form in percent
(−10 … +10 %). `result.scaling` records what was ridden with: `overallPercent` (all values),
`sprintPercent`, `anaerobicPercent`, `mapPercent`, `thresholdPercent`, and under `profile` and
`maxHeartRate` the profile values at the start. For segments with absolute watts only `overallPercent`
applies; the watts are multiplied by it and rounded to 5 W. `segments[]` shows the plan as written,
`timeInTarget` and `modeUsed` refer to the scaled targets. `scaling` is missing for rides from
before #462.

**Interval library (since #463):** `rideTemplates[]` lists every template a plan may use as
`templateId`: first the built-in ones, then the athlete's own (id `custom-…`, saved from a ridden day
or brought by a plan). Each template has `id`, `name`, `category`, `note`? and `segments[]` with `name`,
`seconds`, `mode`, `power` { `reference` (`sprint` | `anaerobic` | `map` | `threshold`),
`lowerPercent`, `upperPercent` }?, `cadence` { `lower`, `upper` }? in rpm, `heartRatePercent`
{ `lower`, `upper` }? in % of the max HR or, since #631 with `heartRateReference`
`thresholdHeartRate`, of the LTHR, and `note`?, and since #856 `basedOn`? on an own template that is a
variant of another one. The format is the same as `rideTemplates` in the plan
(`plan-v1.md`). Two rides of templates are the same workout when their templates share a lineage
(`basedOn` followed to its first template) and their segments have the same count, order and
seconds; the rest (names, cadence, heart rate, power percentages, ERG or free) doesn't count
(`plan-v1.md` › "Comparing rides"). The app's history and comparisons follow this rule. A ride day with `templateId` only gets its watts at the start: profile × (1 +
`scalePercent`/100) × day's form (an older export's cycle `rideScalePercent` added), rounded to 5 W; after that they
are in `segments` like for any ride. A built-in template's name never changes; at most a built-in
template disappears.

**Rides from the Ride tab (since #464):** a free ride or a library session started right away becomes
a ride day on the day of the ride, in the running block on the ride track; without a running block in
a closed block "Free rides". A free ride has no plan: its segments are created on saving from the
settings during the ride, one segment per setting, "Free ride 1", "Free ride 2" …, in ERG with
`ergWatts` and `power` = [W, W], in Free mode with `mode = "free"` and the resistance as `note`
("Resistance 30 %").

Example of a ridden day (one entry in `days[]`, `samples` shortened):

```json
{
  "cycling" : {
    "name" : "Sweet Spot 3×8",
    "result" : {
      "avgCadence" : 89,
      "avgHeartRate" : 138,
      "avgPower" : 201,
      "cadenceSource" : "trainer",
      "durationSeconds" : 2700,
      "finishedAt" : "2026-11-05T07:45:20.000+01:00",
      "kilojoules" : 543,
      "maxHeartRate" : 162,
      "maxPower" : 312,
      "normalizedPower" : 214,
      "powerSource" : "pedals",
      "rpe" : 7,
      "samples" : {
        "cadence" : [
          84,
          88,
          null,
          90
        ],
        "heartRate" : [
          102,
          108,
          111,
          114
        ],
        "intervalSeconds" : 10,
        "power" : [
          118,
          135,
          null,
          142
        ]
      },
      "segments" : [
        {
          "actualSeconds" : 600,
          "avgCadence" : 90,
          "avgHeartRate" : 118,
          "avgPower" : 141,
          "index" : 0,
          "modeUsed" : "free",
          "skipped" : false,
          "timeInTarget" : {
            "cadence" : 0.88,
            "power" : 0.92
          }
        },
        {
          "actualSeconds" : 1500,
          "avgCadence" : 88,
          "avgHeartRate" : 152,
          "avgPower" : 238,
          "index" : 1,
          "modeUsed" : "mixed",
          "skipped" : false,
          "timeInTarget" : {
            "heartRate" : 0.81,
            "power" : 0.97
          }
        },
        {
          "actualSeconds" : 600,
          "avgCadence" : 90,
          "avgHeartRate" : 131,
          "avgPower" : 150,
          "index" : 2,
          "modeUsed" : "free",
          "skipped" : false,
          "timeInTarget" : {}
        }
      ],
      "source" : "trainer",
      "startedAt" : "2026-11-05T07:00:12.000+01:00"
    },
    "segments" : [
      {
        "cadence" : [
          85,
          95
        ],
        "mode" : "free",
        "name" : "Warm-up",
        "power" : [
          120,
          160
        ],
        "seconds" : 600
      },
      {
        "ergWatts" : 238,
        "heartRate" : [
          145,
          160
        ],
        "mode" : "erg",
        "name" : "Sweet Spot",
        "note" : "relaxed upper body",
        "power" : [
          230,
          245
        ],
        "seconds" : 1500
      },
      {
        "mode" : "free",
        "name" : "Cool-down",
        "seconds" : 600
      }
    ]
  },
  "date" : "2026-11-05T00:00:00.000+01:00",
  "durationSeconds" : 2700,
  "exercises" : [],
  "id" : "DA100001-0000-4000-8000-000000000003",
  "iterationIndex" : 0,
  "note" : "",
  "performedSetCount" : 0,
  "sessionType" : "cycling",
  "sortOrder" : 2,
  "status" : "completed",
  "tonnageKg" : 0
}
```

## Annotated example

An active block with one week: day 1 is trained, with a squat with an AMRAP set, a lat pulldown swapped
for pull-ups during training (`bodyweightPlus`, +10 kg), and a skipped plank (`target = time`). Day 2
is still planned, so it has no time fields. The tonnage 1680 kg = 140 × 5 + 140 × 7; the pull-ups add
nothing as `bodyweightPlus`. The 1RM history shows an entered and an adopted estimated value.

```json
{
  "appVersion" : "1.4 (52)",
  "blocks" : [
    {
      "createdAt" : "2026-10-26T19:12:03.000+01:00",
      "cycles" : [
        {
          "accessoryProgression" : {
            "config" : {
              "repsDelta" : 0,
              "rirDelta" : 0,
              "setsDelta" : 0,
              "weightDeltaAbsolute" : 2.5
            },
            "type" : "moreWeight"
          },
          "days" : [
            {
              "averageSetGapSeconds" : 154.5,
              "date" : "2026-11-02T00:00:00.000+01:00",
              "durationSeconds" : 3720,
              "exercises" : [
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
                  "exerciseName" : "Squat",
                  "id" : "E5E10001-0000-4000-8000-000000000001",
                  "loggedSets" : [
                    {
                      "completedAt" : "2026-11-02T18:09:02.000+01:00",
                      "isSkipped" : false,
                      "reps" : 5,
                      "rpe" : 7.5,
                      "setIndex" : 0,
                      "weight" : 140
                    },
                    {
                      "completedAt" : "2026-11-02T18:13:20.000+01:00",
                      "isSkipped" : false,
                      "reps" : 7,
                      "rpe" : 9,
                      "setIndex" : 1,
                      "weight" : 140
                    }
                  ],
                  "note" : "",
                  "plannedSets" : [
                    {
                      "isAMRAP" : false,
                      "reps" : 5,
                      "rpe" : 7.5,
                      "setIndex" : 0
                    },
                    {
                      "isAMRAP" : true,
                      "reps" : 5,
                      "rpe" : 9,
                      "setIndex" : 1
                    }
                  ],
                  "sortOrder" : 0,
                  "status" : "planned"
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000003",
                  "exerciseName" : "Pull-Up",
                  "id" : "E5E10001-0000-4000-8000-000000000002",
                  "loggedExerciseId" : "C0FFEE00-0000-4000-8000-000000000002",
                  "loggedSets" : [
                    {
                      "completedAt" : "2026-11-02T18:15:55.000+01:00",
                      "isSkipped" : false,
                      "reps" : 8,
                      "rpe" : 8,
                      "setIndex" : 0,
                      "weight" : 10
                    }
                  ],
                  "note" : "Lat pulldown taken",
                  "plannedSets" : [
                    {
                      "isAMRAP" : false,
                      "reps" : 8,
                      "rpe" : 8,
                      "setIndex" : 0,
                      "weight" : 60
                    }
                  ],
                  "sortOrder" : 1,
                  "status" : "planned"
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000004",
                  "exerciseName" : "Plank",
                  "id" : "E5E10001-0000-4000-8000-000000000003",
                  "loggedSets" : [
                    {
                      "isSkipped" : true,
                      "reps" : 0,
                      "setIndex" : 0,
                      "weight" : 0
                    }
                  ],
                  "note" : "",
                  "plannedSets" : [
                    {
                      "durationSeconds" : 60,
                      "isAMRAP" : false,
                      "reps" : 0,
                      "rpe" : 0,
                      "setIndex" : 0
                    }
                  ],
                  "sortOrder" : 2,
                  "status" : "skipped"
                }
              ],
              "id" : "DA100001-0000-4000-8000-000000000001",
              "iterationIndex" : 0,
              "note" : "Knee slightly irritated",
              "performedSetCount" : 3,
              "sessionType" : "strength",
              "setGapSampleCount" : 2,
              "sortOrder" : 0,
              "startedAt" : "2026-11-02T18:02:10.000+01:00",
              "status" : "completed",
              "timeToFirstSetSeconds" : 412,
              "tonnageKg" : 1680
            },
            {
              "date" : "2026-11-04T00:00:00.000+01:00",
              "exercises" : [],
              "id" : "DA100001-0000-4000-8000-000000000002",
              "iterationIndex" : 0,
              "note" : "",
              "performedSetCount" : 0,
              "sessionType" : "strength",
              "sortOrder" : 1,
              "status" : "planned",
              "tonnageKg" : 0
            }
          ],
          "id" : "C1C10001-0000-4000-8000-000000000001",
          "isRoot" : true,
          "iterations" : 1,
          "name" : "Week 1",
          "progression" : {
            "config" : {
              "repsDelta" : 0,
              "rirDelta" : -0.5,
              "setsDelta" : 0,
              "weightDeltaAbsolute" : 0
            },
            "type" : "moreWeight"
          },
          "sortOrder" : 0
        }
      ],
      "id" : "B10C0001-0000-4000-8000-000000000001",
      "isArchived" : false,
      "name" : "Autumn strength",
      "plannedOneRepMaxes" : [
        {
          "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
          "valueKg" : 175
        }
      ],
      "startDate" : "2026-11-02T00:00:00.000+01:00",
      "status" : "active",
      "trainingWeekdays" : [
        2,
        4,
        6
      ]
    }
  ],
  "exercises" : [
    {
      "catalogKey" : "capy.exercise.squat",
      "categoryName" : "Main Lifts",
      "id" : "C0FFEE00-0000-4000-8000-000000000001",
      "kind" : "main_lift",
      "load" : "loaded",
      "muscleShares" : {
        "glutes" : 0.3,
        "lower_back_erectors" : 0.2,
        "quads" : 0.5
      },
      "name" : "Squat",
      "target" : "reps"
    },
    {
      "catalogKey" : "capy.exercise.pull-up",
      "categoryName" : "Back",
      "id" : "C0FFEE00-0000-4000-8000-000000000002",
      "kind" : "accessory",
      "load" : "bodyweightPlus",
      "muscleShares" : {
        "biceps" : 0.2,
        "lats_upper_back" : 0.8
      },
      "name" : "Pull-Up",
      "target" : "reps"
    },
    {
      "categoryName" : "Back",
      "id" : "C0FFEE00-0000-4000-8000-000000000003",
      "kind" : "accessory",
      "load" : "loaded",
      "muscleShares" : {
        "lats_upper_back" : 1
      },
      "name" : "Lat Pulldown",
      "target" : "reps"
    },
    {
      "categoryName" : "Core",
      "id" : "C0FFEE00-0000-4000-8000-000000000004",
      "kind" : "accessory",
      "load" : "bodyweight",
      "muscleShares" : {
        "core" : 1
      },
      "name" : "Plank",
      "target" : "time"
    }
  ],
  "exportedAt" : "2026-11-22T18:04:31.250+01:00",
  "format" : "capybara.export",
  "formatVersion" : 1,
  "oneRepMaxHistory" : [
    {
      "effectiveDate" : "2026-10-01T08:00:00.000+02:00",
      "id" : "5A0E0001-0000-4000-8000-000000000001",
      "values" : [
        {
          "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
          "source" : "entered",
          "valueKg" : 175
        }
      ]
    },
    {
      "effectiveDate" : "2026-11-02T19:10:00.000+01:00",
      "id" : "5A0E0001-0000-4000-8000-000000000002",
      "values" : [
        {
          "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
          "source" : "projected",
          "valueKg" : 182.5
        }
      ]
    }
  ],
  "profile" : {
    "createdAt" : "2026-03-01T09:15:00.000+01:00",
    "id" : "0B7E1C5A-2D4F-4E8A-9C3B-6A1D2E3F4A01",
    "name" : "Alex"
  },
  "unitPreference" : "kg"
}
```

The same file is a fixture in
`Packages/CapybaraTraining/Tests/CapybaraTrainingTests/InterchangeExportFixture.swift`
(`InterchangeExportFixture.documentationExample`, the ride example above as
`InterchangeExportFixture.cyclingDayExample`) and is decoded there.
