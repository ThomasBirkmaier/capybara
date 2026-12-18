# Capybara server for Claude Desktop (MCP, issue #524)

Optional, Mac only. A small program that Claude Desktop starts and that answers targeted questions
about the training data ("last 6 weeks of squats", "e1RM trend since 2025", "review of the last
block"), instead of Claude reading the large export files itself. It also checks a plan with exactly
the rules of the app's import and only then puts it as a `.capyplan` into the exchange folder's
subfolder `Plans/`.

What it does **not** do: it never touches the app or its database, never changes the export files,
overwrites no plan and opens no network connection. It only reads the exchange folder (usually
iCloud Drive › Capybara-Claude, including the coached athletes' subfolders under `Athletes/`) and only
writes new `.capyplan` files into `Plans/` there and the coach notebook `Coach/coach-notes.json`
(`notes-v1.md`). Without the server, planning works as before through the files
(`claude-desktop-anleitung.md`).

Code: `Packages/CapybaraMCP/` (`CapybaraMCPCore` with all rules and tests, `capybara-mcp` as the
program). It uses the package `CapybaraTraining` for the formats (`capybara.export` v2,
`capybara.plan` v1) and the plan check (`InterchangePlanValidator`, `InterchangeWeekPlanValidator`),
so server and app never judge differently.

## Version history

- **1.7.0** (#625): reads the export files from `Export/` and finds plans in `Plans/`,
  `Plans/Imported/` and `Plans/Rejected/` (`export-v2.md` › "Folder structure"). As long as the app
  hasn't moved a folder from before #625, it also reads the old places (loose files in the folder,
  `imported/`, `rejected/`, `athletes/`).
- **1.8.0** (#631): passes on the power profile's LTHR (`thresholdHeartRate`).
- **1.9.0** (#631): the plan format knows heart-rate targets in ride templates relative to the LTHR
  (`heartRateReference`).
- **1.10.0** (#649): built for few tokens. `profile`, `week_details` and `ride_templates` deliver
  everything Claude used to read raw from the context file; the series answer with 16 weeks when no
  period is given, as tables (`columns` once, then rows); `format_doc` gives one section of the plan
  format; a checked plan stays in the server as a draft (`draft`) that `patch_plan` changes in place
  and `save_plan` saves, instead of being sent again every round.
- **1.10.1** (#667): only the packed format description changes (`rulesVersion` 3 of the weekly series).
- **1.12.0** (#661, #662): `planning_guide` returns only the guide's core, and with `topic` one topic
  (block, strength and bike, complaints and breaks, week, review, history, weekly sheet); the server
  keeps the coach notebook with `coach_notes` and `update_coach_notes`, which the app shows as
  "Coach notes".
- **1.13.0** (#658): knows the focus: the tool `focus`, focus files (`"kind": "focus"`) in
  `validate_plan`/`save_plan`, and warnings where a block plan doesn't fit the focus.
- **1.14.0** (#708): `profile` and `focus` show the app's running 1RM estimate with its band.
- **1.15.0** (#712): `profile` shows the app's running FTP estimate with its band.
- **1.16.0** (#720): a block plan may replace a block that hasn't begun yet with `replacesBlockId`;
  `validate_plan` says whether that is allowed.
- **1.17.0** (#734): all e1RM values of the tools read the sets through the app's personal load curve,
  and `profile` shows it (`loadCurves`).
- **1.18.0** (#735): `list_exercises` and `block_review` show for each variation the factor the app
  learned from its sets, and its proposal (`learnedFactor`, `proposedFactor`).
- **1.19.0** (#736): `profile` › `estimate` shows whether the FTP estimate is carried across a gap
  (`carriedFrom`), and where the LTHR comes from (`thresholdHeartRateSource`, with
  `thresholdHeartRateRide` for `learned`).
- **1.20.0** (#746): only the packed format description changes (`rulesVersion` 5: the estimated FTP,
  MAP and maximum heart rate of a past day hold through quiet phases).
- **1.21.0** (#745): a main lift's best in `focus` (`best`, `bestDate`) is the highest state of the
  running 1RM estimate instead of the highest daily value (`rulesVersion` 6).
- **1.22.0** (#748): the bike's "now" in `focus` is the running FTP estimate from heart rate as a
  20-minute value with `nowBand` (± W) and `nowSessions` (rides of the line) once heart rate carries
  it; otherwise, as before, the best 20 minutes of the last six weeks (`rulesVersion` 7).
- **1.23.0** (#756): only the packed format description changes (`rulesVersion` 8: the estimated LTHR
  of a past day holds a hard ride for a year and then loses one beat per year, instead of dropping
  out after a year).
- **1.24.0** (#758): only the packed format description changes (`rulesVersion` 9: the estimated FTP
  and MAP of a past day fall to at most 90 % of the ride while it is younger than a year; LTHR and
  maximum heart rate hold for five years and lose one beat per year; the running FTP estimate is
  carried for up to two years and fades meanwhile, instead of falling to the floor after 180 days).
- **1.25.0** (#762): `validate_plan`/`save_plan` also check and save a revision of the running block
  (`"kind": "revision"`): it only changes open days (exercises, ride, date, week, note), deletes or
  adds days and appends weeks on request. The summary names per day what happens (`change`, `dayId`,
  `week`, `from`, `to`, `newNote`, `exercises`, `ride`), plus `newWeeks`,
  `untouchedTrainedOrPastDays`, `endsBlock` and `factorChanges`; `format_doc` has the section
  `revision` for it, the guide the chapter "Den laufenden Block umbauen" in the topic `injury`. The
  packed guide adds that watts per heartbeat of the same session scatter by about 2.4 % per ride
  (fitter only from 6 % between two rides or 4 % between the means of two each).
- **1.26.0** (#765): only the packed guide changes: the new topic `methods` (block type and reps,
  volume per muscle, rides by goal, beginners, goals), rules as reasoned standards instead of rigid
  bans, and a model note in the core (written for Claude Opus 5.5; another model says so at the start).
- **1.27.0**: only the packed format descriptions change: `export-v1.md` and `export-v2.md` are now
  in English, with the same content and English example values.
- **1.28.0**: the packed plan format `plan-v1.md` is now in English too, and so are the headings
  `format_doc` cuts its sections by and the section titles it returns; the section names (`block`,
  `week`, …) stay the same.
- **1.29.0** (#847): only the packed `export-v1.md` changes: it says how a ride segment's
  `timeInTarget` is judged (as on the ride screen: one-value power targets ±5 %, 5-second power
  mean, the first seconds of a segment left out).
- **1.30.0** (#849): only the packed `export-v2.md` changes: heart-rate zones from the LTHR follow
  Coggan (69/84/95/106 %) instead of Friel.
- **1.31.0** (#852): only the packed `export-v1.md` changes: a ride's `formChanges` also list the
  heart-rate brake's steps, with `watts` for one segment.
- **1.34.0** (#862): `list_exercises` shows each exercise's muscle shares (`muscles`), filters by
  `muscle` and finds names by their words in any order; `validate_plan` and `save_plan` warn about a
  new exercise that looks like one in the library (`similarExercise`) and about a new lifting
  exercise without muscle shares (`missingMuscleShares`). The planning guide asks to search the
  library before every new exercise.
- **1.36.0** (#856): the packed guide says Claude may add missing ride templates in a block plan or
  revision (`rideTemplates`) and that the app brakes long easy ERG segments by heart rate (#852);
  `ride_templates` says the first too, and `planning_guide` lists the topic `methods`.
- **1.37.0** (#855): a revision may remove weeks of the running block (a week it leaves without
  days goes by itself, `removeWeeks` names one, such as an already empty week); `validate_plan`
  names them under `summary.removedWeeks` and the block's last day afterwards under `summary.lastDay`.
- **1.38.0** (#873): rides compare by template lineage (`basedOn`) and segment durations;
  `ride_templates` shows `basedOn`, `validate_plan` says per new template whether its rides compare
  (`comparableWith`) or start a new version. New tool `ride_history`, one ride unit ride by ride with
  its series of work intervals and the trend; needs an export with `cycling.unitKey`, `origin` and
  `result.work` (`export-v1.md` › "Rides"). The guide's core names it, topics methods and review
  point to it.
- **1.39.0** (#862): `list_exercises` shows each exercise's systemic load per hard set
  (`systemicLoad`); `weekly_series` adds per week the hard sets per muscle (direct muscles count 1,
  other shares of at least 15 % count 0.5) and the systemic load, done and planned (`muscleColumns`,
  `muscles`; `includeMuscles` false leaves them out).
- **1.40.0** (#862): a plan's `newExercises` may give a `systemicLoad`, and `exerciseAdjustments`
  may set an exercise's `systemicLoad` and `muscleShares` besides a variation's factor;
  `validate_plan` lists them in `factorChanges` (`systemicLoad` and `muscleShares`, each `from`/`to`)
  and sums up a block plan per week (`summary.muscleWeeks`: `week`, planned `systemicLoad`, planned
  `hardSets` per muscle, counted like `weekly_series`, with the plan's new exercises and adjustments).
- **1.41.0** (#891): `validate_plan` rejects values no person reaches, as the app does: a weight or
  start 1RM above 1,000 kg, a timed set above 3,600 seconds, a ride segment above 6 hours, a ride
  above 24 hours, a power, cadence or heart-rate value above 3,000 W, 250 rpm or 250 bpm
  (`valueTooLarge`, `invalidRide`), and plan days before 1990 or more than two years ahead (also a revision's moved
  or new day), history days before 1990 (`dateOutOfRange`); a new ride template above 24 hours or 250 rpm.
- **1.42.0** (code review L46): in `weekly_series`' muscle table a done extra set without a logged
  RPE counts with the slot's last planned set, the row the app repeats for added sets (before: the first).
  `validate_plan` also refuses more than 500 `newExercises`, 200 `rideTemplates`, 1,000
  `exerciseAdjustments` or a ride or template with more than 300 segments (`tooManyEntries`).
- **1.43.0** (#919): a set row without a check-off, weight or held time (the app lays one out per
  planned set when a session is opened) no longer marks a day `logged` in `week_details` or a block
  as begun. `week_details`' `sheetCode` ends in a check over the week and its strength days
  (`…-W2-A7`); `validate_plan` refuses a log whose check no longer fits, a log date more than 28 days
  from the planned day (`logDateFarFromPlan`), and a revision's new day that its week already holds
  (`revisionNewDayExists`).
- **1.44.0**: the planning guide (topic methods) asks for a cadence target on every segment of a new
  ride template, as the built-in template of the same kind has; without one the app shows none.
- **1.45.0** (#936): a ride template's segment may hold the heart rate (`heartRateHold`, against the
  LTHR); `validate_plan` and `save_plan` check it as the app does, the packed guide says how to plan
  zone 2 by heart rate, and `ride_history` leaves the hold's steps out of the brake's deepest cut.
- **1.46.0** (#942): `week_details` names a planned day's `startTime` (`HH:mm`); `validate_plan` and
  `save_plan` check the `startTime` of block plans, week plans and revisions as the app does.
- **1.47.0** (#946): the packed planning guide says how the app recognises an RPO 1-12 FTP test
  ("RPO 1", 60 s free, then "RPO 12", 720 s free) and proposes its FTP after the ride.

## Setup

1. On the iPhone, in Capybara under **Settings › Claude exchange**, choose the folder (if not done yet)
   and tap **Export now** once.
2. On the Mac, build and pack in the repo (needs Xcode):

   ```bash
   DEVELOPER_DIR=/Applications/Xcode.app Packages/CapybaraMCP/Extension/build-mcpb.sh
   ```

   The script builds the server, checks briefly that it answers, and writes
   `Packages/CapybaraMCP/.build/capybara.mcpb`.
3. Double-click `capybara.mcpb` (or drag it into Claude Desktop under **Settings › Extensions**) and
   choose **Install**. iCloud Drive › Capybara-Claude is preset as the folder; if the exchange folder
   lives elsewhere, choose the right one there.
4. If macOS asks whether Claude may access iCloud Drive: allow it.
5. Start a new conversation in the Claude Desktop project for Capybara. The Capybara tools appear
   under the tools icon; Claude calls them by itself.
6. Since version 1.6.0 (#620) the extension brings the planning guide (`claude-desktop-anleitung.md`,
   section "Text zum Einfügen") and the format descriptions (`plan-v1.md`, `export-v2.md`,
   `export-v1.md`) along. A fixed one-liner as project instruction is then enough (it's in
   `claude-desktop-anleitung.md`), and the project knowledge can go.

**New version:** the app brings it along. When the app is built, the build phase "Pack Claude
extension" (`Packages/CapybaraMCP/Extension/pack-into-app.sh`) builds the extension too and puts it,
with this guide and `version.txt` (version and a checksum over server code, manifest, guide, formats
and the sources of `CapybaraTraining`, whose validators decide what a plan may do), into the app
bundle; the same `version.txt` is also inside the extension under `docs/`. With the next export the
app copies the three files into the exchange folder's subfolder `Claude Desktop/` when a different
`version.txt` lies there; iCloud brings them to the Mac. There, double-click `Claude
Desktop/capybara.mcpb` and choose **Install** (Claude Desktop replaces the old extension, the chosen
folder stays).

`planning_guide` compares the `version.txt` in the folder with the built-in one and tells Claude when
a newer version lies there, or the same number with a different checksum; it never offers an older
one. Claude then reminds the athlete. If the extension can't read an export file, the message names
the version waiting in the folder. If building the extension fails, the app still builds (with a
warning) and copies nothing. A changed guide or changed server code gets a new version number
(`MCPServer.version` and `manifest.json`; a test keeps both equal).

Without the extension package it also works by hand: `swift build -c release` in
`Packages/CapybaraMCP`, then an entry under `mcpServers` in `claude_desktop_config.json`:
`"capybara": {"command": "<path>/capybara-mcp", "args": ["--folder", "<exchange folder>"]}`.

## Tools

| Tool | Answer |
|---|---|
| `planning_guide` | since #620 (1.6.0): the planning guide packed at build time, as Markdown; Claude calls it at the start of every conversation. Since #661 (1.12.0) only the core (section "Text zum Einfügen"); with `topic` (`block`, `methods`, `concurrent`, `injury`, `week`, `review`, `history`, `log`) exactly one topic (section "Thema <name>: …"; the list is `GuideLibrary.topics`, a test keeps core and topics small) |
| `format_doc` | since #620: one format description (`name`: `plan-v1`, `export-v2` or `export-v1`) as Markdown; since #649 optionally only one section of `plan-v1` (`section`: `block`, `week`, `history`, `log`, `focus`, `revision`, `example`; the mapping to headings is `GuideLibrary.planSections`, a test keeps it complete) |
| `export_status` | `exportedAt` and `generation` of both files, whether the history lags behind, waiting (in `Plans/`, `plansFolder`), imported and rejected plans (since #649 the five newest of each plus `importedPlanCount`/`rejectedPlanCount`, only the newest rejected one with the app's error report, cut to 2,000 characters); the profile's `athleteId`, for the own profile the coached athletes' folders (`coachedAthletes`) |
| `list_athletes` | since #579: the own profile and every coached athlete with name, id (= `athleteId` of their plans), folder and export time |
| `profile` | since #649: name, `athleteId`, unit, power profile (FTP, MAP, anaerobic, sprint, maximum HR, LTHR, test date, the history's last entries; since #712 (1.15.0) `estimate`, the running FTP estimate from the rides: `watts` with `low`–`high`, `floorWatts`, `fromHeartRateWatts` ± `bandWatts` from `rides` rides, `thresholdHeartRate`, `aerobicWatts` at `aerobicHeartRate`, `proposedWatts`, since #736 (1.19.0) `carriedFrom` and `thresholdHeartRateSource`/`thresholdHeartRateRide`; missing in an older export), current 1RMs (table), since #708 (1.14.0) `oneRepMaxEstimates` (running 1RM estimate per main lift: `kg`, `bandKg` = ± band, `sessionsIn6Weeks`, `lastMeasured`; missing in an older export), since #734 (1.17.0) `loadCurves` (load curve per main lift: `personal` from 20 measured days, `measuredDays`, `slope` ± `slopeDeviation`, `tenRepsToFailureVsChartPercent` = how much lighter (negative) or heavier than the RPE table ten reps to failure turn out; missing in an older export or without rated sets), categories, running, planned and last finished block with `trainingWeekdays`, `sessionTiming` (medians of the last 12 strength days: duration, time to the first set, rest between sets, sets) and `recentRides` (rides of the last 8 weeks with NP and bests) |
| `focus` | since #658 (1.13.0): the focus in force (`current`: adopted on, by whom, note; without a focus a hint), per entry (`entries`) stance, note, since, goal with date, floor, now (with `nowRecent`), best, distance to the goal and `belowFloor`; per weekly goal (`weekly`) minimum, met and decided ones of the last 12 weeks and the running week; plus `figures` (all main lifts and the bike: now, best with date; since #708 "now" for strength is the running 1RM estimate with `nowBand` and `nowSessions`, `recent` the highest value of the last six weeks; since #745 (1.21.0) `best` for strength is the estimate's highest state; since #748 (1.22.0) "now" for the bike is the FTP estimate from heart rate as a 20-minute value with `nowBand` and `nowSessions`, `recent` and `best` stay the best 20 minutes) and `weeks` (bike hours, rides, strength sessions of the last 12 weeks) as tables. The same rule as the card "Where you stand" |
| `week_details` | since #649: one week (`block`: name, id or the block part of a sheet code; `week`: id, name or number; default: running block, the week containing today) with `blockId`, `weekId`, `sheetCode` and per day `dayId`, `checksum`, date, `startTime` (since #942), weekday, status, `sheetDay`, times, exercises in short (`5@8, 3× 5@7.5`) and ride; plus the block's other weeks |
| `ride_templates` | since #649: the context file's interval library as a table (id, name, category, minutes, segments, since #856 `basedOn`), optionally `category`; with `id` one template in full |
| `coach_notes` | since #662 (1.12.0): the athlete's coach notebook (`Coach/coach-notes.json`, format `capybara.notes` v1, `notes-v1.md`) as far as it reads (unreadable entries are left out, `unreadableEntries` counts them); without a file `exists: false`. A notebook that names another athlete than the folder's counts as missing, as in the app, and is never overwritten |
| `update_coach_notes` | since #662: changes single entries (`changes`: each with `section` `issues`, `agreements`, `decisions`, `week` or `preferences`, for the three lists with `id`; `set` with the fields that change, `null` clears an optional field; or `remove: true`) and saves the notebook if it keeps all limits of `CoachNotesValidator`, else it names every violation and saves nothing. Only entries that really changed against the file get a new `updatedAt` (the app marks those as "Changed"). Texts are saved without surrounding whitespace, an empty optional text counts as none, a week without days and note and empty preferences as missing. A new complaint without `status` is `watch`; `resolved` sets `resolvedOn` to today unless one comes along; a new decision without `date` and a new agreement without `since` carry today. An unreadable or newer file, one with unreadable entries and another athlete's notebook stay untouched; without a readable export it saves nothing |
| `list_exercises` | the library as a table with id, kind, goal, load, category, muscles (each group's share in whole percent, heaviest first, since #862), systemic load per hard set (`systemicLoad`, since #862), base exercise, factor and current 1RM; filters `query` (part of the name, or since #862 its words in any order), `category`, `kind`, `muscle` (since #862: exercises with at least 15 % of that group, most first); since #649 without a filter only main lifts and the exercises of the last two started blocks and the planned ones (`omitted` counts the rest), `all: true` for everything |
| `exercise_history` | one exercise (`exercise`: name, unique part of a name, or id) in the period `from`–`to` (`yyyy-MM-dd`, default: last 6 weeks): per day block, week, status, planned and logged sets, e1RM per reliable set (RPE ≥ 7, 1–8 reps, as in the app), best e1RM, tonnage; also as a substitute exercise |
| `ride_history` | since #856: one ride unit (`ride`: template id, template or ride name or a unique part, `unitKey`, or a ride date `yyyy-MM-dd` for the unit ridden that day). Only rides trained in Capybara with a result, grouped by the export's `cycling.unitKey` (the app's comparison key); a template asked for by id or name counts in its current version (its key as written now, lineage from `rideTemplates[].basedOn`), its other versions are only listed with their count (`unit.otherVersions`, ask by their `unitKey`). In `from`–`to` (default: all), the newest `limit` (default 8, at most 20; `earlierRides` counts the rest), oldest first. `rides` (columns once): date, block, week, minutes, form %, NP, work watts and heart rate, watts per beat, decoupling, heart-rate recovery, time in target of the work intervals (the power target; in a segment the heart-rate hold worked in, #936, the heart-rate target), intervals in target, skipped segments, the brake's deepest cut, RPE, note (120 characters). `series`: per series of work intervals (equal length and target as written, the same recovery between them) done/planned, seconds, the ridden target (`low–high` after a form change or brake step), mean, lowest and highest power, first and last heart rate, cadence, time in target, modes, recovery watts and heart rate. `trend` over the rides listed: watts per beat first against last, from 4 rated rides the first two against the last two, a verdict (`fitter`, `lessFit`, `same`, `tooFew`) from 6 % or 4 % as in the app (`RideTrend`), the watts and heart-rate change, first and last time in target and work watts. With `detail: true` and a date: that ride with `ftpThen`, ERG overrides, cadence fade and one row per work interval. Without `ride`: the units of the last 12 weeks (`units`: name, rides, last, templateId, unitKey) and the free rides counted. Free rides form no unit; imported rides of the same name are only counted (`importedSameName`); a coached athlete gets no rides and a note; rides without `unitKey` or work values ask to open Capybara so it exports again |
| `weekly_series` | the weekly series (the same figures as the statistics) with block and week names, optionally only one main lift and a period, with or without bike weeks; since #649 put together from context and history file, without `from` the last 16 weeks (up to half a year ahead), as a table (`liftColumns`, rows per main lift) with `earlierWeekRows` for what was left out; since #862 also per week the hard sets per muscle and the systemic load, done and planned (`muscleColumns`, `muscles`, `earlierMuscleWeeks`) |
| `training_load` | since #594 (1.5.0): the combined training load of strength and bike as in the Progress tab: per week load for strength, bike and total, sessions, bike minutes, fitness (42 days), fatigue (7 days) and form; totals over the period `from`–`to` (start of week; since #649 default: the last 16 weeks, weeks, blocks and sessions as tables, `earlierWeeks`/`otherBlocks` count what was left out); every block in the period compared (bike hours and bike load per week, strength load per week, best 5- and 20-min power); with `includeSessions: true` also each session with its load and method; plus the constants (`rules`) |
| `list_activities` | since #592 (1.2.0): imported activities (Strava archive, bike computer) in the period `from`–`to` (default: last 8 weeks), oldest first, with sport, name, description, times, distance, elevation, power, heart rate, cadence, energy; plus totals per sport; optionally only one sport (`sport`: `ride`, `indoorRide`, `run`, `walk`, `hike`, `swim`, `strength`, `other`, or `cycling` for both kinds of ride). Sessions ridden in Capybara are not in it |
| `list_blocks` | all blocks, oldest first: id, status, start, end, weeks, days done/skipped/open |
| `block_review` | plan against actual for one block (`block`: name or id; default: running block): per week days and sets, per exercise planned against performed sets, mean planned against logged RPE, tonnage, e1RM per week, number of reliable sets, session durations, rides, day notes; since #603 (1.4.0) per variation under `variation` base exercise, base 1RM (frozen in the block, else current), current factor and `observedFactor` = mean weekly best e1RM / base 1RM, the basis for `exerciseAdjustments`; since #735 (1.18.0) next to it `learnedFactor` (learned from all the variation's sets against the base exercise's running estimate, see `profile.learnedFactors`), `learnedFactorDays` and `proposedFactor` when the app proposes a new factor |
| `validate_plan` | checks a plan (`plan`: JSON object or JSON text) like the app's import: a block plan, a week plan (`"kind": "week"`), or since #590 (1.3.0) past training (`"kind": "history"`, checked against all blocks of context and history file, with a summary per block and the heaviest set per main lift), or since #589 (1.5.0) the sets of a hand-filled weekly sheet (`"kind": "log"`, against the context file's blocks, with a summary per day, extra exercises and uncertain sets); all errors and warnings at once. Since #603 the summary of block and week plans lists the factor adjustments (`factorChanges`: exercise, old, new, reason; since #862 (1.40.0) also `systemicLoad` and `muscleShares`, each `from`/`to`, where the entry sets them); since #649 with `draft`, the id of the checked plan; since #638 (1.11.0) day dates count as the calendar day written (also plain `yyyy-MM-dd`), and it warns about a replaced own ride template, a block that was probably imported twice or overlaps, and a ride scaling whose sum gets capped; ride days for coached athletes are an error. Since #658 (1.13.0) also a focus file (`"kind": "focus"`, against the main lifts and the focus in force in the context file, summary with the changed entries and weekly goals), and a block plan gets warnings where it doesn't fit the focus (`focusLimitedPlannedHeavy`, `focusLiftMissing`, `focusWeeklyGoalShort`); since #720 (1.16.0) `summary.replaces` names the block a block plan replaces (`replacesBlockId`, an error if it has begun or is missing) or the one the app offers to update (`blockId`, `block`, `explicit`, `note`); since #762 (1.25.0) also a revision of the running block (`"kind": "revision"`, against checksums, weeks and library of the context file, summary per day); since #856 it checks a ride template's `basedOn`, and `summary.rideTemplates` of a block plan or revision says per new ride template whether its rides are compared with the earlier ones (`comparableWith`: the template whose rides they continue — the own template it replaces, or else its base) or start a new version (`newVersion`); since #862 (1.40.0) a block plan's `summary.muscleWeeks` gives per week the planned systemic load and hard sets per muscle |
| `patch_plan` | since #649: changes a draft (`draft`) in single places (`changes`: each with `path` as a JSON pointer, `op` `set`/`insert`/`remove`, `value`) and checks it again; answers like `validate_plan` with a new id. Drafts only live in the server's memory (after a restart Claude checks the plan once more), never on disk |
| `save_plan` | since #649 takes the id (`draft`) instead of the plan (`plan` still works), checks and saves only a plan without errors as `Plans/<fileName>.capyplan` (default: the block name, for a history `history <first day>`, for a weekly sheet `<block> <week> sheet`); if the file exists, `… 2.capyplan` is used; since 1.5.1 it saves no plan whose `newExercises` a file already waiting in the folder also creates (the app would reject the second); since #649 it answers only with file and folder |

Answers are JSON. Every query names in `source` which export it comes from.

**Coached athletes (since #579, 1.1.0):** every tool except `list_athletes`, `planning_guide` and
`format_doc` optionally takes `athlete` (name, unique part of a name, folder name or id from
`list_athletes`) and then works with the files in `Athletes/<name>/` instead of the own profile's.
Without `athlete` the own profile applies; `validate_plan` and `save_plan` then take the athlete the
plan's `athleteId` names. It checks as the app does: a plan for a coached athlete needs their id as
`athleteId`, a plan for the own profile may not carry another one. `save_plan` puts the plan into
`Plans/` in the athlete's folder, where the app offers it for them.

## Where the data comes from

- The **history file** delivers all blocks; blocks that are also in the **context file** (running,
  planned, last finished) the server takes from the context file, because it is rewritten after every
  save, the history only when the app goes to the background.
- If the history is still missing, the server answers with the context file's blocks only and says so.
- Weekly series and training load per week and block (since #649): the context file carries the last
  26 weeks, the history the rows older than 8 weeks; the server joins both, and where they overlap the
  context file's row counts.
- It reads the files anew with every question once their size or modification time changed.
- The server's check uses library, 1RMs, interval templates and blocks of the context file. On import
  the app checks once more against its current data, so whatever changed on the iPhone since the
  export shows up there at the latest.
