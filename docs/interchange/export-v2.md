# Exchange format `capybara.export`, version 2

Since issue #507, Capybara writes **two compact files** instead of the one large
`capybara-export.json` (version 1) into the folder from **Settings › Claude exchange**
(recommended: iCloud Drive › "Capybara-Claude"), since issue #625 into its subfolder `Export/`.
Version 1 grew by several MB a year and no longer fit into a conversation after a few months.

| File | Content | Purpose |
|---|---|---|
| `Export/capybara-context.json` | profile, current 1RMs, the whole exercise library as a table, categories, ride templates, running and planned blocks plus the most recently closed block in full, the weekly series of the last 26 weeks (since #649), the imported activities of the last 8 weeks and the training load (weeks and blocks of the last 26 weeks, sessions of the last 8 weeks) | **Planning.** Stays small for good. On the iPhone, "Share…" shares this file. |
| `Export/capybara-history.json` | all blocks, the whole 1RM history, the library, all imported activities, the training load of every session, and since #649 the rows of the weekly series and the training load (weeks, blocks) that are older than 8 weeks | **Reviewing** long periods, best with code. Doesn't have to fit into a conversation. |
| `README.txt` | signpost: what lies in which folder and what is in which file | for people and Claude |

The app removes the old `capybara-export.json` as soon as the first history file is in the folder.

## Folder structure (since #625)

Each task has its own subfolder (`InterchangeFolderLayout`):

```
Capybara-Claude/
  README.txt
  Export/            capybara-context.json, capybara-history.json   (own profile; written by the app)
  Plans/             Claude puts <name>.capyplan here (plan-v1.md)
    Imported/        adopted plans
    Rejected/        rejected plans, next to each <file>.errors.txt
  Athletes/
    Anna/
      README.txt
      Export/        capybara-context.json, capybara-history.json
      Plans/         Imported/, Rejected/
  FIT/               copies of the FIT files sent to Strava (four weeks, #445/#592)
  Claude Desktop/    capybara.mcpb, claude-desktop-anleitung.md, version.txt (#620)
```

Before #625 everything lay loose in the folder (`capybara-context.json`, `capybara-history.json`,
waiting plans, `imported/`, `rejected/`, `fit/`, `athletes/<Name>/` with the same loose files). The
app moves such a folder itself before every export and every plan search
(`InterchangeFolderLayout.tidyLegacyLayout`): export files to `Export/` (if one already lies there,
the loose one goes), plans to `Plans/`, `imported/`/`rejected/` to `Plans/Imported|Rejected/`,
`fit/` to `FIT/`, `athletes/` to `Athletes/`. A plan is never overwritten in the process (timestamp
prefix). Because the search picks up loose plans every time, plans from an older Claude extension
that still saves into the main folder arrive too. The other way round, the extension from 1.7.0
also reads the old places as long as the app hasn't moved them yet.

**Coached athletes (since #579):** If the athlete also plans for others (Plan tab › "Coached
athletes"), each coached athlete gets a subfolder of their own, `Athletes/<Name>/`, with
`README.txt`, `Export/` and `Plans/`, holding only their exercises, 1RMs and blocks. The main folder
stays the own profile.

- The folder name is the athlete's name without the characters a file system refuses
  (`/ \ : * ? " < > |`, leading dots), at most 60 characters. If two names give the same folder
  (ignoring case), both get the first four characters of their id appended (`Anna 1F3C`). Code:
  `InterchangeAthlete.folderNames`.
- If the athlete renames someone, the app moves the folder along on the next run (including
  `Plans/`). If they delete someone, it removes that athlete's export files, README and
  coach notebook, and the folder if nothing else lies in it. The notebook of an athlete who is only
  missing because an older backup was restored stays (#1114).
- `profile.coached` is `true` in a coached athlete's context and history file and missing for the
  own profile. `profile.id` is the id a plan for this athlete must carry as `athleteId`
  (`plan-v1.md`).
- Both files of every athlete are written in the same run as the own ones and carry the same
  `generation`; the history is written or kept per athlete by the same rules.
- "Share…" shares the own context file, "Share for Claude…" in a coached athlete's menu that
  athlete's context file.

The way back (a plan from Claude) stays `plan-v1.md`; `basedOnExportAt` there is now the
**context file's** `exportedAt`.

Code: `Packages/CapybaraTraining/Sources/CapybaraTraining/Interchange/`
(`InterchangeCompactExport` = value types and derivation from the complete state
`InterchangeExportBuilder`, `InterchangeExportEncoder.encodeCompact` = JSON);
writing into the folder: `CapybaraIOS/Export/ClaudeExchangeFiles+Export.swift`.

## When the files are written

- **Context file:** after every save (debounced, about 3 s of quiet), when the app goes to the
  background, with "Export now" and after the folder was chosen.
- **History file:** when the app goes to the background, if its content changed or the file in
  the folder is no longer the one last written (missing, different size); always with "Export now"
  and after the folder was chosen. It is rebuilt completely every time, so nothing deleted or moved
  ever stays behind. If it is still pending, the app catches up at the next move to the background,
  also after a relaunch.
- Every file is written coordinated and atomically and then checked for presence and size.
  Settings › Claude exchange shows progress, success (time, sizes) or errors; if the folder doesn't
  answer for 30 s, the run counts as failed (issue #497).

On the Mac, new states appear only after iCloud has synced. Whether Claude sees the current state
is shown by `exportedAt`; on the iPhone the same moment is under "Last export".

## Header (both files)

| Field | Type | Meaning |
|---|---|---|
| `format` | String | always `"capybara.export"` |
| `formatVersion` | Int | `2` |
| `file` | String | `"context"` or `"history"` |
| `generation` | Int | counts up with every export run; both files of a run carry the same value |
| `exportedAt` | Date | time of the run |
| `appVersion`, `unitPreference` | String | for information only, all weights are kg |
| `profile` | Object | as in v1 (`id`, `name`, `createdAt`, `power`, `maxHeartRate`); since #579 `coached: true` for a coached athlete; since #631 `thresholdHeartRate` (LTHR) and `powerHistory` (see below); since #712 `thresholdEstimate` (running FTP estimate, see below); since #734 `loadCurves` (personal load curve per main lift, see below); since #735 `learnedFactors` (learned factor per variation, see below) |
| `columns` | Object | column names of all tables, see below |

Only in the context file:

| Field | Type | Meaning |
|---|---|---|
| `historyGeneration` | Int? | `generation` of the history file that belongs to this state |
| `historyCurrent` | Bool | `false` as long as the history lags behind the context file (it follows when the app is left) |

A pair with `historyCurrent: true` and `historyGeneration` = the history file's `generation` is the
same state. A history with a smaller `generation` than `historyGeneration` hasn't synced yet.

## Tables

Frequent entries of the same shape are **rows** (arrays) instead of objects. The column names are
given once in `columns`. Numbers without a fractional part are written as integers, others rounded
to three places; unknown values are `null`; flags are `0`/`1`.

| Table | Columns |
|---|---|
| `exercises` | `id`, `name`, `kind`, `target`, `load`, `baseExerciseId`, `oneRepMaxFactor`, `category`, `catalogKey`, `weightStepKg` (the exercise's own weight step in kg, since #510; `null` = the global step from the settings), `systemicLoad` (since #862: the systemic load per hard set, 0.05–1.0, as the app resolves it: the exercise's own value, else a variation's base's, else the kind default 0.9 / 0.85 / 0.2; `null` for movement exercises; see `calculation-rules.md` › "Systemic load and set credit"); the muscle shares are separate in `muscleShares`: exercise id → muscle group → share, only for exercises with shares) |
| `oneRepMaxes` (context) | `exerciseId`, `kg`, `source` (`entered`/`projected`), `since` (date of the state) |
| `oneRepMaxValues` (history, per state in `oneRepMaxHistory[].values`) | `exerciseId`, `kg`, `source` |
| `plannedSets` (`plan` per exercise) | `reps`, `rpe`, `weightKg`, `durationSeconds`, `amrap` |
| `loggedSets` (`log` per exercise) | `setIndex`, `reps`, `weightKg`, `rpe`, `durationSeconds`, `t`, `skipped` |

`kind`, `target`, `load`, `baseExerciseId`, `oneRepMaxFactor` and the set values mean the same as in
`export-v1.md`. `t` is the seconds since the day's `startedAt` (or since `logTimeBase` if the day
has no start) at which the set was logged. `oneRepMaxes` holds the newest value of every exercise
across all states.

## Blocks

Context file: all blocks with status `active` or `planning` and the closed training block with the latest
start (never the hidden container for free rides). History file: all blocks, sorted by start. The structure is the same in both:

- **Block:** `id`, `name`, `startDate`, `createdAt`, `status` (`planning`/`active`/`closed`;
  `planning` = not running yet: a draft, or scheduled with its first day in the future, #574),
  `archived` (only if `true`), `holdsFreeRides` (only if `true`, since #524: the hidden container
  for free rides from the Bike tab, not a training block), `trainingWeekdays` (1 = Sunday … 7 =
  Saturday), `plannedOneRepMaxes` (exercise id → kg, missing without any), `cycles[]`. The `id` of
  a block that hasn't begun yet is the `replacesBlockId` of a plan that replaces it (#720,
  `plan-v1.md`).
- **Cycle:** `id`, `name`, `iterations`, `isRoot`, `generatedFromCycleId`, `progression`,
  `accessoryProgression`, `rideScalePercent` (as in v1: no longer written since #1062), `deload` (`true` or, since review 56, `false` as the plan marked the week; missing for an unmarked week),
  `days[]` in order.
- **Day:** `id`, `date`, `iteration`, `type` (`"strength"`/`"cycling"`, tolerate unknown values),
  `status`, `note` (missing if empty), `startedAt`, `logTimeBase`, `durationSeconds`,
  `timeToFirstSetSeconds`, `averageSetGapSeconds`, `setGapSampleCount`, `tonnageKg` (missing at 0),
  `exercises[]` (missing if empty), `cycling`, `checksum` (since #518: 16 hex digits over the day's
  date, status, note, exercises with plan and log, and ride; since #919 a logged set without a
  recorded value (no `t`, no weight, no duration: a row the app laid out when the session was opened)
  doesn't count, and since 3.2 neither does the day's `sortOrder`, which moves when a day is added to or removed from its week; a week plan returns it unchanged, see `plan-v1.md` › "Week plan"), `startTime`
  (since #942: the planned start time `"HH:mm"` on the iPhone's clock, only for a planned day that
  is not started and has nothing logged; missing otherwise; part of the checksum when present),
  `ratedPerSet` (since #1091, on a strength day with logged sets: `true` when it was logged in the
  app with a rating per set, `false` for a day from a history import or a scanned weekly sheet, which
  may carry one rating per row of equal sets; see `calculation-rules.md` › "Fatigue over the sets").
- **Exercise on the day:** `exerciseId` (missing if the exercise, or the substitute its sets were logged for, was deleted; then `name` is
  given), `loggedExerciseId` (only for a substitute), `status`, `note` (missing if empty), `plan`
  (rows), `log` (rows, missing without logged sets), `dailyForm` (the athlete's answer to the
  day-form suggestion for this exercise: `accepted` or `dismissed`; missing while unanswered or never
  offered; not part of the checksum). Order = order on the day.
- **Ride day (`cycling`):** as in `export-v1.md` › "Rides", but **without `result.samples`**. The
  raw data at 10-s intervals is only in the FIT files now. Since #856 a ridden session also carries
  `origin`, `unitKey` and `result.work` (the figures over the work seconds); export only, an import
  ignores them.

Ignore unknown fields; new fields can be added without a new version.

## Weekly series (`weeklySeries`)

Since issue #540, the course across all blocks is in the export as one row per week, so the blocks
don't have to be worked through for progress and stagnation. Since issue #649, the context file
carries only the weeks that begin in the 26 weeks before `exportedAt`
(`InterchangeCompactExport.contextSeriesWeeks`), so it stays small with imported history; the
history file carries the same structure with the weeks that begin more than 8 weeks before its
`exportedAt` (`historySeriesWeeks`). These older rows no longer change, so the history doesn't have
to be rewritten with every export, and the overlap makes sure that even a somewhat older history
leaves no gap. Whoever reads both takes the context file's row for the same week (same `weekStart`
and `cycleId`). A week is a cycle, exactly as in the app's statistics; the values are computed by
the same package logic as the statistics, so app and file show the same numbers.

| Field | Meaning |
|---|---|
| `rulesVersion` | version of the calculation rules (currently `13`; since `2` (#516) the week's deload flag counts, since `3` (#667) the median of an even number of weeks is the mean of the two middle weeks, since `4` (#734) e1RM and planned weights read the exercise's personal load curve, since `5` (#746) the estimated FTP and MAP of a past day keep the rides of the year before with a discount and the estimated max HR the two years before, which changes `ftpThen`, `maxHrThen`, load and IF of older rides, since `6` (#745) a main lift's `focus.standing[].best` is the highest level of the running 1RM estimate, since `7` (#748) the bike's `focus.standing[].now` is the running FTP estimate from heart rate as a 20-minute value with `nowBand` and `nowSessions`, since `8` (#756) the estimated LTHR of a past day keeps a hard ride in full for a year and then with a discount of 1 beat per year until two years after it, which changes `lthrThen`, heart-rate zones and load of later rides, since `9` (#758) the estimated FTP and MAP of a past day don't fall below 90 % of a ride in the first year after it and count for up to two years, LTHR and max HR hold for five years with a discount of 1 beat per year after the first, and the running FTP estimate is carried forward with a discount for up to two years, even if the line's band is too wide, which changes `ftpThen`, `lthrThen`, `maxHrThen`, load, IF and `profile.thresholdEstimate`, since `10` (#862) the catalog's strain factors are the systemic load from the rubric, which changes the `strain` of strength sessions, since `11` (#1091) a later set at the same RPE carries less by the load curve's `fatigue` per set before it, which lowers the planned weights of later rows and changes the running 1RM estimate (every rated set of a day rated per set counts, the day together about as one set), `profile.loadCurves` and `profile.learnedFactors`; read an older export with fatigue 0 and one measurement per group of equal sets, since `12` the free rides from the Bike tab, which share one hidden container, count one row per calendar week (Monday first) instead of one row for all of them, since `13` (review 56) a week's `deload: false` is kept and a block that flags any week is no longer guessed by volume, which changes `deload` of short weeks). Goes up when a rule changes; don't compare values of different versions directly. |
| `columns.lifts`, `columns.rides` | column names of the two tables |
| `lifts` | exercise id of a main lift (`main_lift`, weight × reps) → rows, oldest week first; only weeks in which the exercise was planned or done |
| `rides` | rows, oldest week first; only weeks with at least one completed ride |

Shared columns: `weekStart` (date of the cycle's first day; for the free rides from the Bike tab, the first ride of the calendar week), `blockId`, `cycleId`, `deload` (`1` if
the week is flagged as a deload, `0` if flagged as none; for weeks without a flag, if the cycle's name
contains "Deload" or, in a block where no week is flagged, its planned hard sets are below 60 % of the
median of the block's weeks). All rules in detail:
`calculation-rules.md`.

| Column (`lifts`) | Meaning |
|---|---|
| `e1rmKg` | best estimated 1RM of the week from reliable sets (RPE ≥ 7, at most 8 reps); `null` without such a set |
| `hardSets`, `plannedHardSets` | hard sets done and planned (RPE ≥ 7; a set without a logged RPE counts with its planned one) |
| `firstSetRpe`, `plannedRpe` | mean over the week's days: RPE of the first work set and planned RPE of the top set |

| Column (`rides`) | Meaning |
|---|---|
| `rides` | number of completed rides |
| `minutes`, `kilojoules` | sums (rounded; `kilojoules` is `null` if no session measured work) |
| `avgPower` | time-weighted mean of the average power of the sessions with power, W |

The weekly series counts only sessions ridden in Capybara, no imported activities.

## Personal load curve (`profile.loadCurves`, since #734)

One entry per main lift with measurements (sets with RPE ≥ 7); missing without any. How the curve
is learned and where it applies: `calculation-rules.md` › "Personal load curve".

| Field | Type | Meaning |
|---|---|---|
| `exerciseId` | UUID | the main lift; its variations read the same curve |
| `slope` | Number | slope `s`, three decimals (limited to ±0.25 while in force): share = table share × exp(s × (e − 1) ÷ 10). Negative: long sets are harder than the table says |
| `deviation` | Number | one standard deviation of `slope` |
| `measuredDays` | Number | calendar days the curve learned from |
| `personal` | Bool | `true` from 20 such days: the app calculates with the curve. Otherwise with the table (`s = 0`) and the general fatigue (0.02) |
| `fatigue` | Number | since #1091: the learned fatigue `f` per set before (three decimals, limited to 0 to 0.06 while in force): share × exp(−f × sets before). Missing in exports before `rulesVersion` 11 |
| `fatigueDeviation` | Number | since #1091: one standard deviation of `fatigue` |

With a personal curve the working 1RM is a true single: with a negative slope it lies above what the
table would make of the same sets, and the weights of long sets lie lower.

## Learned factors (`profile.learnedFactors`, since #735)

One entry per variation with at least one measured day; missing without any. How the factor is
learned: `calculation-rules.md` › "Learned factor of a variation". Only the entered factor is stored;
the app recomputes these values from the whole history with every export.

| Field | Type | Meaning |
|---|---|---|
| `exerciseId` | UUID | the variation |
| `baseExerciseId` | UUID | its base exercise |
| `entered` | Number | the entered factor currently in force |
| `factor` | Number | the factor learned from the sets, three decimals |
| `deviation` | Number | one standard deviation as a share of the factor (0.03 = 3 %) |
| `measuredDays` | Number | calendar days whose sets measured the factor |
| `proposed` | Number | the factor the app suggests (to 0.01); missing as long as none is due |

## Running FTP estimate (`profile.thresholdEstimate`, since #712)

What the rides show about the FTP without a test being ridden. Missing as long as neither the floor
nor the heart-rate estimate stands. The rules are in `calculation-rules.md`.

| Field | Meaning |
|---|---|
| `watts`, `low`, `high` | the estimate and its range in W |
| `floorWatts` | floor: 95 % of the best 20 min of the last 90 days; missing without 3 such rides |
| `heartRateWatts`, `heartRateBand`, `rides` | estimate from heart rate at steady power, its spread (± W, 80 %) and the rides behind it (12 weeks); missing as long as it doesn't count |
| `thresholdHeartRate`, `thresholdHeartRateAssumed` | the threshold heart rate it is read at; `true` if it is 89 % of max HR instead of an entered (or since #736 learned) LTHR |
| `thresholdHeartRateSource`, `thresholdHeartRateRide` | since #736: where it comes from, `entered`, `learned` (95 % of the highest 20-minute heart rate of a hard ride, at least 85 % of max HR; `thresholdHeartRateRide` is that ride's start) or `assumed` (89 % of max HR) |
| `carriedFrom` | since #736: the ride day whose heart-rate estimate is carried forward because the last 12 weeks give no line that counts (since `rulesVersion` 9 at most 730 days, `heartRateWatts` with the discount of a day's FTP estimate; up to 8 at most 180 days without a discount; the spread grows by 1 % per week); missing for an estimate from the last 12 weeks |
| `aerobicHeartRate`, `aerobicWatts` | power at 80 % of the threshold heart rate from the same rides: the base curve |
| `proposedWatts` | the step the app offers the athlete; missing without a suggestion |
| `segments` | the steady stretches that count from the last 14 weeks (with `carriedFrom`, of the last 828 days, up to `rulesVersion` 8 of the last 278): `date` (start of the ride), `seconds`, `watts`, `heartRate` |

The entered FTP (`power.thresholdWatts`) stays what the app uses for zones, targets and load; the
estimate never changes it by itself.

## Power profile history (`profile.powerHistory`, since #631)

The power profile has a history like the 1RMs: entries, oldest first, each with `validFrom` and the
values that apply from that day (`sprintWatts`, `anaerobicWatts`, `mapWatts`, `thresholdWatts`,
`maxHeartRate`, `thresholdHeartRate`). A missing value is that of an older entry. Missing entirely
as long as no value has been entered.

Every evaluation of a ride (zones, IF, training load) takes the values of its day
(`PowerProfileTimeline`): the newest entry or the starting value of a session ridden in Capybara on
or before the day; the current profile applies from its test date (a value deleted there is missing
from then on). Before that, **estimated** from the rides of the time (since `rulesVersion` 5, #746:
FTP = 95 % of the best 20 min, MAP = best 5 min of the rides of the 365 days up to the day, a ride
older than 90 days with a discount of 0.5 % per week beyond that, each from at least 3 rides; since
`rulesVersion` 9 (#758) of the 730 days, the discount up to 365 days at most 10 %, after that again
0.5 % per week; before that only the 90 days up to the day without a discount; since #743 LTHR =
95 % of the highest 20-minute heart rate of the hard rides (best 20 min at least 95 % of their day's
FTP; not below 85 % of max HR), since `rulesVersion` 8 (#756) of the 730 days up to the day, a ride
older than 365 days with a discount of 1 beat per year beyond that, since `rulesVersion` 9 (#758)
of the 1826 days, before that only of the 365 days without a discount; max HR = the highest heart
rate held for 5 s from 730 days before the day to the end of its calendar year, since
`rulesVersion` 9 from 1826 days and with the same discount as the LTHR, from 150, up to
`rulesVersion` 4 only of the calendar year; in detail in `calculation-rules.md` › "Power profile of a
day"); without enough rides, the oldest known value. The LTHR counts only if the current
profile has one; then the heart-rate zones come from it (Coggan, since #849: Z1 < 69 %, Z2 69–83 %,
Z3 84–94 %, Z4 95–105 %, Z5 ≥ 106 %; before that Friel with 81/90/94/100 %), otherwise from max HR
(60/70/80/90 %).

## Imported activities (`activities`, since #592)

Activities the athlete imported from the Strava archive or as a FIT, GPX or TCX file (Ride › All
rides › Import activities), with their figures, **without series**. The context file lists those of the
last 8 weeks before `exportedAt` (`InterchangeCompactExport.contextActivityDays`), the history all
of them. Both tables are missing if there are none; a coached athlete never has any. Sessions
ridden in Capybara are not here but with their blocks.

| Column (`columns.activities`) | Meaning |
|---|---|
| `id` | id of the activity |
| `start` | start time (date as everywhere) |
| `sport` | `ride`, `indoorRide`, `run`, `walk`, `hike`, `swim`, `strength`, `other`; tolerate unknown values |
| `name` | title (from `activities.csv` or the file; empty if there is none) |
| `movingSeconds`, `elapsedSeconds` | moving time and total time including pauses, s |
| `distanceKm`, `ascentM` | distance (two decimals) and elevation gain |
| `avgPower`, `maxPower` | W |
| `avgHr`, `maxHr` | heart rate, beats/min |
| `avgCadence` | cadence while pedalling, 1/min |
| `kcal` | energy according to the file |
| `source` | `stravaArchive` or `file` |
| `ftpThen`, `maxHrThen`, `lthrThen` | since #631, rides only: FTP (W), max HR and LTHR of the ride's day, with which zones, IF and load are computed (`lthrThen` only if the profile has an LTHR) |
| `estimatedThen` | since #631: which of these values are estimated, comma-separated (`threshold`, `maxHeartRate`, `thresholdHeartRate`); `null` if none |

`activityNotes` maps an activity's id to its description (only activities with a description, only
those in the same file's table). Missing values are `null`. Whoever reads both files takes the
context file for the last 8 weeks: it is fresher, and an activity missing there was deleted.

## Training load (`trainingLoad`, since #594)

One shared load for strength and bike, the same numbers as in the Progress tab ("Load" card). The
app computes it from the data with every export; it is not stored. What counts is the profile's
sessions trained in Capybara and the imported rides (`ride`, `indoorRide`); other imported sports
don't count. The context file has the weeks and blocks of the last 26 weeks (a block counts by its
end) and the sessions of the last 8 weeks, the history all sessions and since #649 the weeks and
blocks that lie more than 8 weeks back; where they overlap, the context file wins (a week by
`week`, a block by `blockId`). Missing entirely as long as there is no session.

**Load per session** (`TrainingLoad`, constants in `rules`; one hour at threshold = 100):

- Ride with power (`method` `power`): hours × (NP ÷ FTP)² × 100. NP from the recording, otherwise
  the average power. FTP is the one the ride was started with; for rides without one (before #462,
  imported) that of its day from the power profile history (since #631, see above, estimated too).
- Ride without power but with heart rate (`heartRate`): hours × (avg HR ÷ threshold HR)² × 100,
  with threshold HR = the day's LTHR if the profile has an LTHR (#631), otherwise
  `thresholdHeartRateShare` × the day's max HR (also from the history).
- Otherwise (`sessionRPE`): RPE × minutes ÷ `minutesPerLoadPoint` (6). Strength takes the mean RPE
  of the rated work sets, without a rated set `defaultStrengthRPE` (7); a ride without RPE
  `defaultRideRPE` (5). The duration of a strength session is the stopwatch time, without it
  `fallbackSecondsPerSet` (180 s) per set, at most 4 hours. Since #667 a stopwatch time under 30 s
  per set counts as none: the sets were entered afterwards.
- The intensity (NP ÷ FTP, HR ÷ threshold HR) is capped at 1.5.

**Fitness, fatigue, form:** exponentially weighted means of the daily load over `fitnessDays` (42)
and `fatigueDays` (7) days, form = fitness − fatigue, each after the day. Both start on the data's
first day with the mean daily load of the first `fitnessDays` days, not at 0. A skipped strength
day doesn't count, even if sets are logged on it.

| Column (`columns.weeks`) | Meaning |
|---|---|
| `week` | Monday the week begins on |
| `strength`, `ride`, `total` | load of the week |
| `strengthSessions`, `rideSessions` | number of sessions |
| `rideMinutes` | ride time |
| `fitness`, `fatigue`, `form` | curve on the week's last day (in the running week: today) |

| Column (`columns.blocks`) | Meaning |
|---|---|
| `blockId`, `name` | the block (training blocks that have begun, without the container for free rides) |
| `start`, `end` | first day to the end of the last day, for the running block up to the export; a block that has ended (closed, or left open when a later block began) ends after its last trained or skipped day, and its deload weeks end there too |
| `weeks` | length in weeks (at least 1) |
| `rideHoursPerWeek`, `rideLoadPerWeek`, `strengthLoadPerWeek` | per week in the block |
| `best5minW`, `best20minW` | best 5- and 20-min power of all rides in the block (trained and imported): what was ridden, not a measure of form (for that, `profile.thresholdEstimate`, since #748) |

| Column (`columns.sessions`) | Meaning |
|---|---|
| `date` | start of the session |
| `id` | id of the training day or the imported activity |
| `kind` | `strength` or `ride` |
| `imported` | 1 for an imported activity |
| `minutes`, `load` | counted time and load |
| `method` | `power`, `heartRate` or `sessionRPE` |
| `strain` | for strength, the sets' `Strain` sum as a cross-check |

## Focus (`focus`, since #658)

Only in the context file. These parts:

- `current`: the newest focus, as Claude wrote it as a plan with `kind: "focus"` (`plan-v1.md` ›
  "Focus"), plus `appliedAt` (when the athlete tapped Apply) and `createdBy`. Missing as long as no
  focus was adopted. Since #1146 its `focus.from` may lie ahead: then it hasn't begun yet.
- `inForce` (since #1146): the focus in force, in the same shape, only while `current` waits for its
  `from` and an earlier focus is in force until then; missing otherwise. The standing below and the
  extension's `focus` tool compare against `current`, the focus Claude plans the next block for;
  the app's card shows the focus in force.
- `standing[]`: every main lift of the library and the bike, independent of the focus, so targets
  and floors don't have to be guessed. Per entry `exerciseId` (missing for the bike), `name`,
  `unit` (`"kg"` = estimated 1RM, `"W"` = best 20 minutes), `now` and `nowDate`, `nowRecent`
  (`false` if `now` is older than six weeks), `best` and `bestDate`. The bike is only in it if
  there is a ride with a 20-minute value or the focus names it.
  - Since #708 a main lift's `now` is the app's **running 1RM estimate**: what the athlete can lift
    right now after all rated sets (rule in `calculation-rules.md` › "Running 1RM estimate"). With it
    `nowBand` (half the range in kg: with 80 % the true value lies within `now` ± `nowBand`),
    `nowSessions` (measured days of the last six weeks) and `nowDate` (last measured day). The
    smaller `nowBand` and the more `nowSessions`, the more reliable. The entered working 1RM stays
    in `oneRepMaxes`; if the two differ clearly, the app suggests to the athlete before training to
    adopt the estimate.
  - `recent` and `recentDate` (since #708): the highest daily value of the last six weeks without
    deload weeks; missing without one. Until #708 this was `now`.
  - Since #745 (`rulesVersion` 6) the `best` of a main lift with an estimate is its **highest
    level** up to the export and `bestDate` that level's day, no longer the highest daily value: a
    single day in top form (daily form varies by 4–5 %) thus doesn't become the best value for
    good. It can therefore lie below an earlier daily value and below `recent`.
  - Since #748 (`rulesVersion` 7) the bike's `now` is the **running FTP estimate**
    (`profile.thresholdEstimate`) as soon as heart rate carries it (`heartRateWatts` stands, also
    when carried forward), converted to 20 minutes (`watts` ÷ 0.95), so it stands in the same unit
    as `recent`, `best` and the targets. `nowBand` is half the range (`high` − `low`) ÷ 2 ÷ 0.95 in
    W, `nowSessions` the line's rides (`rides`), `nowDate` the newest ride with a stretch that
    counts, for a carried-forward estimate `carriedFrom`, and then `nowRecent = false`. The best 20
    minutes of the last six weeks drop as soon as no all-out ride was among them; form doesn't drop
    with them. The bike's `recent` and `best` stay the best 20 minutes.
  - Without an estimate (no rated sets, for the bike no heart-rate estimate, or an export from
    before `rulesVersion` 7), `now` is, as before, the highest value of the last six weeks,
    otherwise the last known one, and `best` the highest value ever; `nowBand` and `nowSessions` are
    missing then.
- `weeks[]`: the last 12 weeks (Monday first), the running one last: `start`, `rideHours`, `rides`,
  `strengthSessions` (own and imported rides, as in `trainingLoad`). From these the extension reads
  how often a weekly target was met.

## Example (context file, shortened and wrapped here)

```json
{"appVersion":"1.5 (60)","blocks":[{"createdAt":"2026-10-26T19:12:03.000+01:00","cycles":[{"accessoryProgression":{"config":{"repsDelta":0,"rirDelta":0,"setsDelta":0,"weightDeltaAbsolute":2.5},"type":"moreWeight"},
"days":[{"date":"2026-11-02T00:00:00.000+01:00","durationSeconds":3720,"exercises":[{"exerciseId":"C0FFEE00-0000-4000-8000-000000000001",
"log":[[0,5,140,7.5,null,412,0],[1,7,140,9,null,670,0]],"plan":[[5,7.5,null,null,0],[5,9,null,null,1]],"status":"planned"}],
"id":"DA100001-0000-4000-8000-000000000001","iteration":0,"note":"Knee slightly irritated","startedAt":"2026-11-02T18:02:10.000+01:00","status":"completed","tonnageKg":1680,"type":"strength"}],
"id":"C1C10001-0000-4000-8000-000000000001","isRoot":true,"iterations":1,"name":"Week 1","progression":{"config":{"repsDelta":0,"rirDelta":-0.5,"setsDelta":0,"weightDeltaAbsolute":0},"type":"moreWeight"}}],
"id":"B10C0001-0000-4000-8000-000000000001","name":"Autumn strength","plannedOneRepMaxes":{"C0FFEE00-0000-4000-8000-000000000001":175},"startDate":"2026-11-02T00:00:00.000+01:00","status":"active","trainingWeekdays":[2,4,6]}],
"categories":["Back","Core","Main Lifts"],"columns":{"exercises":["id","name","kind","target","load","baseExerciseId","oneRepMaxFactor","category","catalogKey","weightStepKg","systemicLoad"],"loggedSets":["setIndex","reps","weightKg","rpe","durationSeconds","t","skipped"],"oneRepMaxValues":["exerciseId","kg","source"],"oneRepMaxes":["exerciseId","kg","source","since"],"plannedSets":["reps","rpe","weightKg","durationSeconds","amrap"]},
"exercises":[["C0FFEE00-0000-4000-8000-000000000001","Squat","main_lift","reps","loaded",null,null,"Main Lifts","capy.exercise.squat",null,1]],
"exportedAt":"2026-11-23T20:15:00.000+01:00","file":"context","format":"capybara.export","formatVersion":2,"generation":42,"historyCurrent":true,"historyGeneration":41,
"oneRepMaxes":[["C0FFEE00-0000-4000-8000-000000000001",182.5,"projected","2026-11-02T19:10:00.000+01:00"]],
"profile":{"createdAt":"2026-03-01T09:15:00.000+01:00","id":"0B7E1C5A-2D4F-4E8A-9C3B-6A1D2E3F4A01","name":"Alex"},"rideTemplates":[],"unitPreference":"kg"}
```
