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
- **1.48.0** (#1059): only the packed `export-v1.md` changes: a power second just outside a ride
  segment's band counts in part in `timeInTarget` (3-second mean, credit gone 10 % beyond the band),
  and an interval counts as in target from 0.9; `ride_history` counts its intervals in target so.
- **1.49.0** (#1062): a week no longer scales its rides; `validate_plan` and `save_plan` refuse a
  week's `rideScalePercent` other than 0 (`weekRideScaleRetired`) and warn when a ride's target rises
  more than 3 % above the last ride of the same workout (`rideTargetJump`). `week_details` shows each
  ride's `targetW` with `lastRidden` (day, W), `changePercent` and `jump`; `validate_plan` lists a
  block plan's or revision's rides under `summary.rides`. Coach notebook decisions take `inPlan`
  (`false` while only noted, `true` once a saved plan carries it); `coach_notes` lists the open ones
  first.
- **1.50.0** (#1071): `week_details` adds `around` (the two days before and after the week from any
  block, with imported activities), `otherThisWeek` and `missedBefore`, each with kind, status, RPE,
  minutes, load and a `legs` mark; `ride_history` adds `strengthBefore`, `openW`/`openHr`,
  `formDownInRow` and a `hint` how to read turned-down rides; `training_load`'s hint says that form
  measures load, not readiness.
- **1.51.0** (#1074): `weekly_series` adds per main lift and week the running 1RM estimate after the
  week's last measured day and its band (`estimateKg`, `estimateBand`); `block_review` gives a main
  lift's change as `estimate` (start and end after its first and last measured day of the block, as
  on the app's block page, with bands, change in kg and %), the weekly bests stay beside it, and for
  the running or default block `readiness`, the signs for a deload as figures; new tool
  `compare_blocks` sets every begun block side by side. The estimate is worked out from the
  exported sets with the app's own code (`OneRepMaxEstimate`).
- **1.52.0** (#1073): the coach notebook becomes format version 2: a journal (`journal`), a recheck
  day per complaint (`recheckOn`), an end day for agreements and decisions (`until`), no length
  limits. `coach_notes` shows only what counts today, with each entry's age and each complaint's
  state, and counts the rest under `archived` (`archive`, `from`). An older extension refuses a
  version 2 notebook instead of dropping its new fields.
- **1.53.0** (#1075): `validate_plan` adds `summary.context` to block plans, revisions and week
  plans, numbers only: per week sessions, hard and free days and the planned load against the last
  four weeks, per written day sets, minutes and load, heavy legs next to a hard ride (also against
  trained and planned days around the plan), the days since the last session of each sport, a block
  plan's start 1RMs against the running estimate and the main-lift sets in kg (`plan-v1.md`,
  `calculation-rules.md` › "Planned figures").
- **1.54.0** (#1072): `export_status` adds `attention`, the points a coach would bring up now as
  plain facts (focus missing or old, complaints due or lapsed, sessions off their plan, long gaps,
  open decisions, wellbeing not asked for a while, a newer extension); new tool `session_review`
  sets one session against its plan; `focus` without a focus asks Claude to propose one; the guide
  gains the topic `coach` (reviewing a session and the week).
- **1.55.0** (#1098): `validate_plan` names the right place of a missing 1RM: the athlete's 1RM
  history (Progress, on the lift's page), not Settings.
- **1.56.0** (#1091): a later set at the same RPE carries less: the running estimate reads every
  rated set of a day logged in the app after the sets before it (the day's sets together weigh
  about one), `profile.loadCurves` carries the learned `fatigue`, `validate_plan`'s main-lift sets
  show each set's own weight, and an export of rules version 10 or older is read with the old
  rules (`calculation-rules.md` › "Fatigue over the sets").
- **1.60.0** (code review, plan import): `validate_plan` judges a revision by what it changes, as
  the app does: a week the app already left out of order (a missed ride caught up on the next
  week's first day) and the open days of a block closed early no longer refuse it; a library ride
  without its own name counts as already there when added twice; a replaced own ride template
  counts at its new length for the focus.
- **1.61.0** (#1112): `rideTargetJump` and `week_details`' `lastRidden` take the day's form only out
  of library rides (a ride in watts rode its watts as written) and round the result to 5 W.
- **1.61.0** (#1116): the packed calculation rules say that a ride logged by hand and the same
  ride imported count once in the training load.
- **1.61.0** (#1117): reviewing a session, a week or a block in one call: `session_review` with
  every set (planned and lifted kg, RPE delta, sets before, rest), the estimate before and after
  the day, the day-form answer, the sessions around it (imports too) and the notebook's journal and
  complaints; `week_details` with per-day findings and week totals and the app's current week;
  `block_review` and `compare_blocks` with the planned RPE of the sets done and without the days a
  closed block dropped; one shared rule for which sessions count; fewer false alarms in
  `attention`; `exercise_history`, `profile.loadCurves` and `validate_plan` with the fatigue over the
  sets; e1RM only for loaded exercises; unknown or wrongly typed arguments are named; an archived
  notebook entry is no longer changed out of view; two athletes of one name are never mixed up.
  `validate_plan` shows lighter rows without RPE (plan format since #1117) with their kg and names
  ramp-ups written with an RPE, which count as sets before. After the second testing round: in an
  export whose rules plan every set at the same kg, an RPE rise of about 0.5 a set is no finding;
  a cut `attention` list keeps the first point of every kind; a ride's short intervals are named
  beside the app's in-target count; `profile` and `week_details` say where a block's strength days
  lie once week plans moved them off its training weekdays (`strengthDaysOn`); `focus` explains the
  bike's 20-minute figure; the hints say what `rpe` in the tables around a day and
  `intervalsInTarget` mean.
  Also: `plan_days` gives a block's open days ready to edit into a
  revision or a replacing block; a notebook decision may carry a `limit` (a ride workout's watts, an
  exercise's kg or RPE), and `attention` (kind `limit`), `week_details` (`limitBreaches`),
  `session_review` (`findings`) and `validate_plan` (`summary.limitBreaches` for block plans and
  revisions) name the sessions and plans over it; a week plan's check shows the whole week after it
  (`summary.weekAfter`, with each ride's watts and the date a moved day came from), names a day moved
  past the block's last day (`summary.pastBlockEnd`), and `lastSessions` also counts the sessions
  still planned before the plan (`plannedStrength`, `plannedRide`).
- **1.62.0** (testing round 2 of #1117): `block_review` of a running block adds `soFar` (sessions and
  strength sets due by today, done, skipped and missed, against what lies ahead) and per exercise
  `plannedSetsDue`; `week_details` adds `againstPreviousWeeks` (the week's load against the mean of the
  four calendar weeks before, its systemic load done and planned against the four training weeks before,
  sets at RPE 9 or more); `validate_plan`'s `oneRepMaxes` keeps a main lift trained only through a
  variation (`via`), and `mainLiftSets` names the lift a variation's row counts for (`countsFor`).
- **1.63.0** (#1140): `load_block` loads a block as a draft (one that hasn't begun as a block plan
  replacing it, the running one as a revision of its open days that checks and saves only the days
  that differ); `patch_plan` addresses a day by `date` (+ `sessionType`) or `dayId`, names every
  failing change at once and cuts the summary to the touched days (`fullSummary`); `show_draft` shows
  a draft or a part of it; `plan_days` and `week_details` give the kg the app plans for a set without
  weight; `profile`, `plan_days`, `validate_plan` and `focus` mark a 1RM estimate without a measured
  day in six weeks as stale; `validate_plan`'s `hardDays` count heavy legs, a hard ride or a ride of
  150 minutes or more, with `heavyLiftDays` apart; `ride_history`'s trend carries `caveats`; an ERG
  interval the app counts in target is no short-interval finding; `format_doc` takes `skipShared`;
  `export_status` names the extension's version (`extension`).
- **1.64.0** (#1144): `session_review` (also for `lastTime`) and `ride_history` carry `effortsByHand`,
  how the athlete moved the efforts during the ride ("-10 % from interval 5 of 16 (260 → 235 W)"),
  and `attention` and the findings of a day name it; work intervals come from the targets before that,
  so an interval turned far down stays one. An interval moved while it ran has its `targetW` averaged
  over its seconds. `export-v1.md` and `calculation-rules.md` document
  `effortPercent` and `effortSegments` in `formChanges`.
- **1.65.0** (#1146): a focus may begin on a later day (`focus.from`, e.g. the first day of the block
  it was written for): `focus` shows `from` and `begun` in `current` and, while it waits, the focus in
  force until then (`inForce`, left out once `from` has come, even in an older export); `validate_plan` names the start day (`summary.startsOn`) and warns
  about one in the past (`focusStartInPast`); `export_status` counts an unchanged focus from its start.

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
| `planning_guide` | since #620 (1.6.0): the planning guide packed at build time, as Markdown; Claude calls it at the start of every conversation. Since #661 (1.12.0) only the core (section "Text zum Einfügen"); with `topic` (`block`, `methods`, `concurrent`, `injury`, `week`, `review`, `coach` (since #1072), `history`, `log`) exactly one topic (section "Thema <name>: …"; the list is `GuideLibrary.topics`, a test keeps core and topics small) |
| `format_doc` | since #620: one format description (`name`: `plan-v1`, `export-v2` or `export-v1`) as Markdown; since #649 optionally only one section of `plan-v1` (`section`: `block`, `week`, `history`, `log`, `focus`, `revision`, `example`; the mapping to headings is `GuideLibrary.planSections`, a test keeps it complete); since 1.63.0 (#1140) `skipShared: true` leaves out the headings a section shares with `block` (Ground rules, Structure) and names them at the end |
| `export_status` | `exportedAt` and `generation` of both files, whether the history lags behind, waiting (in `Plans/`, `plansFolder`), imported and rejected plans (since #649 the five newest of each plus `importedPlanCount`/`rejectedPlanCount`, only the newest rejected one with the app's error report, cut to 2,000 characters); the profile's `athleteId`, for the own profile the coached athletes' folders (`coachedAthletes`); since #1072 `attention` (`items`: `kind`, `date`, `text`; at most 8, but the first point of every kind is always listed, `more` counts the rest): what a coach would bring up now, computed from export and notebook in this order: a newer extension in the folder, complaints whose re-check date passed or that lapsed, sessions of the last 14 days off their plan (skipped, a strength day outside the block's training weekdays, an exercise left out or with fewer sets, a first set ≥ 1 RPE over plan, a ride turned down, braked, with skipped segments or under 90 % in target) unless the journal names the day or a weekly entry covers it, a sport without a session for 14 days or more while a block plans it within 14 days, no focus or one unchanged for 16 weeks, decisions with `inPlan: false`, no journal entry on wellbeing or the week for 14 days while the athlete trains, no notebook. Facts only, no rule; the guide has Claude raise at most two of them. Since #1117 (1.61.0) a long break (gap) comes before the sessions, sessions come newest first, the days that passed with nothing logged share one point, `moreKinds` says what the cut points are about; a day only counts by the shared rule (an archived block, a draft and the days a closed or superseded block left behind after its last trained or skipped day count nowhere), a planned day with sets logged is "started, not finished", today and later days are no finding, an imported activity of the same sport on an open day is named, a swapped exercise is named ("Leg Press instead of Squat"), a half-done exercise reads "n of m sets, then skipped", an RPE that rose by the last set, sets far easier than planned and reps under plan are findings; the training-weekday check only applies while at least 80 % of the block's strength days lie on those weekdays; a ride wholly in ERG is only under 80 % in target a finding, intervals whose average power fell under 95 % of their target (named beside the app's in-target count; since 1.63.0 (#1140) not an ERG interval the app counts in target, 90 % or more) and an RPE of 9.5 or more are; since 1.63.0 (#1140) `extension` (`version`, `changes`: the running extension and what its version changed) |
| `list_athletes` | since #579: the own profile and every coached athlete with name, id (= `athleteId` of their plans), folder and export time |
| `profile` | since #649: name, `athleteId`, unit, power profile (FTP, MAP, anaerobic, sprint, maximum HR, LTHR, test date, the history's last entries; since #712 (1.15.0) `estimate`, the running FTP estimate from the rides: `watts` with `low`–`high`, `floorWatts`, `fromHeartRateWatts` ± `bandWatts` from `rides` rides, `thresholdHeartRate`, `aerobicWatts` at `aerobicHeartRate`, `proposedWatts`, since #736 (1.19.0) `carriedFrom` and `thresholdHeartRateSource`/`thresholdHeartRateRide`; missing in an older export), current 1RMs (table), since #708 (1.14.0) `oneRepMaxEstimates` (running 1RM estimate per main lift: `kg`, `bandKg` = ± band, `sessionsIn6Weeks`, `lastMeasured`; missing in an older export), since #734 (1.17.0) `loadCurves` (load curve per main lift: `personal` from 20 measured days, `measuredDays`, `slope` ± `slopeDeviation`, `tenRepsToFailureVsChartPercent` = how much lighter (negative) or heavier than the RPE table ten reps to failure turn out; missing in an older export or without rated sets), categories, running, planned and last finished block with `trainingWeekdays`, `sessionTiming` (medians of the last 12 strength days: duration, time to the first set, rest between sets, sets) and `recentRides` (rides of the last 8 weeks with NP and bests); since #1091 (1.56.0) `loadCurves` also `fatiguePerSetPercent` (the fatigue per set in force, 0 in an export of rules version 10 or older), since #1117 (1.61.0) `fatigueLearnedPercent` ± `fatigueDeviationPercent`, `fatigueDays` (days rated set by set with two or more sets of RPE 7 or more of the lift) and `rpeStepPerSetSameKg` (the rise in RPE from one set of 5 at RPE 8 to the next at the same weight), and `loadCurvesHint`, which says why the fatigue reads 0 in an older export; since 1.63.0 (#1140) `oneRepMaxEstimates` also `ageDays` (days since `lastMeasured`) and `staleEstimates` names the main lifts without a measured day in six weeks |
| `focus` | since #658 (1.13.0): the focus (`current`: adopted on, by whom, note; without a focus a hint; since 1.65.0 (#1146) the newest focus with `from` and `begun` when it begins on a later day, and `inForce`, the focus in force until then), per entry (`entries`) stance, note, since, goal with date, floor, now (with `nowRecent`), best, distance to the goal and `belowFloor`; per weekly goal (`weekly`) minimum, met and decided ones of the last 12 weeks and the running week; plus `figures` (all main lifts and the bike: now, best with date; since #708 "now" for strength is the running 1RM estimate with `nowBand` and `nowSessions`, `recent` the highest value of the last six weeks; since #745 (1.21.0) `best` for strength is the estimate's highest state; since #748 (1.22.0) "now" for the bike is the FTP estimate from heart rate as a 20-minute value with `nowBand` and `nowSessions`, `recent` and `best` stay the best 20 minutes) and `weeks` (bike hours, rides, strength sessions of the last 12 weeks) as tables. The same rule as the app's focus card, against the newest focus (the card shows the one in force); since #1072 without a focus the hint asks Claude to propose one (saved only after the athlete's go); since 1.63.0 (#1140) each entry carries `nowDate` (the estimate's last measured day) and `reachedOnStaleEstimate` when a goal counts as reached on an estimate without a measured day in six weeks, with `hint` |
| `week_details` | since #649: one week (`block`: name, id or the block part of a sheet code; `week`: id, name or number; default: running block, the week containing today) with `blockId`, `weekId`, `sheetCode` and per day `dayId`, `checksum`, date, `startTime` (since #942), weekday, status, `sheetDay`, times, exercises in short (`5@8, 3× 5@7.5`) and ride; plus the block's other weeks. Since #1071 also `around` (the two calendar days before the week's Monday and after its Sunday, from any block, with the imported activities of those days), `otherThisWeek` (free rides and imported activities inside the week) and `missedBefore` (sessions of running blocks in the seven days before the week that were skipped or are still planned in the past without a recorded set); archived blocks and the planned days a closed block left behind are left out, and a planned day with recorded sets shows as `started`, each a table with date, weekday, block, week, kind (`strength`, `ride` or the activity's sport), status (`imported` for an activity, `missed` for an open past session), name (main lifts or ride name), the highest RPE (logged once trained, else planned; a ride's RPE after it), minutes, load (from `trainingLoad.sessions`, only what was done) and `legs` (1 when one of a strength session's exercises puts at least 50 % of its muscle shares on quads, glutes and hamstrings), with `aroundHint`. Since #1117 (1.61.0) `week` also takes a whole number, a date in the week (`yyyy-MM-dd`) or `current`, `next`, `previous`; without one the week the app shows as current (`RideTabStart.cycleIndex`: the week whose days span today, else the last one that began); days go by date and start (the sheet's `sheetDay` still counts in the app's order); a day whose time has come carries `rpe`, `load`, `findings` (as in `attention`) and, while planned, `shownStatus` (`missed` or `started`); `totals` sums up the week (sessions, done, skipped, missed, open, strength sets planned and done, minutes trained, load); a planned day a closed block left behind shows `shownStatus` `dropped` and counts only as `dropped`; a date outside every week of the block is an error; since 1.62.0 `againstPreviousWeeks` (load, systemic load done and planned, sets at RPE 9 or more, against the four weeks before); since 1.63.0 (#1140) per exercise `plannedKg` (the kg the app plans for each set without weight of a main lift or variation, in set order) |
| `ride_templates` | since #649: the context file's interval library as a table (id, name, category, minutes, segments, since #856 `basedOn`), optionally `category`; with `id` one template in full |
| `coach_notes` | since #662 (1.12.0): the athlete's coach notebook (`Coach/coach-notes.json`, format `capybara.notes`, `notes-v1.md`) as far as it reads (unreadable entries are left out, `unreadableEntries` counts them); without a file `exists: false`. A notebook that names another athlete than the folder's counts as missing, as in the app, and is never overwritten. Since #1073 only what counts on `today`: lapsed complaints, complaints resolved over 28 days ago, agreements and decisions past their `until` and journal entries before `journalFrom` (56 days back) are left out and counted per section under `archived`; `archive: true` gives the whole file, `from` (yyyy-MM-dd) an earlier `journalFrom`. Each entry carries `ageDays`, each complaint its `state` (`current`, `unconfirmed`, `lapsed`, `resolved`) and an open one its `recheckDay`; ended agreements and decisions carry `ended: true`; the journal comes newest first. `hint` names the unconfirmed and the recently lapsed complaints and warns from 3 MB of file size on |
| `update_coach_notes` | since #662: changes single entries (`changes`: each with `section` `issues`, `agreements`, `decisions`, `week` or `preferences`, for the three lists with `id`; `set` with the fields that change, `null` clears an optional field; or `remove: true`) and saves the notebook if it keeps all limits of `CoachNotesValidator`, else it names every violation and saves nothing. Only entries that really changed against the file get a new `updatedAt` (the app marks those as "Changed"). Texts are saved without surrounding whitespace, an empty optional text counts as none, a week without days and note and empty preferences as missing. A new complaint without `status` is `watch`; `resolved` sets `resolvedOn` to today unless one comes along; a new decision without `date` and a new agreement without `since` carry today. An unreadable or newer file, one with unreadable entries and another athlete's notebook stay untouched; without a readable export it saves nothing. Since #1073 also the section `journal` (`id` optional: a new entry gets `yyyy-MM-dd-n`, and the same day, kind and text again adds nothing; `date` defaults to today and may not lie ahead; `values` is an object of numbers), `recheckOn` on complaints (tomorrow to 56 days ahead; a change to an open complaint whose stored `recheckOn` has come needs a new one or `null`; any change to an unconfirmed complaint confirms it and is reported "(confirmed)"; resolving clears it) and `until` on agreements and decisions. No length limits, only the technical ceilings; a save that would make the file larger than the 4 MB the app reads is refused. `changed` marks an entry that had left the default view with "(back from the archive)". Since #1117 (1.61.0) a change to an archived entry that would leave it archived is refused with what it was (pick a new id, or reopen it with a status or a later `until`); "(back from the archive)" only marks an entry that is in view after the change |
| `list_exercises` | the library as a table with id, kind, goal, load, category, muscles (each group's share in whole percent, heaviest first, since #862), systemic load per hard set (`systemicLoad`, since #862), base exercise, factor and current 1RM; filters `query` (part of the name, or since #862 its words in any order), `category`, `kind`, `muscle` (since #862: exercises with at least 15 % of that group, most first); since #649 without a filter only main lifts and the exercises of the last two started blocks and the planned ones (`omitted` counts the rest), `all: true` for everything |
| `exercise_history` | one exercise (`exercise`: name, unique part of a name, or id) in the period `from`–`to` (`yyyy-MM-dd`, default: last 6 weeks): per day block, week, status, planned and logged sets, e1RM per reliable set (RPE ≥ 7, 1–8 reps, as in the app), best e1RM, tonnage; also as a substitute exercise. Since #1117 (1.61.0) the best over the range counts only days the exercise itself was done, not a substitute's; a planned set without its own weight carries `plannedKg` (the weight the app planned: the block's frozen 1RM, else the 1RM in Settings on that day, a variation's from its base × factor, through the load curve after the sets before it), a logged set `setsBefore` and `measuredKg` (the set read after those sets, as the running estimate measures it); per day `ratedPerSet` and `dailyForm`; e1RM and tonnage only for loaded exercises; `otherNamesLike` names other exercises whose names fit; a `to` after today reaches the days still planned (since 1.63.0 the description says so, #1140) |
| `ride_history` | since #856: one ride unit (`ride`: template id, template or ride name or a unique part, `unitKey`, or a ride date `yyyy-MM-dd` for the unit ridden that day). Only rides trained in Capybara with a result, grouped by the export's `cycling.unitKey` (the app's comparison key); a template asked for by id or name counts in its current version (its key as written now, lineage from `rideTemplates[].basedOn`), its other versions are only listed with their count (`unit.otherVersions`, ask by their `unitKey`). In `from`–`to` (default: all), the newest `limit` (default 8, at most 20; `earlierRides` counts the rest), oldest first. `rides` (columns once): date, block, week, minutes, form %, NP, work watts and heart rate, watts per beat, decoupling, heart-rate recovery, time in target of the work intervals (the power target; in a segment the heart-rate hold worked in, #936, the heart-rate target), intervals in target, skipped segments, the brake's deepest cut, RPE, since #1071 `strengthBefore` (`legs` or `upper` when a trained strength session started on the calendar day before the ride or earlier that day; legs as in `week_details`), `openW`/`openHr` (mean power and heart rate of the ride's first segment when it was ridden), note (120 characters). Since #1071 `formDownInRow` counts the newest listed rides in a row with form below 0 %, and `hint` says how to read a turned-down ride (once is the day's form, twice in a row repeat the step, more often check FTP and circumstances; not after a leg day). `series`: per series of work intervals (equal length and target as written, the same recovery between them) done/planned, seconds, the ridden target (`low–high` after a form change or brake step), mean, lowest and highest power, first and last heart rate, cadence, time in target, modes, recovery watts and heart rate. `trend` over the rides listed: watts per beat first against last, from 4 rated rides the first two against the last two, a verdict (`fitter`, `lessFit`, `same`, `tooFew`) from 6 % or 4 % as in the app (`RideTrend`), the watts and heart-rate change, first and last time in target and work watts; since 1.63.0 (#1140) a verdict of `fitter` or `lessFit` carries `caveats` (`kind`, `text`: `workWattsChanged` when the compared rides' work watts differ by more than 3 %, `lastRideAllOut` at RPE 9.5 or more, `intervalsMissed` when the last compared ride had 2 or more work intervals not in target) and `caveatHint`. With `detail: true` and a date: that ride with `ftpThen`, ERG overrides, cadence fade and one row per work interval. Without `ride`: the units of the last 12 weeks (`units`: name, rides, last, templateId, unitKey) and the free rides counted. Free rides form no unit; imported rides of the same name are only counted (`importedSameName`); a coached athlete gets no rides and a note; rides without `unitKey` or work values ask to open Capybara so it exports again; since 1.64.0 (#1144) `effortsByHand` per ride (the efforts moved by hand: percent, from which interval, planned and moved watts), and work intervals come from the targets before that |
| `weekly_series` | the weekly series (the same figures as the statistics) with block and week names, optionally only one main lift and a period, with or without bike weeks; since #1074 per lift week the running estimate after its last measured day (`estimateKg`, `estimateBand`); since #649 put together from context and history file, without `from` the last 16 weeks (up to half a year ahead), as a table (`liftColumns`, rows per main lift) with `earlierWeekRows` for what was left out; since #862 also per week the hard sets per muscle and the systemic load, done and planned (`muscleColumns`, `muscles`, `earlierMuscleWeeks`); since #1117 (1.61.0) without dates up to the last planned session at most half a year ahead |
| `training_load` | since #594 (1.5.0): the combined training load of strength and bike as in the Progress tab: per week load for strength, bike and total, sessions, bike minutes, fitness (42 days), fatigue (7 days) and form; totals over the period `from`–`to` (start of week; since #649 default: the last 16 weeks, weeks, blocks and sessions as tables, `earlierWeeks`/`otherBlocks` count what was left out); every block in the period compared (bike hours and bike load per week, strength load per week, best 5- and 20-min power); with `includeSessions: true` also each session with its load and method; plus the constants (`rules`); its `hint` says that form measures load, not readiness (#1071); since #1117 (1.61.0) without dates up to the last planned session at most half a year ahead |
| `list_activities` | since #592 (1.2.0): imported activities (Strava archive, bike computer) in the period `from`–`to` (default: last 8 weeks), oldest first, with sport, name, description, times, distance, elevation, power, heart rate, cadence, energy; plus totals per sport; optionally only one sport (`sport`: `ride`, `indoorRide`, `run`, `walk`, `hike`, `swim`, `strength`, `other`, or `cycling` for both kinds of ride). Sessions ridden in Capybara are not in it |
| `list_blocks` | all blocks, oldest first: id, status, start, end, weeks, days done/skipped/open |
| `session_review` | since #1072 (1.54.0): one session against its plan (`day`: day id or `yyyy-MM-dd`; default the newest trained or skipped session): block, week, status, note, the previous trained session with `daysBefore`, `findings` (the same phrases as `attention`); strength: duration against the median of the last 12 strength days (`usualMinutes`), time to the first set, per exercise (table) planned and done sets in short, set counts, first set's planned and logged RPE with the difference, the day's best e1RM and the running estimate with its band; a ride: planned and ridden minutes, time in target, intervals in target, the athlete's turn-down, the brake's deepest cut, skipped segments, NP, mean heart rate, decoupling, RPE, note. Since #1117 (1.61.0) the one call for reviewing a session: `started` and `plannedStart`, the status `started` for an open day with sets, `sameDay` (the other sessions and imports of that day with their `dayId`), `previousSession` (the newest session that began before it, an import too, with `hoursBefore`), `before` (sessions and imports of the 72 hours before, columns as `week_details.around`), `after` (the next three sessions within 7 days), with the notebook `journal` (entries on its `dayId` or within 3 days) and `issues` (complaints in view), `dataNotes` (export of older rules, a day rated per row, no RPE at all); per exercise also `plannedExercise` (when swapped), `lastSetRpeDelta`, `estimateBeforeKg` and `estimateKg` (the running estimate before and after that day, not today's), `record`, `dailyForm` (`accepted`/`dismissed`), `lastTime` and the note; `sets` (every row: planned reps, RPE and kg, done reps, kg and RPE, `rpeDelta`, `kgDelta`, `setsBefore`, `e1rmKg` fresh, `measuredKg` after the sets before, `restSeconds`); a ride also `targetW` (mean target of the ridden work intervals), `workPowerW`, `lastTime` (the same unit's last ride: date, target, RPE), `load` and `strengthBefore`. Without `day` the newest session that began; on a date with two sessions the last trained one; since 1.64.0 (#1144) `effortsByHand` for the ride and `lastTime`, also a finding |
| `block_review` | plan against actual for one block (`block`: name or id; default: running block): per week days and sets, per exercise planned against performed sets, mean planned against logged RPE, tonnage, e1RM per week, since #1074 a main lift's `estimate` (running 1RM estimate after its first and last measured day of the block with bands and change, as the app's block page) and for the running or default block `readiness` (per main lift measured in the last 42 days the estimate now and as of 21 days earlier, first-set RPE minus plan of its last 3 weeks; fitness, fatigue and form of the last 3 weeks; skipped or open sessions of the 14 days before today), number of reliable sets, session durations, rides, day notes; since #603 (1.4.0) per variation under `variation` base exercise, base 1RM (frozen in the block, else current), current factor and `observedFactor` = mean weekly best e1RM / base 1RM, the basis for `exerciseAdjustments`; since #735 (1.18.0) next to it `learnedFactor` (learned from all the variation's sets against the base exercise's running estimate, see `profile.learnedFactors`), `learnedFactorDays` and `proposedFactor` when the app proposes a new factor. Since #1117 (1.61.0) the planned RPE is that of the sets done (CR23), with `rpeDeltaAvg`; per week `missed`, `dropped`, `rpeDeltaAvg` and `rideRpeAvg`; `importedRideMinutes` (imported rides inside the block's span) and `missedByWeekday`; tonnage only for loaded exercises; since 1.62.0 a running block's `soFar` (sessions and sets due by today against those ahead) and per exercise `plannedSetsDue` |
| `plan_days` | since 1.61.0 (testing round 2 of #1117): the open days of a block (`block`; default the running block; `from`/`to` narrow it to dates) exactly as `capybara.plan` writes them, per week (`name`, `weekId`, `deload`, `rideScalePercent`, `otherDays` = trained, started or skipped days not listed): `dayId`, `checksum`, date, weekday, `startTime`, note, `sessionType`, `exercises` (`exerciseId`, `exercise` for reading, note, `sets` with `reps`, `rpe` (left out for a lighter row), `weight`, `durationSeconds`, `isAMRAP`) or `cycling` (the ride without its result); the block's name, id, status, `trainingWeekdays` and block 1RMs (`blockOneRepMaxes`), and `hint`; since 1.63.0 (#1140) a set without weight of a main lift or variation carries `plannedKg`, and each block 1RM row `estimateKg`, `bandKg`, `lastMeasured`, `stale` and `aboveEstimate` (the frozen 1RM over the estimate's band), with `oneRepMaxHint` |
| `compare_blocks` | every block that has begun, oldest first (`from`: only blocks starting on or after it), since #1074: a table per block (`blockColumns`: mean reps, planned and logged RPE of main lifts and variations outside deload weeks, strength sessions done/planned/skipped, ride hours per week) and per block and main lift (`liftColumns`: hard sets per week outside deloads from the weekly series, the running estimate at start and end with bands, change in kg and %). Since #1117 (1.61.0) the planned RPE is that of the sets done, hard sets per week count only weeks with a trained strength session, ride hours per week include imported rides in the block's span and divide by the weeks of that span (to the day after its last trained or skipped day once it ended, else to now), `strengthPlanned` leaves out the days a block that ended dropped (`strengthDropped`), `importedRideHours` |
| `validate_plan` | checks a plan (`plan`: JSON object or JSON text) like the app's import: a block plan, a week plan (`"kind": "week"`), or since #590 (1.3.0) past training (`"kind": "history"`, checked against all blocks of context and history file, with a summary per block and the heaviest set per main lift), or since #589 (1.5.0) the sets of a hand-filled weekly sheet (`"kind": "log"`, against the context file's blocks, with a summary per day, extra exercises and uncertain sets); all errors and warnings at once. Since #603 the summary of block and week plans lists the factor adjustments (`factorChanges`: exercise, old, new, reason; since #862 (1.40.0) also `systemicLoad` and `muscleShares`, each `from`/`to`, where the entry sets them); since #649 with `draft`, the id of the checked plan; since #638 (1.11.0) day dates count as the calendar day written (also plain `yyyy-MM-dd`), and it warns about a replaced own ride template, a block that was probably imported twice or overlaps, and a ride scaling whose sum gets capped; ride days for coached athletes are an error. Since #658 (1.13.0) also a focus file (`"kind": "focus"`, against the main lifts and the focus in force in the context file, summary with the changed entries and weekly goals), and a block plan gets warnings where it doesn't fit the focus (`focusLimitedPlannedHeavy`, `focusLiftMissing`, `focusWeeklyGoalShort`); since #720 (1.16.0) `summary.replaces` names the block a block plan replaces (`replacesBlockId`, an error if it has begun or is missing) or the one the app offers to update (`blockId`, `block`, `explicit`, `note`); since #762 (1.25.0) also a revision of the running block (`"kind": "revision"`, against checksums, weeks and library of the context file, summary per day); since #856 it checks a ride template's `basedOn`, and `summary.rideTemplates` of a block plan or revision says per new ride template whether its rides are compared with the earlier ones (`comparableWith`: the template whose rides they continue — the own template it replaces, or else its base) or start a new version (`newVersion`); since #862 (1.40.0) a block plan's `summary.muscleWeeks` gives per week the planned systemic load and hard sets per muscle; since #1075 (1.53.0) `summary.context` gives block plans, revisions and week plans the numbers around them (weeks, written days, heavy legs next to a hard ride, days since the last session, 1RMs and main-lift sets in kg); since #1117 (1.61.0) `summary.context.mainLiftSets` also lists variations (base 1RM × factor, the plan's new factor first; column `kind`: `main` or `variation`), lighter rows without RPE with their kg and no RPE, and `rampRowsNote` names slots that begin with rows 2 RPE or more under the slot's top, which count as sets before and make the work sets lighter, and slots whose rows without RPE are not lighter than the first work set. Since 1.63.0 (#1140) it takes `draft` instead of `plan` (a draft from `load_block` is checked as its effective plan: only the days that differ); `summary.context` counts as `hardDays` the days with heavy legs, a hard ride or a ride of 150 minutes or more and lists `heavyLiftDays` (a set at RPE 8 or more of any main lift or variation) apart, per day `heavyLift`; its `oneRepMaxes` carry `lastMeasured` and `stale`, a revision's start from the block's frozen 1RMs (`startFrom` `block`), and `staleEstimates` names the stale lifts; a revision may change any open block, also one that hasn't begun |
| `patch_plan` | since #649: changes a draft (`draft`) in single places (`changes`: each with `path` as a JSON pointer, `op` `set`/`insert`/`remove`, `value`) and checks it again; answers like `validate_plan` with a new id. Drafts only live in the server's memory (after a restart Claude checks the plan once more), never on disk. Since 1.63.0 (#1140) a change may name its day by `date` (`yyyy-MM-dd`, with `sessionType` `strength` or `ride` when two lie on it) or `dayId`, with `path` relative to that day; every failing change is named with its place and day and nothing changes; the summary holds only the touched days (`summaryScope`) unless `fullSummary` is set or a change touches the block, exercises or templates; in a draft from `load_block` a day goes only by `remove: true` |
| `show_draft` | since 1.63.0 (#1140): a draft without checking it: an overview (each day's path, date, weekday, kind, name, sets or minutes; a loaded revision's `dayId` and `changed`, `changedDays`), with `date` (+ `sessionType`) or `dayId` that day with its path, with `path` the value there, with `full` the whole plan; `effective` gives a loaded revision as it would be saved |
| `load_block` | since 1.63.0 (#1140): a block (`block`: name, part of it or id; default the running block, else the next one that hasn't begun) as a draft. One that hasn't begun becomes a block plan with `replacesBlockId`, its frozen main-lift 1RMs as `startOneRepMaxes` and its weeks one by one (repeat weeks written out, an older export's week `rideScalePercent` folded into each library ride's `scalePercent`); the running block a revision of every open day with `dayId` and `checksum`, each day as loaded kept as the draft's baseline, so `validate_plan` and `save_plan` check and save only the days that differ. Nothing is checked while loading. A closed block, repeat weeks not yet created and an open day without checksum are refused. Answers with `kind`, `draft`, `block` (`name`, `blockId`, `status`), the overview as `show_draft` gives it, `notes` and `next` |
| `save_plan` | since #649 takes the id (`draft`) instead of the plan (`plan` still works), checks and saves only a plan without errors as `Plans/<fileName>.capyplan` (default: the block name, for a history `history <first day>`, for a weekly sheet `<block> <week> sheet`); if the file exists, `… 2.capyplan` is used; since 1.5.1 it saves no plan whose `newExercises` a file already waiting in the folder also creates (the app would reject the second); since #649 it answers only with file and folder |

Answers are JSON. Every query names in `source` which export it comes from.

**Arguments (since #1117, 1.61.0):** an argument the tool doesn't know is an error that lists the
known ones; a number or a flag where text is expected is taken as its text (`"week": 2`), any
other wrong type is an error.

**Coached athletes (since #579, 1.1.0):** every tool except `list_athletes`, `planning_guide` and
`format_doc` optionally takes `athlete` (name, unique part of a name, folder name or id from
`list_athletes`; two athletes of the same name only by id, since #1117) and then works with the files in `Athletes/<name>/` instead of the own profile's.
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
