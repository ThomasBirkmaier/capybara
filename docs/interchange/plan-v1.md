# Plan format `capybara.plan`, version 1

Claude plans a complete block with the athlete and writes it as a file. Capybara checks the file
strictly, shows a preview and, after confirmation, creates a new block from it in the **Planning
tab** (issue #442). It builds on the export from #441 (`docs/interchange/export-v1.md`): the same
exercise ids, the same raw values, kg, ISO 8601. With `kind`, the same file also carries a week plan
(`"week"`, #518, see "Week plan"), past training from old records (`"history"`, #590, see
"History"), the sets of a hand-filled weekly sheet (`"log"`, #589, see "Training sheet"), the
athlete's focus (`"focus"`, #658, see "Focus") or a change to the running block
(`"revision"`, #762, see "Adjusting the running block").

Code: `Packages/CapybaraTraining/Sources/CapybaraTraining/Interchange/`
(`InterchangePlan` = value types + decoder, `InterchangePlanValidator` = rules,
`InterchangePlanImporter` = creating, `InterchangePlanSummary` = preview).

## Ways into the app

- **Exchange folder** (Mac, Claude Desktop): a file `*.capyplan` or `*.capyplan.json` in `Plans/`
  of the folder from Settings › Claude exchange (since #625; a plan still lying loose in the folder
  itself is moved to `Plans/` first, `export-v2.md` › "Folder structure"). Capybara looks for it
  when the app comes to the foreground, when Settings › Claude exchange opens and when the Today tab
  is pulled down (#729) (not during a running session), and always offers **one** plan, the first by
  file name.
- **"Open in Capybara"** (iPhone: Claude app, Files app, AirDrop): a file type of its own,
  `.capyplan` (JSON content).
- **Settings › Claude exchange**: "Import plan…" (file picker) or "Paste plan from clipboard" — on
  the iPhone, Claude simply writes the plan out as text and the athlete copies it.

**Whom the plan is for (since #579):** A plan in `Plans/` is for the own profile, a plan in
`Athletes/<Name>/Plans/` for that coached athlete (`export-v2.md`); the app checks it against that
athlete's exercises, 1RMs and blocks and creates the block for them. A plan for a coached athlete
must carry their `profile.id` as `athleteId`; without it or with another id it is rejected
(`athleteMissing`, `wrongAthlete`). A plan for the own profile may leave out `athleteId` (all plans
from before #579 look like that) but must not carry someone else's id. An opened or pasted plan is
for the athlete `athleteId` names, without `athleteId` for the own profile. The preview names a
coached athlete at the top ("For Anna"). Rejected and imported files move to `Imported/` or
`Rejected/` in the `Plans/` they lay in.

What happens to a folder file afterwards:

| Outcome | File |
|---|---|
| "Create block" | moves to `Plans/Imported/` |
| rejected (errors) | moves to `Plans/Rejected/`, next to it `<file>.errors.txt` with all messages |
| "Discard" | stays; offered again only after a real return from the background |
| unreadable (not JSON, cut off, not yet downloaded from iCloud) | stays, is skipped and tried again after the next return from the background; the next file is offered all the same |

Only files with schema or content errors move to `Plans/Rejected/`. Files of the same name in
`Imported/`/`Rejected/` are never overwritten (timestamp prefix). Importing the same plan a second
time creates a second block — no overwriting. An existing block is changed by a week plan (see "Week
plan"), a revision (see "Adjusting the running block") and a plan that replaces a block that hasn't
begun (see below).

## What the import creates

- First the **new exercises** (`newExercises`) as the athlete's own exercises in the library,
  without `catalogKey`, editable as usual afterwards. Variations are created after their base.
- Then the **block** — unlike "New Block" not a draft but **scheduled** right away (#574), because
  the plan is written out to the end: it waits for its first day and runs from that day. Start date
  = date of the first plan day, weekdays from `block.trainingWeekdays`.
- **Every week becomes a cycle** with one iteration and no progression, name = `weeks[].name`
  (empty → `W1`, `W2`, …). The first week is the root cycle.
- Every day gets its date (start of day) and its note. The **block note** goes before the first
  day's note (a block has no note field of its own).
- Every exercise becomes a slot with all its set rows (`SetPlan`). The exercise's base values come
  from the first set.
- **Starting 1RMs apply only to this block**: as when it is created by hand, the block freezes the
  1RMs that apply on its start date, and `startOneRepMaxes` overrides them. The 1RM history in
  Settings stays unchanged.
- **Exercise adjustments** (`exerciseAdjustments`, since #603) give the named variations a new 1RM
  factor and, since #862, any lifting exercise a new systemic load or new muscle shares. They apply
  from the import, also for the rest of a running block.
- Everything is created in **one** save. If anything fails, everything is discarded — no half
  block, no orphaned exercise. Logged data is never touched.

### Replacing an existing block (since #720)

A revised plan for a block that is already in the app replaces its content instead of creating a
second block:

- **Only as long as the block hasn't begun**: it is open (draft, scheduled or even already due), no
  day is done, skipped or started, no exercise done or skipped, no set logged, no ride has a result.
  The app checks this again on confirmation, and also that no session of the block is running.
- **Replaced** are weeks, days, exercises, sets, ride days, the block 1RMs (as on creation, from the
  1RMs on the new start date plus `startOneRepMaxes`), the block note, name, start date and
  `trainingWeekdays`. **Kept** are the block id, its place in the list, its creation date and its
  state: a draft stays a draft, a scheduled block stays scheduled. A day with the same date and the
  same kind (strength or ride) keeps its calendar event; the app deletes the events of days that
  go.
- `newExercises`, `rideTemplates` and `exerciseAdjustments` work as on creation. Everything in one
  save, all or nothing.
- **Which block:** with `replacesBlockId`, exactly that one; the preview then offers only "Update
  block". Without the field, the check looks for a block that hasn't begun with the same name and
  the same first day, otherwise the only block that hasn't begun that the plan overlaps; the preview
  then offers "Update existing block instead" next to "Create block". If the plan overlaps several
  such blocks, there is only a warning (`replaceAmbiguous`).
- The preview shows old → new per week and day: exercises added, removed or changed (sets × reps
  @ RPE, kg), a changed note or ride, new and removed days, changed starting 1RMs. Days are paired
  within their week by date and kind, exercises within the day by name.
- `validate_plan` (MCP) names the block under `summary.replaces` (`blockId`, `block`, `explicit`).
- `load_block` (MCP, since #1140) writes such a block as this plan, with `replacesBlockId`, its
  frozen main-lift 1RMs as `startOneRepMaxes` and every week written out, so Claude changes single
  days with `patch_plan` instead of writing the block again.

## Ground rules

- Weights in **kg**, points in time (`createdAt`, `basedOnExportAt`) **ISO 8601 with time zone**
  (as in the export, e.g. `2026-12-07T18:04:31.250+01:00`; `Z` and values without milliseconds work
  too).
- **Day dates** (every `date` field of a day, in all plan kinds): preferably plain `yyyy-MM-dd`
  (`2026-12-07`). A full ISO 8601 value works too; then the written date counts, not the offset and
  not the iPhone's time zone (`2026-12-07T00:00:00+02:00` is 7 December). Since review M6.
- **Start times** (since #942): a day's optional `startTime` in block plans, week plans and
  revisions, `"HH:mm"` on a 24-hour clock (`"07:15"`, `"18:30"`, 00:00 to 23:59), read on the iPhone's
  clock on the written day. It is kept apart from `date`: a time inside `date` still counts for
  nothing. Anything else (`"24:00"`, `"7:30"`, `"18:5"`) rejects the whole plan (`invalidStartTime`).
  The session shows it in the app and "Add to Calendar" / "Add week to calendar" puts it there at that
  time instead of the chosen one; entries already in the calendar keep their time. Sessions the app
  adds or copies itself (Add week, Create weeks, repeating a block) get none, and moving a missed
  session to today drops it.
- Optional fields may be missing. Unknown fields are ignored.
- Enum values are the raw values from the export (`kind` = `main_lift`, `variation`, `accessory`,
  `warm_up`, `mobility`, `stretch`, `rehab`; `target` = `reps` | `time`; `load` = `loaded` |
  `bodyweight` | `bodyweightPlus`).
- An exercise is referenced **either** by `exerciseId` (id of an existing exercise from the export)
  **or** by `newExerciseKey` (key from `newExercises`) — exactly one of the two.

## Structure

### Header

| Field | Type | Meaning |
|---|---|---|
| `format` | String | always `"capybara.plan"` |
| `formatVersion` | Int | `1` |
| `createdAt` | Date? | time of creation |
| `createdBy` | String? | free text, e.g. `"Claude"` |
| `basedOnExportAt` | Date? | `exportedAt` of the export the plan was made from (since export v2: of the context file `capybara-context.json`) |
| `athleteId` | UUID? | since #579: `profile.id` from the context file of the athlete the plan is for; required for a coached athlete, optional for the own profile |
| `replacesBlockId` | UUID? | since #720: `id` of an existing block from the export that this plan replaces as long as it hasn't begun; see "Replacing an existing block" |
| `block` | Object | see below |
| `newExercises` | Array? | new exercises, see below |
| `rideTemplates` | Array? | new ride templates for the athlete's own interval library, see "Ride days from the library" |
| `weeks` | Array | weeks in chronological order |
| `exerciseAdjustments` | Array? | since #603: new 1RM factors for existing variations, see below |

### `block`

| Field | Type | Meaning |
|---|---|---|
| `name` | String | block name, not empty |
| `note` | String? | reasoning and goal of the block → note of the first day |
| `trainingWeekdays` | [Int] | calendar weekdays, 1 = Sunday … 7 = Saturday; every strength day must fall on one of these weekdays, at most once per weekday per week; they also apply to cycles added later in the app ("Add cycle"). Ride days are free of them |
| `startOneRepMaxes` | Array? | frozen block 1RMs: `exerciseId` **or** `newExerciseKey`, plus `valueKg` (> 0); main lifts (`main_lift`) only |

### `newExercises[]`

| Field | Type | Meaning |
|---|---|---|
| `key` | String | local key, unique, without spaces at the edges |
| `name` | String | display name; must not equal an existing exercise (ignoring case) |
| `kind` | String | kind, see above |
| `target` | String? | missing = the kind's default (`stretch` → `time`, otherwise `reps`) |
| `load` | String? | missing = the kind's default (main lifts, variations, accessories `loaded`, otherwise `bodyweight`) |
| `muscleShares` | Object? | muscle group → share, sum 1 (± 0.01), every share > 0; keys as in the export (`chest`, `shoulders`, `triceps`, `biceps`, `forearms`, `lats_upper_back`, `lower_back_erectors`, `traps_neck`, `core`, `quads`, `hamstrings`, `glutes`, `calves`) |
| `categoryName` | String? | name of an existing category (`categoryName` from the export, ignoring case); missing or unknown = no category (unknown gives a warning) |
| `oneRepMaxBaseExerciseId` / `oneRepMaxBaseNewExerciseKey` | String? | `variation` only: exactly one — the base main lift, existing or new |
| `oneRepMaxFactor` | Number? | `variation` only, required, 0.3–1.5: effective 1RM = base 1RM × factor |
| `systemicLoad` | Number? | since #862, main lifts, variations and accessories only, 0.05–1.0: systemic load per hard set from the rubric in `calculation-rules.md`; missing = inherited (a variation its base's value, else the kind's default: main lift 0.9, variation 0.85, accessory 0.2) |

### `exerciseAdjustments[]` (since #603)

This is how variations adapt to the athlete over time: if the athlete keeps managing more or less on
a variation than base 1RM × factor says, Claude suggests a new factor. The preview shows it as "old →
new" with the reason; it is adopted with the plan. A block plan and a week plan can carry the
section, a week plan also **only** it, and so can a revision (#762).

Since #862 an entry can also give an exercise a new **systemic load** or new **muscle shares**: the
values don't adapt on their own, Claude suggests them from the athlete's data (e.g. the first working
set of the next session regularly feels harder than planned after this exercise) and the athlete
confirms them in the preview. An entry carries at least one of the three values; the others stay.

| Field | Type | Meaning |
|---|---|---|
| `exerciseId` | UUID | an existing exercise; for `oneRepMaxFactor` one with `kind = variation` and a base (`baseExerciseId` in the export) |
| `oneRepMaxFactor` | Number? | new factor, 0.3–1.5: effective 1RM = base 1RM × factor |
| `systemicLoad` | Number? | since #862: new systemic load per hard set, 0.05–1.0; main lifts, variations and accessories only. On a main lift it also moves its variations that inherit it |
| `muscleShares` | Object? | since #862: the new muscle shares, replacing the old ones entirely; rules as in `newExercises` (at least one share) |
| `reason` | String | required: what the suggestion rests on, e.g. "5 sets at RPE 8 in 3 weeks, e1RM 104 kg on average = 0.87 × bench" |

The values belong to the exercise and have no history: they apply everywhere from the import, also
for the remaining days of the running block and for the statistics of past weeks; logged sets stay
as they are. New variations
(`newExercises`) get their factor right there, not here. Main lifts have no factor (they have a 1RM
of their own).

**When a suggestion makes sense** (rule for Claude): only from at least 4 reliable sets (RPE ≥ 7,
1–8 reps) from at least 2 weeks, only for a deviation of more than 0.03 from the current factor,
rounded to two decimals. The MCP server gives the observed factor per variation in `block_review`
(`variation.observedFactor`).

```json
"exerciseAdjustments" : [
  { "exerciseId" : "C0FFEE00-0000-4000-8000-000000000002", "oneRepMaxFactor" : 0.92,
    "reason" : "6 reliable sets in 3 weeks, e1RM 0.92 × bench press 1RM on average" }
]
```

### `weeks[]` and `days[]`

| Field | Type | Meaning |
|---|---|---|
| `weeks[].name` | String | cycle name, e.g. `"W1"` or `"Deload"` |
| `weeks[].rideScalePercent` | Int? | retired since #1062: a week no longer scales its rides, so anything other than `0` or missing is refused (`weekRideScaleRetired`). Give each ride day its own `scalePercent` instead (e.g. a deload ride `-10`); a ride that should not rise gets none |
| `weeks[].deload` | Bool? | since #516: `true` marks a deload week, `false` a normal one; the Progress tab and the export read it instead of guessing from name or volume. Missing means a normal week, but in a plan that marks no week at all the app guesses deloads from the name or a light volume |
| `weeks[].days[]` | Array | days of the week |
| `date` | Date | training day; ascending across the whole block. At most one strength day and one ride day per calendar day |
| `note` | String? | note for the day |
| `startTime` | String? | since #942: the session's start time, `"HH:mm"` (see "Ground rules"); missing or `""` = none |
| `sessionType` | String? | `"strength"` or `"cycling"`. If missing, the day is a ride day if it carries `cycling`, otherwise a strength day |
| `exercises[]` | Array | exercises in order: `exerciseId` or `newExerciseKey`, `note`?, `sets[]`; strength days only |
| `cycling` | Object | ride days only: either `name` and `segments[]` like the planned part of `cycling` in `export-v1.md` › "Rides" (absolute watts), or `templateId` (+ `scalePercent`?) from the interval library, see below. A `result` is ignored (warning), the day starts as planned |

**Ride days** (since #446) run on a lane of their own: they need no weekday from `trainingWeekdays`
and may fall on the same calendar day as a strength day (the app then lists the strength day
first). "Add cycle" later moves a ride day by whole weeks, so it keeps its weekday.

```json
{
  "date" : "2026-12-12T00:00:00.000+01:00",
  "sessionType" : "cycling",
  "cycling" : {
    "name" : "Threshold 3 × 8",
    "segments" : [
      { "name" : "Warm-up", "seconds" : 600, "mode" : "free", "power" : [140, 170] },
      { "name" : "Threshold 1", "seconds" : 480, "mode" : "erg", "power" : [250, 270], "cadence" : [88, 95] },
      { "name" : "Recovery", "seconds" : 240, "mode" : "free", "power" : [120, 150] }
    ]
  }
}
```

### Ride days from the library (since #463)

Instead of writing out watts, a ride day can name a template from the **interval library**. Its
targets are relative to the power profile (e.g. "95–100 % FTP"); the app converts them to watts only
at the start: profile × (1 + `scalePercent`/100) × daily form, rounded to 5 W. That way a new
profile and the daily form always apply without the plan being rewritten. Since #1062 the
percentage belongs to the ride alone (a week's `rideScalePercent` is refused): progress a ride by
raising its own `scalePercent` from week to week, and leave a ride whose watts were agreed without
one. A block still carrying a week's percentage from before #1062 had it moved into its rides once,
with the same watts.

Since #1062 `validate_plan` (MCP) lists every ride of the plan under `summary.rides` (columns
`week`, `date`, `name`, `targetW`, `scalePercent`, `lastRiddenDate`, `lastRiddenW`,
`changePercent`): `targetW` is the ride's highest ERG target in watts as the app will ride it
(profile × own percentage, without the daily form), the other three the last ride of the same
workout (`unitKey`, its target with that day's form taken out) and the change against it. Read the watts before saving.

Since MCP 1.61.0 a week plan's check shows the whole week after the plan under `summary.weekAfter`
(columns `date`, `weekday`, `startTime`, `kind`, `name`, `status`, `targetW`, `movedFrom`), and
`summary.pastBlockEnd` names each day moved past the block's last day, with the next block's start.

Since #1075 `validate_plan` adds `summary.context` to a block plan, a revision and a week plan:
the numbers a coach reads before saving, worked out as `calculation-rules.md` › "Planned figures"
says, never a warning. `weeks` (per calendar week the plan touches: `weekStart`, `planWeeks`,
`sessions`, `hardDays`, `heavyLiftDays`, `freeDays`, `strengthLoad`, `rideLoad`, `load`, `vsRecentPercent`),
`recentWeeklyLoad` (the 4 weeks before), `days` (each day the plan writes: `week`, `date`, `kind`,
`name`, `sets`, `hardSets`, `minutes`, `load`, `hard` = `legs`, `ride` or `long`, `heavyLift`; since
MCP 1.63.0 a hard day has heavy legs, a hard ride or a ride of 150 minutes or more, and
`heavyLiftDays` counts the days with a main-lift or variation set at RPE 8 or more, bench too),
`medianSessionMinutes`, `legsAndHardRide` (heavy legs and a hard ride on the same or the next day,
at least one written by the plan: `legsDate`, `legs`, `legsFrom`, `rideDate`, `ride`, `rideFrom`,
`rideDaysAfterLegs`; `…From` is `plan`, `trained` or `planned`), `lastSessions` (`strength`, `ride`:
`date`, `daysBefore` the plan's first day; since MCP 1.61.0 also `plannedStrength`, `plannedRide`: the latest
session of each still planned from today on before the plan's first day, which the plan leaves where it is), for a block plan `oneRepMaxes` (`lift`, `startKg`,
`startFrom`, `estimateKg`, `bandKg`, `differencePercent`, `withinBand`; since MCP 1.62.0 `via`, the
variations that train a main lift, so a lift trained only through one, Sumo for Deadlift, keeps its row;
since MCP 1.63.0 `lastMeasured` and `stale`, true when the lift has no measured day in the last 6 weeks,
with `staleEstimates` naming those lifts; since then a revision has the table too, with `startFrom`
`block`: the block's frozen 1RM, which a revision never changes), and for a block plan and a
revision `mainLiftSets` (`week`, `date`, `lift`, `sets`, `reps`, `rpe`, `kg`, `kind`; since MCP 1.62.0
`countsFor`, the main lift a variation's row counts toward).

| Field in `cycling` | Type | Meaning |
|---|---|---|
| `templateId` | String | id from the export's `rideTemplates` (built-in and own templates) or from this plan's `rideTemplates` |
| `scalePercent` | Int? | adjust all values of this session, −20 to +10 (e.g. `-10` in a recovery week); only with `templateId` |
| `name` | String? | missing or empty = the template's name |
| `segments` | — | **leave out**: the template supplies the segments |

```json
{
  "date" : "2026-12-12T00:00:00.000+01:00",
  "sessionType" : "cycling",
  "cycling" : { "templateId" : "threshold-3x8", "scalePercent" : -5 }
}
```

**New templates** go along under `rideTemplates` (top level). The import puts them into the
athlete's own library (the same id replaces the own template, with a warning and an old → new line
in the preview) before it creates the days, so a day of the plan may already use them. Built-in ids
are off limits. Plans for coached athletes have no ride days and no templates.

| Field | Type | Meaning |
|---|---|---|
| `id` | String | unique, not empty, not a built-in id; suggestion: `custom-…` |
| `name` | String | display name, not empty |
| `category` | String? | `endurance`, `sweetSpot`, `threshold`, `vo2max`, `anaerobic`, `sprint`, `test`, `custom` (missing/unknown = `custom`) |
| `note` | String? | description |
| `basedOn` | String? | since #856: id of the template this one is a variant of — a built-in one, an own one or one in this plan's `rideTemplates`; see "Comparing rides" below. Once set on an own template it never changes |
| `segments[]` | Array | at least one segment |
| `segments[].name` | String | segment name |
| `segments[].seconds` | Int | > 0 |
| `segments[].mode` | String? | `erg` (default) or `free`; `erg` needs `power` |
| `segments[].power` | Object? | `reference` (`sprint`, `anaerobic`, `map`, `threshold`), `lowerPercent`, `upperPercent` (1–400) |
| `segments[].cadence` | Object? | `{ "lower" : 85, "upper" : 95 }` in rpm, absolute |
| `segments[].heartRatePercent` | Object? | `{ "lower" : 65, "upper" : 75 }` in % of `heartRateReference`: 30–100 % of max heart rate, 40–120 % of LTHR |
| `segments[].heartRateReference` | String? | since #631: `maxHeartRate` (default when the field is missing) or `thresholdHeartRate` (LTHR, `profile.thresholdHeartRate` in the export); only together with `heartRatePercent`. At the start of the ride the app converts it to beats with the value from the current profile; if that is missing there, the segment rides without a heart-rate target. For heart-rate targets in MAP and threshold intervals, LTHR is the better reference. |
| `segments[].heartRateHold` | Bool? | since #936: `true` = the app holds the heart rate instead of the watts: it steers the ERG target in 5-W steps so the heart rate stays in `heartRatePercent`. Only with `heartRatePercent` of the LTHR (`heartRateReference: "thresholdHeartRate"`, upper bound at most 94 %), `mode` `erg`, `power` in % of `threshold` up to 75 % as the start target, and at least 1200 seconds; a band narrower than 8 bpm is widened to 8 bpm around its middle at the start. Without an LTHR in the profile the segment rides its start target (warning). `false` = missing. Not allowed in rides written in watts (`cycling.segments`) |
| `segments[].note` | String? | hint for the segment |

```json
"rideTemplates" : [
  {
    "id" : "custom-tempo-2x15", "name" : "Tempo 2 × 15", "category" : "sweetSpot",
    "segments" : [
      { "name" : "Warm-up", "seconds" : 600, "power" : { "reference" : "threshold", "lowerPercent" : 50, "upperPercent" : 65 } },
      { "name" : "Tempo 1", "seconds" : 900, "power" : { "reference" : "threshold", "lowerPercent" : 80, "upperPercent" : 85 }, "cadence" : { "lower" : 85, "upper" : 95 } },
      { "name" : "Recovery", "seconds" : 300, "power" : { "reference" : "threshold", "lowerPercent" : 45, "upperPercent" : 55 } },
      { "name" : "Tempo 2", "seconds" : 900, "power" : { "reference" : "threshold", "lowerPercent" : 80, "upperPercent" : 85 }, "cadence" : { "lower" : 85, "upper" : 95 } },
      { "name" : "Cool-down", "seconds" : 600, "power" : { "reference" : "threshold", "lowerPercent" : 45, "upperPercent" : 55 } }
    ]
  }
]
```

If the profile lacks a segment's reference value (e.g. no MAP entered), the app rides that segment
free without a power target and says so before the start.

**Comparing rides (since #856).** The app compares a ride with the earlier rides of the same
workout (history, comparison with the last ride, block review, progress). Two rides of library
templates are the same workout when their templates share a **lineage** and their segments have the
same **count, order and duration** (seconds). The lineage is `basedOn` followed to its first
template; a template without `basedOn` starts its own. A base that no longer exists still names the
lineage. Nothing else counts: name, category, notes, segment names, cadence and heart-rate targets
and their reference, power percentages and their reference, and `erg` or `free` may all change
without setting rides apart. Changing a duration, adding or removing a segment or reordering
segments starts a **new version**: the app shows its rides apart from the older ones and never
compares the two. Rides written in watts (without `templateId`) are the same workout when their
names (ignoring case and surrounding spaces) and segment durations match.

So to vary a template — say, add a cadence target to a built-in interval session — add an own
template with `basedOn` set to the original's id and the same segment durations; its rides then
continue the original's history. Replacing an own template under its id with the same durations
keeps its history as well. Change a duration only to start a new version on purpose. Example:
`{ "id" : "custom-threshold-3x8-cadence", "name" : "Threshold 3 × 8, high cadence", "basedOn" :
"threshold-3x8", "segments" : [ … ] }` with the seven segments of `threshold-3x8` at the same
seconds and a cadence target on the three work segments.

### `sets[]` (one set)

| Field | Type | Meaning |
|---|---|---|
| `reps` | Int? | required for `target = reps` (1–50); leave out for `target = time` (or 0) |
| `rpe` | Number? | 6–10 in steps of 0.5 (as in the day planner). Left out (or 0): a lighter set, e.g. a ramp-up row before the work sets (#1117). The app doesn't count it among the sets before, so the work sets after it aren't planned lighter for it; not with `isAMRAP` |
| `weight` | Number? | kg, ≥ 0 — see the table below |
| `durationSeconds` | Number? | required (> 0) for `target = time`, otherwise leave out |
| `isAMRAP` | Bool? | "as many as possible", `reps` is then the minimum; not with `target = time` |

**Weight per exercise:**

| Exercise | `weight` |
|---|---|
| main lift (`main_lift`) or variation with a base | **leave out** — the app derives the weight from reps + RPE and the block 1RM. A row without `rpe` instead **requires** its kg (> 0) and comes before every row with an RPE of the exercise |
| `load = loaded` (accessory etc.) | **required**, absolute kg |
| `load = bodyweightPlus` | optional, added weight (0 or missing = bodyweight only) |
| `load = bodyweight` | leave out (or 0) |

## Validation: all or nothing

Every message has a readable path in reading order, e.g.
`W3 › 2026-12-21 › Squat › Set 2: RPE 11.0 outside 6.0–10.0 in steps of 0.5.` The messages are in
English (like the app). A **single error rejects the whole plan**; the preview then shows the
complete list with "Copy errors", a folder file gets it as `.errors.txt`.

**Errors:**

- the file is not JSON, `format` ≠ `capybara.plan`, `formatVersion` ≠ 1, a required field is
  missing or has the wrong type (message with the JSON path, e.g. `weeks[1].days[0].date`)
- the file is larger than 16 MB (refused before it is read; a folder file goes to `Rejected/`), or
  it holds more than 10,000 days, a day more than 50 exercises or an exercise more than 50 sets,
  or more than 500 `newExercises`, 200 `rideTemplates`, 1,000 `exerciseAdjustments` or a ride or
  template more than 300 segments (`tooManyEntries`, every kind of plan including a week plan, #892); nothing else is
  checked then
- `athleteId` is missing for a coached athlete or names another athlete (#579)
- `replacesBlockId` names no block of the athlete (`replaceUnknownBlock`), one that has begun
  (`replaceBlockStarted`) or a closed one (`replaceBlockClosed`) (#720)
- block name empty, weekday outside 1–7
- no weeks, a week without days, the days of a week span more than 7 calendar days
- dates not ascending, two strength days (or two ride days) on the same calendar day
- a strength day falls on a weekday that isn't in `block.trainingWeekdays`; a weekday occurs twice
  within a week
- unknown `sessionType`; `cycling` on a strength day
- ride day: `cycling` missing, name empty, `exercises` present, no segments; a segment with an
  empty name, `seconds` ≤ 0 or above 6 hours, a range not exactly `[min, max]` with 0 < min ≤ max,
  a range value above 3,000 W, 250 rpm or 250 bpm, `erg` without `power`, `ergWatts` ≤ 0 or above
  3,000; a ride longer than 24 hours; `heartRateHold` (#936, only in a template) (path e.g.
  `W1 › 2026-12-12 › Threshold › segments[1].power`)
- ride day from the library: unknown `templateId`, `segments` next to `templateId`, `scalePercent`
  outside −20 to +10 or without `templateId`
- since #1062: `weeks[].rideScalePercent` other than `0` (`weekRideScaleRetired`, path
  `W2 › rideScalePercent`); the message names the ride day's own `scalePercent`
- ride days or `rideTemplates` in a coached athlete's plan (strength only)
- new ride template: id empty, duplicated or a built-in id, name empty, no segments, a segment with
  `seconds` ≤ 0 or above 6 hours, a percentage outside 1–400, `erg` without `power`, a cadence above
  250 rpm, a template longer than 24 hours; a `heartRateHold` segment (#936) without
  `heartRatePercent` of the LTHR, above 94 % of it, not `erg`, without `power` in % of `threshold`
  up to 75 %, or shorter than 1200 seconds (a missing LTHR in the profile is only a warning,
  `rideHoldWithoutThreshold`)
- `basedOn` of a new ride template (#856): an id that is neither a built-in nor an own template nor
  one of this plan's, the template's own id, or a chain of `basedOn` that comes back to it or runs
  longer than 8 templates (`invalidRideTemplateBase`); a `basedOn` that differs from the one an own
  template of the same id already has, also a missing one (`rideTemplateBaseChanged`)
- reference: not exactly one of `exerciseId`/`newExerciseKey`; unknown id; unknown key
- new exercise: key empty/duplicated, name empty, **name already exists** (the message names the
  existing exercise's id — reference that one instead), time + weight (`time` with `loaded` or
  `bodyweightPlus`, which the exercise editor blocks too), invalid muscle shares, a variation
  without a valid base main lift or without a factor of 0.3–1.5, base/factor on a non-variation
- starting 1RM: on a non-main lift, ≤ 0 or above 1,000 kg, duplicated
- new exercise (#862): `systemicLoad` outside 0.05–1.0 or on a movement kind (`invalidSystemicLoad`)
- exercise adjustment (#603, #862): unknown id, none of the three values (`adjustmentEmpty`), a factor
  on an exercise that is not a variation with a base, factor outside 0.3–1.5, systemic load outside
  0.05–1.0 or on a movement kind, empty or invalid muscle shares, `reason` empty, the same exercise
  twice (path `exerciseAdjustments[0] › Pin Bench`)
- a planned main lift (or the main-lift base of a planned variation) has **no 1RM at all** —
  neither a starting 1RM nor a value in Settings: "no weights can be suggested". This always applies
  to a new main lift without a starting 1RM
- set: no sets, reps missing or outside 1–50, RPE outside 6–10 or not in steps of 0.5, AMRAP without
  RPE, weight < 0 or above 1,000 kg (`valueTooLarge`), kg on a main lift or variation with an RPE,
  a main-lift or variation row without RPE that has no kg or comes after a row with an RPE (#1117),
  weight missing for `loaded`,
  weight on `bodyweight`, duration missing or ≤ 0 for `time`, duration above 3,600 seconds
  (`valueTooLarge`), duration for `reps`, reps for `time`, AMRAP for `time`
- a day before 1990 or more than two years from today (`dateOutOfRange`, #891)

**Warnings** (the plan stays importable, the preview shows them):

- the export (`basedOnExportAt`) is older than the last logged set
- the block begins in the past
- a planned main lift (or the base of a planned variation) has no starting 1RM but a 1RM in
  Settings — the block then freezes the 1RM from Settings that applies at its start
- a strength day without exercises
- a new exercise names an unknown category — it is created without a category
- a new exercise looks like one already in the library (`similarExercise`, #862): a comparable kind
  (two lifting kinds, or the same movement kind) and either names sharing at least 60 % of their
  words (case, accents, filler words like "with" and English plurals ignored) or muscle profiles at
  least 0.99 alike (cosine of the shares). A new variation's own base lift never counts, its sibling
  variations of the same base only by name (they inherit the base's split). Only the library is
  compared, not the plan's other new exercises. The warning names up to three, most shared words
  first, then the closer profile, with their ids — reference one if it is the same movement
- a new main lift, variation or accessory has no `muscleShares` (`missingMuscleShares`, #862) — it
  then counts for no muscle group
- a ride day carries a `result` — it is ignored
- an exercise adjustment changes the factor by more than 0.15 or the systemic load by more than 0.3,
  or leaves a value as it is
- a new ride template replaces an own one with the same id (names the planned days that use it;
  since #856 also whether its segment durations change, so earlier rides become a version of their
  own)
- since #856: a `basedOn` set on an own template that had none — its earlier rides join that lineage
  (`rideTemplateBaseAdded`); a template whose segment durations differ from its base's — its rides
  start a new version and aren't compared with the base's (`rideTemplateNewVersion`)
- since #1062: a ride's target rises more than 3 % (and more than 5 W) above the last ride of the
  same workout (`rideTargetJump`); the message names both targets in watts, the rise and the day of
  the last ride. Check that the rise is meant; otherwise set the ride's own `scalePercent`
- there already is a block with the same name and the same first strength day (imported twice?) or
  the plan overlaps an existing block; not for the block that `replacesBlockId` replaces (#720)
- the plan overlaps several blocks that haven't begun and names none in `replacesBlockId`
  (`replaceAmbiguous`, #720)

## Week plan (`kind: "week"`, since #518)

Besides a whole new block, Claude can rearrange **one week of the running block**, for instance
around office and home-office days. The same file (`capybara.plan`, version 1, the same ways into
the app), but with `"kind": "week"`. It creates nothing and deletes nothing: it only gives existing
days a new date and, on request, a new note, and since #603, on request, gives variations a new 1RM
factor (`exerciseAdjustments`, rules as for the block plan). It was the first import that changes
an existing block, which is why its check is especially strict.

Code: `InterchangeWeekPlan` (value types + check), `InterchangeWeekPlanImporter` (applying),
`InterchangeDayChecksum` (checksum).

| Field | Type | Meaning |
|---|---|---|
| `format`, `formatVersion` | | as for the block plan: `"capybara.plan"`, `1` |
| `kind` | String | `"week"` (without `kind`, or with `"block"`, it is a block plan) |
| `createdAt`, `createdBy`, `basedOnExportAt`, `athleteId` | | as for the block plan (`athleteId` required for a coached athlete) |
| `blockId` | UUID | `id` of the block from the context file; it must be open |
| `weekId` | UUID | `id` of the cycle (the week) of this block; all days belong to it |
| `note` | String? | why the week looks like this; shown in the preview, not stored |
| `days[]` | Array | only the days that should change; may be empty (`[]`) if `exerciseAdjustments` changes something |
| `days[].dayId` | UUID | `id` of the day from the context file |
| `days[].checksum` | String | `checksum` of the day from the context file, returned unchanged |
| `days[].date` | Date | new date; only the calendar day counts (a start time goes in `startTime`) |
| `days[].note` | String? | replaces the day's note; `""` deletes it, missing = stays |
| `days[].startTime` | String? | since #942: the session's start time `"HH:mm"`; `""` deletes it, missing = stays (also when the day moves). A day may get only a new start time |
| `exerciseAdjustments` | Array? | since #603: new 1RM factors for variations, since #862 also systemic loads and muscle shares, see "`exerciseAdjustments[]`" |

The **whole** plan is rejected if any of these applies:

- block unknown (or of another profile) or closed; week not in this block
- no days and no exercise adjustment; a day twice; a day not in this week
- an invalid exercise adjustment (as for the block plan)
- a day is no longer planned (trained or skipped), was started, has logged sets or a ride
- the checksum no longer matches: the day changed on the iPhone since the export (date, status,
  note, exercises, plan, log or ride; since #919 merely opening the session doesn't count). Then
  export again and plan again.
- the new date leaves the day's Monday-to-Sunday week or lies in the past (a day that stays where it
  is and only gets a new note may be today)
- a day contains `exercises` or `cycling`: content is changed by a revision (see "Adjusting the
  running block"), not by a week plan
- a `startTime` that is not `"HH:mm"` or `""` (`invalidStartTime`)

Warnings: export older than the last logged set (`basedOnExportAt`), two strength sessions on the
same day, an exercise adjustment that moves a value a lot or not at all (as for the block plan).

The preview shows before and after per day (date, note) and the exercise changes old → new; "Apply" adopts
everything in one save. Right before that, the app checks the plan once more against the data on
the iPhone; if anything changed since the preview, nothing is written. After "Apply" a folder file
moves to `Plans/Imported/`, a rejected one to `Plans/Rejected/`, as for the block plan.

```json
{
  "format" : "capybara.plan",
  "formatVersion" : 1,
  "kind" : "week",
  "createdBy" : "Claude",
  "basedOnExportAt" : "2026-11-24T07:12:03.000+01:00",
  "blockId" : "B10C0001-0000-4000-8000-000000000001",
  "weekId" : "C1C10002-0000-4000-8000-000000000001",
  "note" : "Two office days: strength on the home-office days, threshold at the weekend.",
  "days" : [
    { "dayId" : "DA100004-0000-4000-8000-000000000001", "checksum" : "3f9a0c51d2e87b46",
      "date" : "2026-11-25T00:00:00.000+01:00", "note" : "Keep it short, appointment in the evening" },
    { "dayId" : "DA100005-0000-4000-8000-000000000001", "checksum" : "a07be1c49d3352f0",
      "date" : "2026-11-28T00:00:00.000+01:00" }
  ]
}
```

## Adjusting the running block (`kind: "revision"`, since #762)

The coaching mode: Claude changes a block that **is open**: running, or scheduled or a draft that
hasn't begun (checked the same way; `load_block` loads the running block as a revision draft and
one that hasn't begun as a block plan replacing it, since #1140). For instance after an injury (bench
out for two weeks, a rehab exercise added), with fatigue (fewer sets, higher RIR) or when the
athlete needs longer. The file names **only the days that change**; everything else, above all
every trained day with its sets, stays exactly as it is. The block 1RMs never change: Claude sets
the intensity through RPE, sets and reps, or leaves an exercise out. Claude suggests and saves only
once the athlete has agreed; an extension of the block only after explicit agreement.

Code: `InterchangeBlockRevision` (value types), `InterchangeBlockRevisionValidator` (check),
`InterchangeBlockRevisionImporter` (applying).

| Field | Type | Meaning |
|---|---|---|
| `format`, `formatVersion` | | as for the block plan: `"capybara.plan"`, `1` |
| `kind` | String | `"revision"` |
| `createdAt`, `createdBy`, `basedOnExportAt`, `athleteId` | | as for the block plan |
| `blockId` | UUID | `id` of the open block from the context file |
| `note` | String? | why the block is changed like this; shown in the preview, not stored |
| `newExercises`, `rideTemplates`, `exerciseAdjustments` | | as for the block plan (new exercises, own rides, factors of variations) |
| `newWeeks[]` | Array? | weeks appended to the end of the block: `key` (free, only within this file), `name` (missing = "W<n>"), `deload`; `rideScalePercent` other than `0` is refused since #1062 |
| `removeWeeks[]` | Array? | since #855: `id`s of existing weeks that go; each holds no day afterwards (see "Shortening the block") |
| `days[]` | Array | the days that change, go or are added |
| `days[].dayId` | UUID? | an existing day; missing = a new day |
| `days[].checksum` | String? | required with `dayId`: `checksum` of the day from the context file |
| `days[].week` | String? | the day's week: `id` of a week from the context file or a `key` from `newWeeks`; missing = stays (required for a new day) |
| `days[].date` | Date? | (new) date, only the calendar day counts; missing = stays (required for a new day) |
| `days[].note` | String? | replaces the note; `""` deletes it, missing = stays |
| `days[].startTime` | String? | since #942: the start time `"HH:mm"`; `""` deletes it, missing = stays (a new day then has none). Not with `remove` |
| `days[].sessionType` | String? | only for a new day: `"strength"` or `"cycling"` (missing = from the content) |
| `days[].exercises` | Array? | replaces the **whole** exercise list of the strength day, structure as for the block plan |
| `days[].cycling` | Object? | replaces the ride of the ride day, structure as for the block plan |
| `days[].remove` | Bool? | `true` deletes the day (only with `dayId`, without other fields) |

An existing day may change or go only if it is **open**: planned, not started, nothing logged, no
ride, dated today or later, no running session, and its checksum still matches. The app checks a
day's exercises with exactly the block plan's rules (exercise ids, sets, RPE, variations, ride days,
coached athletes). Every planned main lift needs a 1RM of the block or from Settings; a revision
sets none.

The **whole** plan is rejected if any of these applies:

- block unknown, of another profile or closed (`weekUnknownBlock`, `weekBlockClosed`); the block
  has repeat weeks not yet generated (`revisionPendingWeeks`: first "Create weeks" in the Plan tab)
- neither days, weeks to remove nor factors (`revisionEmpty`); a day twice
- a day is trained, skipped, started, has sets or a ride, lies in the past (`revisionDayInPast`) or
  its session is running (`revisionSessionRunning`); the checksum no longer matches
- `remove` together with other fields or without `dayId` (`revisionRemoveWithChanges`); a day
  would change its kind, strength ↔ ride (`revisionKindChange`); a new day without week, date or
  content (`revisionNewDayIncomplete`); an unknown week (`revisionUnknownWeek`); a moved or new day more
  than two years from today (`dateOutOfRange`, #891); a `startTime` that is not `"HH:mm"` or `""`
  (`invalidStartTime`, #942)
- a new week without `key` or with a duplicated `key` (`revisionInvalidNewWeek`) or, in the end,
  without days (`emptyWeek`)
- afterwards, the days of a week span more than 7 days or lie before those of the previous week,
  where the revision causes it (a week the app already left so, for example after "Move to today"
  caught up a missed ride on the next week's first day, may still be revised as long as the overlap
  doesn't grow); a day the revision adds or moves falls into another block (`revisionOverlapsBlock`;
  a closed block counts only up to its last trained day)
- a day's exercises or rides break a rule of the block plan; a main lift without a 1RM
- a week under `removeWeeks` is unknown or named twice (`revisionUnknownWeek`), is week 1 or a
  week later weeks were created from, or still holds a day afterwards: a trained, skipped, started,
  past or running one, an open one the revision doesn't remove, or one it moves or adds into it
  (`revisionWeekNotRemovable`)

Warnings: export older than the last logged set, two strength sessions on the same day, the
revision changes nothing (`revisionChangesNothing`), it ends the block because no open day remains
afterwards (`revisionEndsBlock`), it extends it (`revisionExtendsBlock`), it removes weeks
(`revisionShortensBlock`), an existing week has no day left afterwards but can't go, because it is
week 1 or later weeks were created from it, and stays empty in the block (`emptyWeek`), and since
#1062 a ride whose target rises more than 3 % above the last ride of the same workout
(`rideTargetJump`, as in a block plan). `validate_plan` lists the revision's rides under
`summary.rides` like a block plan's; a ride of an existing week that still holds a percentage from
an older export counts it.

**Shortening the block** (since #855). An existing week the revision leaves without days (all
removed or moved elsewhere) goes on "Apply" by itself. `removeWeeks` names a week that goes
explicitly, such as one that is already empty; its days need their own `"remove": true` entries
(with their checksums), so a day changed on the phone since the export is never deleted unseen.
Week 1 and a week later weeks were created
from ("Create weeks") always stay. The weeks after a removed one move up: their numbers, sheet
codes and the block's end follow from their new place; a week named "W<n>" after its old place is
renamed to its new number ("W6" → "W5"), any other name ("Deload") and the deload mark stay. The
preview shows the removed weeks and the block's new last day; `validate_plan` names them under
`summary.removedWeeks` and `summary.lastDay`.

The preview ("Block update from Claude") says how many days stay, an extension separately, and
shows old → new per week and day as when a block is replaced (a moved date too). "Apply" checks once
more against the data on the iPhone right before and writes everything in one save or nothing; the
app deletes the calendar events of days that went. `validate_plan` (MCP) sums up the change under
`summary` (days, new weeks, removed weeks, the block's last day, untouched days).

```json
{
  "format" : "capybara.plan",
  "formatVersion" : 1,
  "kind" : "revision",
  "createdBy" : "Claude",
  "basedOnExportAt" : "2026-11-27T07:12:03.000+01:00",
  "blockId" : "B10C0001-0000-4000-8000-000000000001",
  "note" : "Shoulder irritated: two weeks without bench, face pulls instead; then back in at RPE 6.",
  "newExercises" : [
    { "key" : "face-pull", "name" : "Face Pull", "kind" : "accessory", "categoryName" : "Accessories" }
  ],
  "days" : [
    { "dayId" : "DA100004-0000-4000-8000-000000000001", "checksum" : "3f9a0c51d2e87b46",
      "note" : "No bench",
      "exercises" : [
        { "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
          "sets" : [ { "reps" : 5, "rpe" : 7 }, { "reps" : 5, "rpe" : 7 }, { "reps" : 5, "rpe" : 7 } ] },
        { "newExerciseKey" : "face-pull",
          "sets" : [ { "reps" : 15, "rpe" : 7 }, { "reps" : 15, "rpe" : 7 } ] }
      ] },
    { "dayId" : "DA100007-0000-4000-8000-000000000001", "checksum" : "a07be1c49d3352f0",
      "remove" : true }
  ]
}
```

## History (`kind: "history"`, since #590)

Training from the time before Capybara that Claude rebuilds from old records (e.g. Excel sheets).
The same file (`capybara.plan`, version 1, the same ways into the app), but with `"kind":
"history"`. It holds one or more **past blocks with the sets actually done**. After the preview, the
app creates them as **closed blocks** with trained days. Statistics, personal bests, e1RM history,
weekly series and export all compute from logged sets anyway, so afterwards the sets count like
sets logged in the app. Strength only, no ride days.

Code: `InterchangeHistoryPlan` (value types), `InterchangeHistoryValidator` (check),
`InterchangeHistoryImporter` (creating), `InterchangeHistorySummary` (preview).

| Field | Type | Meaning |
|---|---|---|
| `format`, `formatVersion` | | as for the block plan: `"capybara.plan"`, `1` |
| `kind` | String | `"history"` |
| `createdAt`, `createdBy`, `athleteId` | | as for the block plan (`athleteId` required for a coached athlete) |
| `source` | String? | where the data comes from, e.g. `"Training 2024.xlsx"`; shown in the preview, not stored |
| `newExercises` | Array? | new exercises, exactly as for the block plan |
| `blocks[]` | Array | the past blocks, oldest first |
| `blocks[].name` | String | block name |
| `blocks[].note` | String? | goal or remark → note of the first day |
| `blocks[].weeks[]` | Array | weeks: `name` (empty → `W1`, `W2`, …), `deload`?, `days[]` |
| `days[].date` | Date | training day, **before today** and in 1990 or later (#891); preferably plain `yyyy-MM-dd`, the written date counts (see "Ground rules") |
| `days[].note` | String? | note for the day |
| `days[].skipped` | Bool? | `true` = planned but missed; then without `exercises` |
| `days[].exercises[]` | Array | exercises in order: `exerciseId` or `newExerciseKey`, `note`?, `sets[]` |
| `sets[].reps` | Int? | required for rep exercises, 1–100; missing for holds |
| `sets[].weight` | Number? | kg: required (> 0) for exercises with weight (main lifts too), added weight for `bodyweightPlus` (missing = 0), missing for pure bodyweight exercises |
| `sets[].rpe` | Number? | optional, 6–10 in steps of 0.5 as in the app; a lighter set comes without RPE. Without RPE the set counts for volume and personal bests, not for the e1RM |
| `sets[].durationSeconds` | Number? | required (> 0) for holds, otherwise not allowed |

**What the import creates:** new exercises as for the block plan, then per block a closed block
(start = first day, weekdays = the weekdays of its days), per week a cycle, per day a trained or
skipped day. Every exercise gets its sets as logged sets; its plan mirrors the same values, also the
kg of main lifts and variations. If the set has an RPE, the app shows as the planned weight, as with
every block, the one computed from block 1RM and RPE; without RPE the weight lifted, instead of one
made up for RPE 6. The old data knows no time of day: every set gets its day at 12:00, one minute
after the previous one, so the order is kept. The 1RMs in the Progress tab stay unchanged. Every
block freezes the 1RMs entered in Settings on or before its start, never later ones; for every main
lift or variation without such a value, the app estimates the 1RM from the block's best set (at
most 12 reps; a set without RPE or below RPE 7 counts as RPE 10 and so can only underestimate).
Everything in **one** save. The app corrects blocks imported before this rule once at launch.

The **whole** file is rejected if any of these applies:

- no blocks; a block without a name or weeks; a week without days or with days more than 7 days
  apart (a week becomes a cycle)
- a day today or later; days within a block not ascending; two days on the same date
- a trained day without exercises; a skipped day with exercises; an exercise without sets
- a set without the value its exercise measures (reps, hold time, kg) or with values outside the
  limits; rules for exercise references and new exercises as for the block plan
- a block overlaps in time (first to last strength day) with a block in the app or with another
  block of the file. So a file can't be imported twice either. To undo: delete the block in the
  app.

Warning: sets without RPE (one line with their count).

The preview shows period, blocks, days, sets, new exercises and the heaviest set of each main lift.
"Import" checks once more against the data on the iPhone right before. A folder file then moves to
`Plans/Imported/`, a rejected one to `Plans/Rejected/`, as for the block plan.

```json
{
  "format" : "capybara.plan",
  "formatVersion" : 1,
  "kind" : "history",
  "createdBy" : "Claude",
  "source" : "Training 2025.xlsx",
  "newExercises" : [
    { "key" : "bench", "name" : "Bench Press", "kind" : "main_lift", "categoryName" : "Main Lifts" }
  ],
  "blocks" : [
    {
      "name" : "Autumn 2025",
      "note" : "From Training 2025.xlsx, sheet Autumn",
      "weeks" : [
        {
          "name" : "W1",
          "days" : [
            {
              "date" : "2025-09-01T12:00:00.000+01:00",
              "exercises" : [
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
                  "sets" : [
                    { "reps" : 5, "weight" : 140, "rpe" : 7 },
                    { "reps" : 5, "weight" : 145, "rpe" : 8 },
                    { "reps" : 3, "weight" : 150 }
                  ]
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000004",
                  "sets" : [ { "durationSeconds" : 60 } ]
                }
              ]
            },
            {
              "date" : "2025-09-03T12:00:00.000+01:00",
              "note" : "Bench",
              "exercises" : [
                {
                  "newExerciseKey" : "bench",
                  "sets" : [ { "reps" : 5, "weight" : 100, "rpe" : 8 } ]
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000002",
                  "sets" : [ { "reps" : 8, "weight" : 10, "rpe" : 8.5 }, { "reps" : 6 } ]
                }
              ]
            }
          ]
        },
        {
          "name" : "Deload",
          "deload" : true,
          "days" : [
            { "date" : "2025-09-08T12:00:00.000+01:00", "skipped" : true }
          ]
        }
      ]
    }
  ]
}
```

## Training sheet (`kind: "log"`, since #589)

Whoever trains without the iPhone fills in the printed weekly sheet (block PDF, "Blank form") by
hand. Claude reads the scan and writes the sets done as the same file (`capybara.plan`, version 1,
the same ways into the app) with `"kind": "log"`. Unlike the history, it creates no block: it fills
**open days of one week** of an existing block, after which the sets count like sets logged in the
app (statistics, personal bests, e1RM history, export). Strength only, no ride days. The app itself
reads no handwriting.

Code: `InterchangeTrainingLog` (value types + check), `InterchangeTrainingLogImporter` (applying,
possible new 1RMs), `InterchangeSheetCode` (the code on the sheet).

**The code on the sheet.** Every weekly sheet of the blank form carries `Capybara 7F3C-B10C0A-W2-A7`
at the top right: the first 4 hex digits of the athlete's `profile.id`, the first 6 of the block
`id`, the number of the week within the block (1 = first cycle in `cycles[]`) and, since #919, two
hex digits that check the week and its strength days in order (sheets printed earlier lack them and
still read). When the block changed after printing (a week removed before this one, a strength day
added or moved in it), the check no longer matches and a log with that `sheetCode` is refused:
then match the days by the dates on the sheet and leave `sheetCode` out. With it Claude
finds the folder (main folder or `Athletes/<Name>/`, whose `profile.id` begins like this), the block
and the week in the context file; "Day 1", "Day 2" … on the sheet are the week's strength days in
order (ride days are not on the sheet). If the code is unreadable, Claude asks.

| Field | Type | Meaning |
|---|---|---|
| `format`, `formatVersion` | | as for the block plan: `"capybara.plan"`, `1` |
| `kind` | String | `"log"` |
| `createdAt`, `createdBy`, `athleteId` | | as for the block plan (`athleteId` required for a coached athlete) |
| `source` | String? | e.g. `"Scan W2.pdf"`; shown in the preview, not stored |
| `sheetCode` | String? | the code from the sheet, as read; if given, it must match block and week |
| `blockId`, `weekId` | UUID | `id` of the block and the cycle from the context file |
| `note` | String? | e.g. what Claude couldn't read; shown in the preview, not stored |
| `days[].dayId` | UUID | `id` of the day from the context file |
| `days[].date` | Date? | only if the training was on another day; the day moves there (its time stays). Missing = planned date. Never after today, and since #919 at most 28 days before or after the planned date |
| `days[].note` | String? | what the sheet says for the day; **appended** to the day's note |
| `days[].skipped` | Bool? | `true` = missed; then without `exercises` |
| `days[].exercises[]` | Array | exercises as on the sheet: `exerciseId` (from the library), `note`?, `sets[]` |
| `sets[]` | | as for the history: `reps`, `weight` (kg), `rpe`?, `durationSeconds` |
| `sets[].uncertain` | [String]? | fields Claude couldn't read for sure: `"weight"`, `"reps"`, `"rpe"`, `"durationSeconds"` |

The sets are in the file as they are on the sheet, also more or fewer than planned. An exercise is
matched to the day's first not yet filled exercise with the same `exerciseId` (a substitute too); an
exercise the day doesn't plan becomes an extra exercise like "+ Exercise" during training. Planned
exercises missing on the sheet stay without sets. There are no new exercises (`newExercises`) here.

The **whole** file is rejected if any of these applies:

- block or week unknown; the code doesn't match block and week (or isn't a code)
- no days; a day twice or not in this week; a ride day
- a day already has training in the app: trained, skipped, started or with logged sets. Claude
  leaves such days out; a training sheet never overwrites anything
- the date (planned or given) is after today
- a trained day without exercises, a skipped one with exercises, an exercise without sets or not in
  the library; set rules as for the history

Warnings: values with `uncertain` (count), sets without RPE, a day outside its Monday-to-Sunday
week, two days on the same date.

**Preview and applying:** the preview shows per day the date (moved?), the note and the sets;
uncertain values are marked, a tap on the set corrects it (after which it counts as checked). It
offers possible new 1RMs for adoption (the same rule as after a set during training: RPE ≥ 7, at
most 8 reps), off by default. "Log sheet" checks once more against the data on the iPhone right
before and writes everything in **one** save: every set gets its day at 12:00, one minute after the
previous one; the day becomes `completed` (or `skipped`). A folder file then moves to
`Plans/Imported/`, a rejected one to `Plans/Rejected/`.

```json
{
  "format" : "capybara.plan",
  "formatVersion" : 1,
  "kind" : "log",
  "createdBy" : "Claude",
  "source" : "Scan W2.pdf",
  "sheetCode" : "0B7E-B10C00-W2",
  "blockId" : "B10C0001-0000-4000-8000-000000000001",
  "weekId" : "C1C10002-0000-4000-8000-000000000001",
  "days" : [
    {
      "dayId" : "DA100004-0000-4000-8000-000000000001",
      "note" : "Knee fine",
      "exercises" : [
        {
          "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
          "sets" : [
            { "reps" : 5, "weight" : 140, "rpe" : 7 },
            { "reps" : 5, "weight" : 145, "rpe" : 8, "uncertain" : [ "weight" ] }
          ]
        }
      ]
    },
    { "dayId" : "DA100005-0000-4000-8000-000000000001", "date" : "2026-11-27T12:00:00.000+01:00",
      "exercises" : [
        { "exerciseId" : "C0FFEE00-0000-4000-8000-000000000003",
          "sets" : [ { "reps" : 10, "weight" : 50, "rpe" : 8 } ] }
      ] },
    { "dayId" : "DA100006-0000-4000-8000-000000000001", "skipped" : true }
  ]
}
```

## Focus (`kind: "focus"`, since #658)

The focus is the level above the blocks: what counts right now. The athlete sets it in
conversation with Claude, and Claude writes it as the same file (`capybara.plan`, version 1, the
same ways into the app) with `"kind": "focus"`. The app shows an "old → new" preview and adopts it
with **Apply** as a new version. It creates nothing and changes no training; the old versions stay
stored with their date (and in the backup). The app has no input for it.

It is shown in Progress as the "Focus" card (now, best, goal, floor per lift and the bike; Claude's
note, the start day and the weekly targets' tally over the last 12 weeks behind its info button).
Block plans are checked against the newest focus, also one that hasn't begun yet; that gives only
**hints** (warnings), never an error (see below).

**Start day (`focus.from`, since #1146).** A focus may begin on a later day, typically the first day
of the block it was written for. Until then the focus adopted before stays in force, and the card
shows it with "Next focus from …"; without one the card shows the new focus with "from …". Without
`from` the focus applies from adoption. A newer focus replaces every older one that hadn't begun when
the newer one was adopted, so a corrected upcoming focus never comes into force in its old form.

Code: `Focus/AthleteFocus` (value types, history), `InterchangeFocusPlan` (file + check),
`InterchangeFocusImporter` (applying), `Focus/FocusStanding` (standing), `Focus/FocusPlanCheck`
(hints on block plans).

| Field | Type | Meaning |
|---|---|---|
| `format`, `formatVersion` | | as for the block plan: `"capybara.plan"`, `1` |
| `kind` | String | `"focus"` |
| `createdAt`, `createdBy`, `athleteId` | | as for the block plan (`athleteId` required for a coached athlete) |
| `focus.note` | String? | one sentence on the focus as a whole, shown behind the card's info button |
| `focus.from` | Date? | since #1146: the day the focus begins (midnight in the athlete's time zone, like `since`); missing = from adoption |
| `focus.lifts[]` | Array? | one entry per main lift (only `kind = main_lift`; its variations count with it) |
| `focus.lifts[].exerciseId` | UUID | the main lift from the context file's library |
| `focus.ride` | Object? | the bike |
| `….stance` | String | `"build"`, `"maintain"`, `"limited"` |
| `….note` | String? | reason, above all for `limited` (e.g. "Knee, no deep squats") |
| `….since` | Date? | since when the situation applies; missing = from adoption |
| `….goal` | Object? | `value` and optionally `by` (date): the value to reach |
| `….floor` | Number? | the value it shouldn't fall below; not above `goal.value` |
| `focus.weekly[]` | Array? | "at least every week": `measure` and `minimum` |
| `weekly[].measure` | String | `"rideHours"` (hours on the bike), `"rideSessions"` (rides), `"strengthSessions"` (strength sessions) |

Values: strength as **estimated 1RM in kg** (1–600), bike as **best 20-minute power in W**
(30–1500). Weekly targets: ride hours 0.1–40, sessions 1–14. Own and imported rides count.

**What the app shows from it.** "Now" is, for strength, the running 1RM estimate with its range
(since #708), for the bike and without an estimate the highest value of the last six weeks; if there
is none there, the last known one with its date. "Best" is the highest ever. A limited entry stands
in grey with its note and "since", without a verdict, even if it lies below the floor. An entry
without its own `since` counts from `focus.from`, else from adoption. A weekly target counts the
sessions done in each of the last 12 weeks; the card's info button says in how many it was met (the
running week counts once it is met).

The **whole** file is rejected if any of these applies:

- the focus is empty (no lift, no bike, no weekly target)
- an `exerciseId` is unknown, not a main lift or listed twice
- a weekly target's `measure` is listed twice
- a value lies outside its range; a floor lies above the goal
- `athleteId` doesn't match (as for the block plan)

Warnings: a goal date lies in the past; `limited` without a note; the focus is the same as the
newest one; `focus.from` lies before today (`focusStartInPast`: the focus applies at once, and entries
without their own `since` count from that day).

**Block plans against the focus.** For every block plan (`validate_plan`/`save_plan` of the
extension and the preview in the app), these hints are added, one per rule and lift or target, with
the weeks concerned:

- a limited lift (or one of its variations) is planned at RPE 8 or more
  (`focusLimitedPlannedHeavy`)
- a lift to build or maintain is missing in a week that isn't a deload week (`focusLiftMissing`)
- a week plans less than a weekly target (`focusWeeklyGoalShort`); ride hours from the segments or
  the library template

```json
{
  "format" : "capybara.plan",
  "formatVersion" : 1,
  "kind" : "focus",
  "createdBy" : "Claude",
  "createdAt" : "2026-11-25T18:30:00.000+01:00",
  "focus" : {
    "note" : "Spare the knee, keep the bike steady",
    "from" : "2026-12-01T00:00:00.000+01:00",
    "lifts" : [
      {
        "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
        "stance" : "limited",
        "note" : "Knee, no deep squats",
        "since" : "2026-11-20T00:00:00.000+01:00"
      },
      {
        "exerciseId" : "C0FFEE00-0000-4000-8000-000000000007",
        "stance" : "build",
        "goal" : { "value" : 115, "by" : "2027-03-31T00:00:00.000+02:00" },
        "floor" : 100
      }
    ],
    "ride" : { "stance" : "build", "goal" : { "value" : 230 }, "floor" : 190 },
    "weekly" : [
      { "measure" : "rideHours", "minimum" : 3 },
      { "measure" : "strengthSessions", "minimum" : 2 }
    ]
  }
}
```

## Annotated example

Three weeks with two days each (Mon/Thu), the third is a deload. Day A: squat as a top set with
backoff sets (a main lift, so only reps + RPE; in W2 the last set is AMRAP), pull-ups with added
weight (`bodyweightPlus`, `0` in the deload = bodyweight only), a timed plank. Day B: the **new**
variation "Paused Squat" (base squat × 0.85) and lat pulldown with an absolute weight in kg. The
squat's starting 1RM (182.5 kg) applies only to this block; the variation plans against 182.5 ×
0.85. The ids come from the example in `export-v1.md`.

```json
{
  "basedOnExportAt" : "2026-11-22T18:04:31.250+01:00",
  "block" : {
    "name" : "Winter strength",
    "note" : "Goal: hold the squat top set at RPE 8, sessions at most 60 minutes. Week 3 is a deload.",
    "startOneRepMaxes" : [
      {
        "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
        "valueKg" : 182.5
      }
    ],
    "trainingWeekdays" : [
      2,
      5
    ]
  },
  "createdAt" : "2026-11-22T20:15:00.000+01:00",
  "createdBy" : "Claude",
  "format" : "capybara.plan",
  "formatVersion" : 1,
  "newExercises" : [
    {
      "categoryName" : "Main Lifts",
      "key" : "paused-squat",
      "kind" : "variation",
      "load" : "loaded",
      "muscleShares" : {
        "glutes" : 0.3,
        "lower_back_erectors" : 0.2,
        "quads" : 0.5
      },
      "name" : "Paused Squat",
      "oneRepMaxBaseExerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
      "oneRepMaxFactor" : 0.85,
      "target" : "reps"
    }
  ],
  "weeks" : [
    {
      "days" : [
        {
          "date" : "2026-12-07T00:00:00.000+01:00",
          "exercises" : [
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
              "note" : "Top set, then backoff",
              "sets" : [
                {
                  "reps" : 3,
                  "rpe" : 8
                },
                {
                  "reps" : 5,
                  "rpe" : 7.5
                },
                {
                  "reps" : 5,
                  "rpe" : 7.5
                },
                {
                  "reps" : 5,
                  "rpe" : 7.5
                }
              ]
            },
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000002",
              "sets" : [
                {
                  "reps" : 8,
                  "rpe" : 8,
                  "weight" : 10
                },
                {
                  "reps" : 8,
                  "rpe" : 8,
                  "weight" : 10
                },
                {
                  "reps" : 8,
                  "rpe" : 8,
                  "weight" : 10
                }
              ]
            },
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000004",
              "sets" : [
                {
                  "durationSeconds" : 45,
                  "rpe" : 7
                },
                {
                  "durationSeconds" : 45,
                  "rpe" : 7
                }
              ]
            }
          ],
          "note" : "Warm up the knee well first",
          "sessionType" : "strength"
        },
        {
          "date" : "2026-12-10T00:00:00.000+01:00",
          "exercises" : [
            {
              "newExerciseKey" : "paused-squat",
              "sets" : [
                {
                  "reps" : 4,
                  "rpe" : 7
                },
                {
                  "reps" : 4,
                  "rpe" : 7
                },
                {
                  "reps" : 4,
                  "rpe" : 7
                }
              ]
            },
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000003",
              "sets" : [
                {
                  "reps" : 10,
                  "rpe" : 8,
                  "weight" : 60
                },
                {
                  "reps" : 10,
                  "rpe" : 8,
                  "weight" : 60
                },
                {
                  "reps" : 10,
                  "rpe" : 8,
                  "weight" : 60
                }
              ]
            }
          ],
          "sessionType" : "strength"
        }
      ],
      "name" : "W1"
    },
    {
      "days" : [
        {
          "date" : "2026-12-14T00:00:00.000+01:00",
          "exercises" : [
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
              "note" : "Top set, then backoff",
              "sets" : [
                {
                  "reps" : 3,
                  "rpe" : 8.5
                },
                {
                  "reps" : 5,
                  "rpe" : 8
                },
                {
                  "reps" : 5,
                  "rpe" : 8
                },
                {
                  "isAMRAP" : true,
                  "reps" : 5,
                  "rpe" : 8
                }
              ]
            },
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000002",
              "sets" : [
                {
                  "reps" : 8,
                  "rpe" : 8.5,
                  "weight" : 12.5
                },
                {
                  "reps" : 8,
                  "rpe" : 8.5,
                  "weight" : 12.5
                },
                {
                  "reps" : 8,
                  "rpe" : 8.5,
                  "weight" : 12.5
                }
              ]
            },
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000004",
              "sets" : [
                {
                  "durationSeconds" : 50,
                  "rpe" : 7
                },
                {
                  "durationSeconds" : 50,
                  "rpe" : 7
                }
              ]
            }
          ],
          "sessionType" : "strength"
        },
        {
          "date" : "2026-12-17T00:00:00.000+01:00",
          "exercises" : [
            {
              "newExerciseKey" : "paused-squat",
              "sets" : [
                {
                  "reps" : 4,
                  "rpe" : 7.5
                },
                {
                  "reps" : 4,
                  "rpe" : 7.5
                },
                {
                  "reps" : 4,
                  "rpe" : 7.5
                }
              ]
            },
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000003",
              "sets" : [
                {
                  "reps" : 10,
                  "rpe" : 8,
                  "weight" : 62.5
                },
                {
                  "reps" : 10,
                  "rpe" : 8,
                  "weight" : 62.5
                },
                {
                  "reps" : 10,
                  "rpe" : 8,
                  "weight" : 62.5
                }
              ]
            }
          ],
          "sessionType" : "strength"
        }
      ],
      "name" : "W2"
    },
    {
      "days" : [
        {
          "date" : "2026-12-21T00:00:00.000+01:00",
          "exercises" : [
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
              "note" : "Top set, then backoff",
              "sets" : [
                {
                  "reps" : 3,
                  "rpe" : 7
                },
                {
                  "reps" : 5,
                  "rpe" : 6.5
                },
                {
                  "reps" : 5,
                  "rpe" : 6.5
                }
              ]
            },
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000002",
              "sets" : [
                {
                  "reps" : 6,
                  "rpe" : 7,
                  "weight" : 0
                },
                {
                  "reps" : 6,
                  "rpe" : 7,
                  "weight" : 0
                },
                {
                  "reps" : 6,
                  "rpe" : 7,
                  "weight" : 0
                }
              ]
            },
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000004",
              "sets" : [
                {
                  "durationSeconds" : 45,
                  "rpe" : 7
                },
                {
                  "durationSeconds" : 45,
                  "rpe" : 7
                }
              ]
            }
          ],
          "sessionType" : "strength"
        },
        {
          "date" : "2026-12-24T00:00:00.000+01:00",
          "exercises" : [
            {
              "newExerciseKey" : "paused-squat",
              "sets" : [
                {
                  "reps" : 4,
                  "rpe" : 6.5
                },
                {
                  "reps" : 4,
                  "rpe" : 6.5
                }
              ]
            },
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000003",
              "sets" : [
                {
                  "reps" : 10,
                  "rpe" : 7,
                  "weight" : 50
                },
                {
                  "reps" : 10,
                  "rpe" : 7,
                  "weight" : 50
                },
                {
                  "reps" : 10,
                  "rpe" : 7,
                  "weight" : 50
                }
              ]
            }
          ],
          "sessionType" : "strength"
        }
      ],
      "name" : "Deload"
    }
  ]
}
```

The same file is the fixture in
`Packages/CapybaraTraining/Tests/CapybaraTrainingTests/InterchangePlanFixture.swift`
(`InterchangePlanFixture.documentationExample`), where it is checked and imported.
