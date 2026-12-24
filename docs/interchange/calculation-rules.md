# Calculation rules behind the numbers in the export

This file writes down the rules by which the app computes the derived numbers: 1RM estimate, weekly
series, training load and the figures of the rides. `export-v2.md` and `export-v1.md` say **what**
is in which field; this file says **how** it is computed, precisely enough to recompute it without
the code.

That is exactly what the second calculator `tools/recalc` does (issue #667): it knows only this
documentation, recomputes an export and reports every deviation. When a rule in the calculation core
changes, this file changes with it, otherwise the second calculator raises an alarm.

Rounding everywhere means rounding half away from zero.

## Strength

### Which exercise, which set counts

- A slot on a day counts for the exercise that was **done**: `loggedExerciseId` if there was a
  substitute, otherwise `exerciseId`. That holds for the slot's plan and log.
- A set counts as **done** if its measure is above 0: the weight for `loaded`, the duration for timed
  exercises, otherwise the reps. `skipped` in the export is exactly the opposite of that.
- **Tonnage** of a day: sum of reps × weight over the done sets of the `loaded` exercises.

### RPE table

The table has a single row. A set sits at position `e = reps + (10 − RPE)`, the estimated reps to
failure:

| e | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | 13 | 14 | 15 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| % of 1RM | 100 | 95.5 | 92.2 | 89.2 | 86.3 | 83.7 | 81.1 | 78.6 | 76.2 | 73.9 | 71.6 | 69.4 | 67.2 | 65.0 | 62.8 |

- The RPE is limited to 6 to 10. Values in between (RPE 7.5) lie on a straight line between their
  neighbours. Beyond `e = 15` the last value stays.
- Up to `e = 10` these are the published RTS values (Tuchscherer). From `e = 11` the app continues
  the row in a straight line; the published table falls more steeply there (70.7 / 68.0 / 65.3 / 62.6
  / 59.9). Whether this stays is open (issue #667).

### Personal load curve (`profile.loadCurves`, #734)

The table fits the average lifter on a fresh set. Every main lift of an athlete has a curve of its
own that bends the table with one number, the **slope** `s`, and lowers it by the **fatigue** `f`
for every set of the same exercise done before that day (since `rulesVersion` 11, #1091):

`share = table share × exp(s × (e − 1) ÷ 10 − f × n)`

with `e` as in the table (RPE limited to 6 to 10, `e` to 1 to 15) and `n` the sets before (see
"Fatigue over the sets"). A first set, a single at RPE 10, stays 100 %: the 1RM is a true single. A
negative `s` means long sets are harder for the athlete than the table says. Wherever no sets before
are named below, `n = 0`.

- **Where it applies.** Everywhere the app turns a 1RM into a weight or a set into a 1RM: suggested
  and planned weights (also for `plannedRpe` and the tonnage), e1RM, running 1RM estimate, record
  check, weekly series and `focus`. A variation reads its base exercise's curve, every other exercise
  the table. Not for the strain of the training load and not for the estimated 1RM of an imported
  old block (`InterchangeHistoryOneRepMaxes`, which stays on the table).
- **In force** only once the main lift was measured on at least **20 calendar days**
  (`personal: true`); before that the app calculates with `s = 0` and the general `f = 0.02`. In
  force, `s` is rounded to three decimals (as it stands in `profile.loadCurves`) and limited to
  −0.25 to +0.25, beyond which a longer set would no longer get lighter; `f` is rounded to three
  decimals and limited to 0 to 0.06.
- **Learning.** From the measurements of the running 1RM estimate (see there) of all the athlete's
  main lifts, but only those with RPE ≥ 7. One shared Kalman filter in the logarithm. State: `m` per
  main lift (log 1RM), one shared slope `a` of the athlete and per main lift a deviation `d`, one
  shared fatigue `c` and per main lift a deviation `k`. Start: `a = d = k = 0`, `c = 0.02`, variance
  of `a` 0.08², each `d` 0.04², `c` 0.01², each `k` 0.005², no covariances. The state is ordered
  `m` of every lift, `a`, every `d`, `c`, every `k`.
  - Order: by calendar day, then exercise ID (upper case, ascending), then the order of the
    exercise's measurements.
  - Before the measurements of a later day, the variance of every `m` grows by
    `calendar days × 0.004²`.
  - Measurement: `y = ln(weight) − ln(table share)`, `q = (e − 1) ÷ 10`, `n` its sets before, row
    `h` with 1 at the exercise's `m`, `q` at `a`, `q` at the exercise's `d`, and on a day rated per
    set `−n` at `c` and `−n` at the exercise's `k`; noise `R` = error² as in the running estimate
    (with its day factor). A measurement of a day rated per row teaches no fatigue: its `y` grows by
    `(c + k) × n` with the values of the moment, and its row has 0 at `c` and `k`.
  - An exercise's first measurement sets `m = y − h·x` over every other entry of the row and strikes
    the row and column of `m` from the covariance, with variance `R`.
  - Every further one: `S = h·P·hᵀ + R`, `K = P·hᵀ ÷ S`, `x = x + K × (y − h·x)`, `P = P − K·(h·P)`.
  - Result per exercise: `slope = a + d`, `deviation = √(P[a,a] + P[d,d] + 2 P[a,d])`,
    `fatigue = c + k`, `fatigueDeviation = √(P[c,c] + P[k,k] + 2 P[c,k])` (all to three decimals),
    `measuredDays` = calendar days with at least one such measurement.
- It is always computed from the whole history, nothing is stored: sets imported later take effect
  the next time the app opens.
- The session itself (suggestions, record check, summary after the session) and the record check of
  a read-in weekly sheet learn only from the days before the training day, so a set is never checked
  with a curve it moved itself. Export, weekly series, history and `focus` read all sets with the
  export's curve.
- Assumes: the athlete rates short and long sets equally honestly and trains more than one rep
  range.
  If not: a habit in rating (say, rating long sets too easy) looks like a different curve and is
  learned with it; whoever trains only one range gives the slope hardly anything to learn, and it
  stays near 0.

### Fatigue over the sets (#1091, `rulesVersion` 11)

An RPE 8 in the fifth set is a lighter weight than an RPE 8 in the first: the sets before have tired
the athlete. The share of a set falls by `f` (the curve's fatigue, see above) in the logarithm for
every set before it, about 2 % per set at the general value.

- **Sets before** `n` of a planned row: the rows before it in its slot, plus the rows of the same
  exercise (the one done) in earlier slots of the day (only their done rows once the slot is
  skipped). Only a row planned with a target RPE counts, and not one checked off as skipped: a
  ramp-up row without an RPE tires nothing. Of a logged set in the running estimate: the done sets
  of the lift before it that day in the order slot, set, that carry an RPE of 6 or more (an unrated
  ramp-up tires nothing). In a plan `validate_plan` reads: the sets of the lift before it that day
  with an RPE above 0. How heavy they were and how long the rest was doesn't count.
- **Where it applies.** The planned and suggested weight of every row (session, plan, Today, PDF,
  tonnage, `validate_plan`'s main-lift sets), the measurements of the running 1RM estimate and of a
  variation's learned factor, the load curve's learning and the day-form hint. Not the e1RM of a set
  (a tired set is read as a fresh one, so it never becomes a record through the fatigue), not the
  record check and its history, and not the ranking of the planned top set: that ranks by the weight
  as a fresh set, so a row planned at a rising RPE to keep the weight stays the top set at its RPE.
- **Rated per set.** A strength day counts as rated per set (`ratedPerSet` in the export) unless it
  was never started (`startedAt` missing) and every logged set's time lies a whole number of minutes
  from the day's 12:00: that is what a history import and a scanned weekly sheet write, which often
  carry one RPE for a whole row of equal sets.
- An export of `rulesVersion` 10 or older is read with `f = 0` and every day as rated per row, as the
  app that wrote it computed.
- **Day-form hint.** After every done, rated set of a main lift or variation whose weights come from
  a 1RM, the session reads the day's level `d` (the log distance of today's form from the plan):
  start `d = 0`, variance `0.03²`; per done set in set order whose row has a target RPE and a
  planned weight, with a usable rating, value = `ln(weight ÷ share(reps, RPE, n)) − ln(planned weight
  ÷ share(planned reps, target RPE, n))` (a set lifted as planned reads 0), noise = the set's error²
  as in the running estimate without the day factor, `g = v ÷ (v + noise)`, `d` moves by
  `g × (value − d)` but by at most 0.02 and at most one weight step (`step ÷ weight`),
  `v = v × (1 − g)`. Every open row with a target RPE and a planned weight gets `planned weight ×
  exp(d)`, rounded to the step; the hint appears when the next such row's weight differs from what
  it shows (a weight taken from an earlier hint, else the planned one). One weak set thus moves the
  weight by at most one step, mostly by none.
- Assumes: the fatigue per set is about the same over the sets of a day and does not depend on the
  weight or the rest.
  If not: after a heavy top set a back-off set tires more than a light one, which the shared value
  only averages; very short rests tire more (in the logged data rests of 3 to 7 minutes showed no
  difference).

### Estimated 1RM (e1RM)

`e1RM = weight ÷ share` (share by the exercise's curve). Only a **reliable** set counts as an
estimate: RPE ≥ 7 and at most 8 reps. Lighter or longer sets give no e1RM and never a record.

### Weekly series (`weeklySeries.lifts`)

A week is a cycle. Per main lift (`main_lift`, weight × reps) and week:

- `weekStart`: date of the cycle's first day.
- `e1rmKg`: best e1RM of the week's reliable sets on completed days.
- `hardSets`, `plannedHardSets`: sets of this exercise with RPE ≥ 7, done sets on completed days only
  and planned sets on every day; a done set without a logged RPE counts with its planned one, an extra
  set beyond the plan with the last planned set (since #919).
- `firstSetRpe`: per completed day the RPE of the **first done set with the day's highest weight**
  (the top set, not the set that came first in time), averaged over the days of the week.
- `plannedRpe`: per day the planned RPE of the planned top set, averaged over the days of the week.
  The top set is the first planned set with the highest planned weight. If it has no RPE, the value
  is missing for that day.
  - The planned weight of a set is the weight the app suggests for it as a fresh set: `the day's 1RM
    × share` (by the curve, since `rulesVersion` 4) from reps and RPE, rounded to the exercise's
    weight step (`weightStepKg`, 0.5 kg here without a step of its own; a half rounds up). Since
    `rulesVersion` 11 the app plans later rows lighter by their sets before, but ranks the top set by
    this fresh weight, so `plannedRpe` is unchanged.
  - The weight entered in the plan (`weightKg`) counts only for a set without a suggestion, that is,
    without a 1RM for the day, without reps or without RPE. In a plan with entered weights the top
    set can therefore be a different one than the heaviest entered set.
  - The day's 1RM is the value frozen in the block (`plannedOneRepMaxes`), otherwise the newest
    state from `oneRepMaxHistory` whose day is not after the training day. If there is none, a
    running or planned block takes the oldest state, a closed block none. An exercise without a value
    of its own calculates with its base exercise's 1RM × factor.
- `deload`: if the week carries a flag (`true` or `false`), it applies. Otherwise it is a deload if the
  cycle's name contains "Deload" or, in a block where no week carries a flag, its planned hard sets
  **of all exercises** are below 60 % of the median of the block's weeks. Only weeks with at least one
  planned hard set go into the median; a week without one is never a deload because of its volume.
  With an even number of weeks, the median is the mean of the two middle values (since `rulesVersion`
  3, issue #667; before that the upper of the two). Up to `rulesVersion` 12 every unflagged week was
  also guessed by volume, and the app dropped a plan's `false` (review 56).
  Assumes: a deload is flagged or named as one, or it plans clearly fewer sets from RPE 7.
  If not: an unflagged deload with as many sets from RPE 7 at less weight counts as a normal week; in
  a block without any flag, a normal week planned shorter (holiday) counts as a deload. Plans from
  Claude flag their weeks, so their short weeks don't count as deloads.

### Current 1RMs

`oneRepMaxes` in the context file is, per exercise, the newest value from `oneRepMaxHistory`. An
adopted suggestion (`projected`) stays, even if the set behind it is changed later (issue #668).

### Running 1RM estimate (#664, in the export since #708)

What the athlete can lift right now, from all rated sets of a main lift (weight × reps) instead of
from a max attempt. It stands as `now` with `nowBand` in `focus.standing`, and its highest level
since #745 as `best`.

**Measurements.**
- What counts are the done sets of the main lift itself (also when logged as a substitute, not its
  variations) on completed days, per calendar day in the order day, slot, set. Two sessions on one
  calendar day keep their sets together: by `date`, then `startedAt` (a day without it at its
  `date`), then the day's `id`, then slot and set.
- On a day rated per set (see "Fatigue over the sets"), every set with a usable rating gives a
  measurement. On a day rated per row, sets directly after one another with the same weight and the
  same reps are a **group**, and a group gives at most one measurement: its first set with a usable
  rating.
- Usable is a set with a weight above 0, 1 to 12 reps, RPE 6 to 10 and
  `e = reps + (10 − RPE)` at most 15.
- Measured value: `weight ÷ share` by the exercise's curve with the set's sets before (the done sets
  of the lift before it that day rated RPE 6 or more), but here also for sets below RPE 7 and above
  8 reps.
- Error of a measurement (as a share): 2 % + 1 % per rep in reserve (`10 − RPE`) + 0.4 % per rep
  beyond the first + 1.5 % per measurement already taken on the same day (at most two count). On a
  day rated per set it is multiplied by `√(measurements of the day)`, so the day together weighs
  about as much as one set: the sets of a day share its form.
- Before `rulesVersion` 11 every day was read in groups and every set as a fresh one (`n = 0`).

**Filter.** Computed in the natural logarithm of the measured value, with mean `m` and variance
`v`:
- The first measurement sets `m` = its value and `v` = error².
- Before the measurements of a later day, `v` grows by `calendar days since the last measured day ×
  0.004²`.
- Every further measurement: `g = v ÷ (v + error²)`, then `m = m + g × (value − m)` and
  `v = v × (1 − g)`.
- State after a day: estimate `exp(m)`, spread `√v`.

**State at the export.** The last state up to the day of the export; its spread grows by the days
since (`√(v + days × 0.004²)`).
- `now` = estimate, `nowBand` = estimate × spread × 1.28 (80 % band, ± kg), both to one decimal.
- `nowDate` = last measured day, `nowSessions` = measured days of the last 42 days (the day 42 days
  ago no longer counts), `nowRecent` = `nowSessions > 0`.

**Highest level** (`best`, since #745, `rulesVersion` 6): the largest estimate `exp(m)` among all
states up to the day of the export (without the grown spread), the earliest on a tie; `bestDate` is
its day. A single strong day pulls the estimate along only by its share `g`, not all the way.

**Per week and per block** (#1074, worked out by the MCP server from the exported sets with the
same code, not stored in the export): a week's estimate is the state after the lift's last measured
day of that week; a block's start and end are the states after the lift's first and last measured day
of the block, deload days included, as on the app's block page (#745). A state belongs to a week or a
block when its calendar day holds a completed day of it with a done set of the lift. The change is end
minus start, only when both stem from different days.

Assumes: the RPE is honest and scatters only randomly around the table (or the curve), and strength
changes slowly (by about 0.4 % per square root of the days).
If not: a break leaves the centre where it is and only lets the band grow; a real loss shows only
with the next sets. Good days are rated with more reserve and so count less, which puts the estimate
somewhat low (by 0.4 % in the simulation of #750). The first measured day is an unsmoothed state and
can remain `best`. The main lift's traffic light (only in the app, not in the export) compares the
estimate with the one six weeks earlier, so for a young exercise with that first state; since #750
the change must therefore also reach `√(spread then² − spread now²)`, which is how much an
unsmoothed reference scatters. A real gain of 1 % per week thus shows about two weeks later for a new
exercise (from week 5 to 7 instead of 2 to 5); for established exercises nothing changes.

### Learned factor of a variation (`profile.learnedFactors`, #735)

What a variation's sets say about its factor. It is learned for every variation with a load, reps as
its target, a factor above 0 and a main lift as its base. The app only suggests the learned factor;
the entered one stays in force until the athlete adopts it.

**Measured days.**
- What counts are the variation's measurements as in the running 1RM estimate (per set or in groups,
  sets before, errors without the day factor), read with the base exercise's curve, but only
  reliable sets: RPE ≥ 7 and 1 to 8 reps.
- One value per calendar day: the mean of the logarithms weighted by 1 ÷ error², with the variance of
  the most precise set (error² of the smallest error), because the sets of one day are not
  independent.

**Filter.** In the logarithm of the factor, with mean `m` and variance `v`:
- Start: `m = ln(entered factor)`, `v = 0.08²`.
- Per measured day, the last state of the base exercise's running estimate from an earlier day
  (estimate `B`, spread `b`, age `a` calendar days). If it is missing or `a` is above 42, the day
  measures nothing and doesn't count.
- Before every further measured day, `v` grows by `calendar days since the last × 0.002²`.
- Measurement `w = day value − ln(B)`, noise `r = day variance + b² + a × 0.004²`;
  `g = v ÷ (v + r)`, then `m = m + g × (w − m)` and `v = v × (1 − g)`.
- Result: `factor = exp(m)`, `deviation = √v`, `measuredDays` = days counted. Without a counted day,
  no entry.

**Suggestion** (`proposed`): at least 6 measured days, `|ln(factor ÷ entered)|` above 0.03 and above
`deviation`, and, rounded to 0.01, still different from the entered factor; then the rounded value.
In the export, `factor` and `deviation` are given to three decimals.

Assumes: the base exercise was measured in the 42 days before the variation's day, and its estimate
is still right on that day.
If not: without a fresh measurement of the base exercise the day learns nothing; if its estimate is
off (say, after a break from the base exercise), the error moves into the factor.

## Training load (`trainingLoad`)

### Load of a session

- **Strength** (`sessionRPE`): mean RPE × minutes ÷ 6.
  - What counts is a strength day that isn't skipped and has at least one done set of an exercise of
    the kinds `main_lift`, `variation` or `accessory`. Sets of other kinds (warm-up, mobility, rehab)
    count neither as a set nor with their RPE.
  - RPE: mean of the rated ones among these sets, 7 without a rated set.
  - Time: the day's stopwatch time. Without a stopwatch time, 180 s per set. If the stopwatch time is
    below 30 s per set, the sets were entered afterwards and the clock only measured the typing; then
    180 s per set count as well (since issue #667). At most 4 hours.
  - Date: start of the session (`startedAt`), otherwise the day's date.
  - Assumes: the mean RPE of the sets and the time of the session describe its effort.
    If not: long rests between the sets raise the load without more work, many light sets lower the
    mean RPE; a session entered afterwards counts with 180 s per set, however long it was.
- **Ride with power** (`power`): hours × (NP ÷ FTP)² × 100. The ride's NP, otherwise its average
  power. FTP: for a session ridden in Capybara the value it was started with, otherwise that of the
  ride's day (see "Power profile of a day").
- **Ride without power but with heart rate** (`heartRate`): hours × (avg HR ÷ threshold HR)² × 100.
  Threshold HR = the day's LTHR if the profile has one, otherwise 0.9 × the day's max HR.
  Assumes: heart rate follows the load, and the day's LTHR or max HR is right.
  If not: heat, fatigue or illness raise the heart rate and with it the load; a threshold HR that is
  too high lowers it squared (5 % too high, about 9 % less load).
- **Otherwise** (`sessionRPE`): RPE × minutes ÷ 6, a ride without RPE counts with 5.
- The intensity (NP ÷ FTP, HR ÷ threshold HR) is capped at 1.5.
- Time of an imported ride: the moving time, without it the total time.
- **A ride logged by hand counts once with its import** (since #1116): a ride day entered by hand
  (`result.source` `manual` without `segments`) and an imported ride (`ride`, `indoorRide`) that
  began on the same calendar day, with a total time within 10 minutes or 20 % of the longer one
  (the log's `durationSeconds`, the import's `elapsedSeconds`), are one ride; only the import
  counts. Each import covers at most one log: the logs oldest first, each taking the nearest
  length among the imports of its day still free. A log of another day, or of a ride recorded in
  the app, counts as before.
  Assumes: a planned ride ticked off by hand and a ride imported for that day are the same ride.
  If not: an outdoor ride logged for the plan and a second, separate ride of similar length on the
  same day count as one.

### Fitness, fatigue, form

Daily load = sum of the loads of the sessions that began on that calendar day. A session dated
before 1 January 1990 is a typo and stays out of the curves (since #891). For every day from
the first day of the data until today, also for days without training:

```
fitness += (daily load − fitness) ÷ 42
fatigue += (daily load − fatigue) ÷ 7
form     = fitness − fatigue
```

Both curves start before the first day with the mean daily load of the first 42 days (since #652;
before that at 0). The weekly table begins on Monday and shows the curve on the last day of the week,
in the running week today.

### Blocks

A block reaches from its first day to the end of its last day, at most to the export. A block that has
ended (closed, or left open when a later block began) reaches only to the end of its last trained or
skipped day, so the days it never reached don't count the next block's sessions; its deload weeks end
there too.
`weeks` = duration ÷ 7 days, at least 1. The "per week" values are sums over the sessions in this
period ÷ `weeks`. The container for free rides and blocks in planning are missing.

### Strain

The `strain` of a strength session is the sum over the sets: the exercise's factor × reps ×
e^(10.4 × (table share − 1)), with the table share from reps and RPE (7 without RPE). The exercise's
factor is the exercise's `systemicLoad` in the export (since #862).

### Systemic load and set credit

Since #862 every lifting exercise has a **systemic load** per hard set between 0.05 and 1.0 (column
`systemicLoad`): how much a hard set taxes the whole body beyond the muscles it trains. The catalog's
values come from a rubric of four marks, each 0–3: moved muscle mass, absolute load, axial loading of
the spine and stabilisation demand. Their sum S (0–12) maps to the value through a table:

| S | 0–2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| value | 0.05 | 0.15 | 0.30 | 0.35 | 0.45 | 0.60 | 0.70 | 0.80 | 0.85 | 0.95 | 1.0 |

Squat 1.0, deadlift 0.95, bench press 0.6, leg press 0.45, lateral raise 0.05. A variation without a
value of its own takes its base's; otherwise the kind default applies (main lift 0.9, variation 0.85,
accessory 0.2). Movement exercises have none.

The **systemic load of a set** is `systemicLoad × w`, with `w` from the set's RPE: 0 below 7, 0.5 at 7,
0.7 at 8, 0.85 at 9, 1.0 from 9.5, linear in between; a done set without a logged RPE counts with its
planned one. It doesn't grow with the reps. Deadlift 3 × 3
at RPE 10 is 3 × 0.95 = 2.85.

The **set credit** says how much one hard set (RPE ≥ 7) counts for each muscle. The shares are read
relative to their sum. A muscle the exercise trains **directly** counts 1, any other muscle with a share
of at least 0.15 counts 0.5, smaller shares count nothing. Direct are the muscle with the largest share
(all of them on a tie) and every muscle with a share of at least 0.35; for some catalog exercises the
catalog names them instead: every squat (quads, glutes; not goblet and overhead squat), every deadlift
(glutes, hamstrings, lower back), Romanian, stiff-leg and single-leg Romanian deadlift (hamstrings,
glutes), trap-bar and hex-bar deadlift (quads, glutes), rack and block pulls and pin pulls above the
knee (glutes, lower back, lats), the mid-thigh pin pull (glutes, lower back, traps). A muscle named
there with a share below 0.15 is skipped; if none is left, the general rule applies. Bench press: chest 1, triceps 0.5, shoulders 0.5. Squat: quads 1,
glutes 1, lower back 0.5, core 0.5.

The export carries the inputs (`systemicLoad`, `muscleShares`). The MCP server's `weekly_series` sums
both per training week (a cycle), done and planned, the way the statistics count hard sets: a done set
without a logged RPE counts with its planned one (an extra set with the slot's last planned set, in
the app's statistics too since #919), done sets count
only on completed days, and a swapped slot counts plan and sets for the exercise performed. These
weekly sums are not in the export, so `tools/recalc` has nothing to recompute. The app counts hard
sets per muscle by the same set credit wherever it shows them (the block page's Load list and a
muscle's sheet behind it, #980): the per-muscle figures add up to more than the hard sets themselves, and a muscle's
percentage is its part of their sum.

The block page's Load tile (#977, on the block page since #980) sums the same weekly systemic load per block, done and planned, and per
exercise. Its **load per training week** is the mean of the done load over the weeks with a completed
strength day that are not deload weeks (the deload rule of the weekly series: a week marked as deload,
else named like one or planning under 60 % of the block's median hard sets); a block trained only in
deload weeks takes those. Each exercise's load, share and hard sets per week run over the same weeks.
The tile compares no blocks; the Progress tab's Load page does.

## Rides

### Series

All figures compute on a series with one value per second. Heart rate, power and cadence are rounded
to whole numbers per data point; a heart rate of 0 is not a measured value.

**Gaps:** a gap of at most 10 s between two measured values is filled with the value before it.
Longer gaps (pauses) stay gaps.

### Figures

- **NP:** 30-s moving average of the power, its fourth power averaged, of that the fourth root.
  Computed over the seconds with a value of the filled series, longer gaps are cut out (since #652;
  before that every gap was cut out). Below 30 s, no value.
- **Bests** (5 s, 1 min, 5 min, 20 min): highest mean over the window, rounded to whole watts. For
  imported rides on the filled series; a remaining gap counts as 0 W.
- **20-minute heart rate:** highest 20-min mean of the heart rate, same rules.
- **Held max heart rate:** the highest value not undercut for 5 s in a row (the largest minimum of a
  5-s window without a gap). A single outlier of the strap thus doesn't count.
- **Work:** sum of the power per second ÷ 1000, in kJ.
- **Decoupling (Pa:HR):** over the work seconds with power above 0 and a heart rate: power ÷ heart
  rate of the first half against the second, `(first − second) ÷ first × 100`. Work seconds are the
  session's intervals (segments whose power target reaches at least 90 % of the hardest one),
  without intervals the whole ride. Below 120 such seconds, no value.
- **Work values** (since #856, `result.work`): over the same work seconds. The power target of a
  segment is the one ridden: the middle of its power range after the day's form (for a ride
  written in watts only `overallPercent`, rounded to 5 W; a template ride carries it in `segments`
  already), the `formChanges` from their segment on (rounded to 5 W) and the brake steps (and,
  since #936, the heart-rate hold's steps) in their segment (`export-v1.md` › "Rides"). Efforts moved by hand (`effortPercent`
  in `formChanges`, since #1144) are left out here, so an interval turned far down stays one. The work seconds are the recorded seconds of those segments,
  laid back to back by `actualSeconds`. `power` is the mean power of the work seconds that have a
  value (0 W counts), `heartRate` their mean heart rate, `cadence` their mean cadence above 0.
  `wattsPerBeat` (efficiency) is the sum of the power ÷ the sum of the heart rate over the work
  seconds with power above 0 and a heart rate; below 120 such seconds, no value. `heartRateRecovery`
  is, per interval that ends at least 60 s before the recording does, the mean heart rate of its
  last 5 s minus that of the seconds 55–60 after its end, averaged over the intervals.
  `cadenceFades` is set when the mean cadence (above 0) of the first third of the work seconds is
  at least 5 rpm above that of the last third, with at least 30 s per third.

### Table of imported activities

The file wins where it has a summary of its own (FIT: the `session` message; TCX: distance as the
sum of the laps). Otherwise from the data points: average power and average heart rate as the mean
of the points (heart rate without zeros), cadence only while pedalling (above 0), distance the last
distance value, otherwise the length of the track.

### Power profile of a day (#631)

For every ride the FTP, MAP, max HR and LTHR of its **start time** apply, each value on its own:

1. **Known:** the newest entry from `profile.powerHistory` or starting value of a session ridden in
   Capybara that lies on or before that time and has the value. Today's profile applies from the
   beginning of its test day (without a test date from when the athlete was created) and wins as long
   as no newer point has the value; if it lacks a value an older point had, the value is gone from
   then on.
2. **Estimated** from the rides of the time:
   - **FTP and MAP** (since `rulesVersion` 5, #746; since `rulesVersion` 9 with #758): every ride
     with the value (> 0) and `time − 730 × 24 hours < start ≤ time` counts with
     `share × value × discount` (FTP: share 95 %, value the best 20 min; MAP: share 100 %, value the
     best 5 min). Age = `(time − start)` in days as a decimal (seconds ÷ 86 400); discount = 1 up to
     an age of 90 days, up to 365 days `max(0.9; 1 − 0.005 × (age − 90) ÷ 7)` (0.5 % per week, but
     not below 90 %), after that `0.9 − 0.005 × (age − 365) ÷ 7`. The estimate is the highest of
     these values, rounded to whole numbers (halves up); with fewer than 3 rides with the value in
     these 730 days there is none. Up to `rulesVersion` 8: only the 365 days, discount without a
     floor (`1 − 0.005 × (age − 90) ÷ 7`); a ride dropped out after a year at about 85 %.
     Assumes: without new evidence, form falls by at most 0.5 % per week and not below 90 % in the
     first year (Coyle 1984: after 8 weeks of rest the loss levels off).
     If not: after a long break or illness the estimate is too high until an entry in the history or
     a test replaces it; load and IF of such rides then come out too low.
     Up to `rulesVersion` 4: FTP = 95 % of the best 20 min, MAP = best 5 min of the rides starting in
     the 90 × 24 hours up to and including this ride, from at least 3 rides with the value; in quiet
     phases the estimate thus fell with the easy rides.
   - **Max heart rate** (since `rulesVersion` 5; since `rulesVersion` 9 with #758): every ride with a
     held max heart rate and a start from `min(beginning of the calendar year of the time, time −
     1826 × 24 hours)` until before the end of that calendar year (so also later rides of the same
     year) counts with `max HR − discount`, the discount as for the LTHR (0 up to an age of 365 days,
     after that `(age − 365) ÷ 365` beats; a later ride has age 0). The max HR is the highest of these
     values, rounded (halves up), from 150. Up to `rulesVersion` 8: without a discount and only
     `time − 730 × 24 hours`; after two years without a new peak it dropped overnight to that of the
     easy rides.
     Assumes: max heart rate falls with age by about 0.7 beats per year (Gellish 2007) and is reached
     at least once in five years.
     If not: a max heart rate that fell faster stays too high; the heart-rate zones from the max HR
     then come out too high.
     Up to `rulesVersion` 4: only the rides of the calendar year; every January started afresh.
   - **LTHR** (since #743, since `rulesVersion` 8 with #756, since `rulesVersion` 9 five years with
     #758): every **hard** ride starting in the 1826 × 24 hours up to and including this time (up to
     `rulesVersion` 8: 730) counts with `95 % × 20-minute heart rate − discount`; age as for FTP and
     MAP, discount = 0 up to an age of 365 days, after that `(age − 365) ÷ 365` beats (1 beat per
     year). The LTHR is the highest of these values, rounded (halves up); a ride is hard if its best
     20 min reach at least 95 % of the FTP of its own start time (by this rule, without starting
     values). One ride is enough. A newer, lower hard ride therefore doesn't lower the LTHR. Up to
     `rulesVersion` 7: 95 % of the highest 20-minute heart rate of the hard rides of the 365 × 24
     hours, without a discount; a year without a full 20-minute effort thus lowered the LTHR to the
     heart rate of an only nearly hard ride. If the value lies below 85 % of the max HR of that time,
     it doesn't count. That way quiet weeks don't pull the LTHR down. Since `rulesVersion` 5 the
     estimated FTP holds the harder ride of the year before, so the best ride of a quiet period is no
     longer hard by itself as long as a harder effort lies within the year. A limit remains: if an
     athlete has only easy rides all year, the FTP is estimated from them alone, and the best of them
     always reaches the 95 %.
     Assumes: the LTHR hardly changes with training but falls with max HR by at most about one beat
     per year, and in the five years before there is at least one ride with 20 minutes at threshold.
     If not: if the LTHR does fall faster, the estimate stays too high for up to five years until an
     entry replaces it. Without a hard ride the LTHR is borrowed. With only easy rides the best one
     counts as hard and the LTHR comes out far too low (by 20 % in the simulation of #750); only the
     85 % limit at the estimated max HR catches that, a few beats apart. Without an entered max HR,
     the running FTP estimate reads this LTHR.
3. **Borrowed:** otherwise the oldest known value, last of all that of today's profile. Counts as
   estimated.

A session ridden in Capybara keeps the values it was started with. The LTHR counts only if today's
profile has one. Sprint and anaerobic power are never estimated.

### Limits from physiology (#758)

Without new evidence, no estimate may fall faster than a human being can. For this the tests
(`PhysiologyLimitsTests`) go through every day of an athlete who stops completely after two hard
weeks or only rides easy:

| Value | Limit without new evidence | Source |
| --- | --- | --- |
| FTP, MAP (estimate of the day and running FTP estimate) | at most 0.5 % per week, not below 90 % of the evidence in the first year; no jump as long as evidence counts (two years) | Coyle 1984, Mujika & Padilla 2000 |
| LTHR | at most 1 beat per year after the first year; no jump as long as a hard ride counts (five years) | Lucía 2000, Gellish 2007 |
| Max heart rate | as LTHR | Tanaka 2001, Gellish 2007 |

When the evidence ends (FTP and MAP after two, LTHR and max HR after five years), the borrowed value
applies again. The strict floor of the running FTP estimate (95 % of the best 20 min of the 90 days)
stays strict on purpose: it says only what was ridden for sure.

### Steady segments (#712)

A steady segment is a stretch of a ride with calm power and the heart rate that settles with it. It
is searched for on the series (imported rides: filled; a second without power counts as 0 W), only
as far as power and heart rate both reach:

1. Smooth the power: per second `i` the mean of the seconds `i − 15` to `i + 14`, at the edges as
   far as present.
2. From the first second with smoothed power from 80 W, the segment grows as long as the smoothed
   power of the next second deviates by at most `max(6 W, 4 %)` from the mean of the segment's
   smoothed power so far.
3. From 360 s it counts, and the search continues at its end. If it is shorter, the search continues
   30 s after its beginning; below 80 W one second on.
4. Heart rate: a measured value is a heart rate above 40. Of the seconds from the segment's 180th
   on, more than 90 % must have a measured value, otherwise the segment doesn't count. Its heart
   rate is the mean of the measured values of the 60 s up to second `min(length, 1200)` of the
   segment, so the drift of a long segment stays out.
5. Per segment: start second, length, mean power (unsmoothed), heart rate and the mean power of the
   ride before it, the last three to one decimal.

For the FTP estimate a segment **counts** if it begins before second 3600 of the ride, its power
reaches at least 90 % of the strongest earlier segment of the same ride (otherwise it is a recovery
with a heart rate still raised) and, if it begins after second 300, the ride before it averaged no
more than 110 % of its power.

Assumes: after three minutes at calm power the heart rate has settled, and in the first hour of a
ride it depends only on the power.
If not: a segment after a hard phase of the ride that the rules don't recognise as such carries too
high a heart rate and lowers the estimate.

### Running FTP estimate (`profile.thresholdEstimate`, #712)

For athletes without an FTP test. Two sources:

- **Floor** (`floorWatts`): 95 % of the best 20 min of the rides with
  `reference day − 90 × 24 hours < start ≤ reference day` from at least 3 rides with the value,
  rounded (the FTP estimate rule from "Power profile of a day" up to `rulesVersion` 4: without older
  rides and without a discount, separately since #746). Rides below the limit make it too low, never
  too high.
- **From heart rate:** a line of heart rate against power through the counting segments of the rides
  with `reference day − 84 days < start ≤ reference day`, read at the threshold heart rate.

**Threshold heart rate** (`thresholdHeartRateSource`):
1. the entered LTHR (`entered`);
2. otherwise, since #736, learned from hard rides (`learned`): the same rule as the LTHR in the
   power profile of a day, at the reference day (since #756: rides with `reference day − 730 days <
   start ≤ reference day`, since #758 (`rulesVersion` 9) `reference day − 1826 days`, a ride older
   than 365 days with a discount of 1 beat per year beyond that; before that 365 days without a
   discount), hard rides by the FTP of their day (entered, otherwise estimated);
   `thresholdHeartRateRide` is the start of the ride with the highest value, the newer one on a tie.
   It doesn't count if it lies below 85 % of the entered max HR (then the rides were "hard" only
   against an FTP estimated from themselves);
3. otherwise 89 % of the entered max HR (rounded, `assumed`).

`thresholdHeartRateAssumed` is `true` only in case 3. Without any of these there is only the floor.
**Aerobic heart rate:** 80 % of the threshold heart rate, rounded.

**Line:** weighted least squares, the weight per segment its length `w`. With `W = Σw`,
`x̄ = Σw·P ÷ W`, `ȳ = Σw·HR ÷ W`, `Sxx = Σw·(P − x̄)² ÷ W`, `Sxy = Σw·(P − x̄)·(HR − ȳ) ÷ W`:
slope `b = Sxy ÷ Sxx`, intercept `a = ȳ − b·x̄`. It applies only with at least 5 rides with a
counting segment (`n`), at least 40 W between the lightest and the heaviest segment and
`0.25 ≤ b ≤ 1.0` beats per watt.

**Power at a heart rate `h`:** `P(h) = (h − a) ÷ b`. **Spread** (80 %):
`s² = Σw·(HR − a − b·P)² ÷ W × n ÷ (n − 2)`, then
`band(h) = 1.28 × √( s² ÷ b² × (1 ÷ n + (P(h) − x̄)² ÷ (Sxx × n)) )`. The rides, not the segments,
are the sample, because the segments of one ride share the same day.

**Estimate:** `heartRateWatts = P(threshold HR)` and `heartRateBand = band(threshold HR)`, both to
one decimal; it counts only up to a band of 30 W. Then `low = max(floor, P − band)`,
`high = max(low, P + band)` and `watts` = `P`, limited to `low`…`high`; all three rounded to whole
watts (from the unrounded values).

**Carrying forward** (#736, since `rulesVersion` 9 with #758): if no heart-rate estimate counts on
the reference day (no line, or its band is too wide), the newest counting heart-rate estimate from a
ride day `T` with `reference day − 730 days ≤ T < reference day` applies (computed on the ride day
itself, with its window). Its `P` falls with the discount of FTP and MAP above (age = reference day −
`T` in days as a decimal): `P × discount`. Its spread grows by `0.01 × P × weeks` (with the fallen
`P`), with `weeks` = full 7 days between `T` and the reference day; then `low`, `high` and `watts` as
above. `carriedFrom` is `T`; `heartRateWatts` (already fallen), `heartRateBand` (already grown) and
`rides` are those of `T`. Up to `rulesVersion` 8: at most 180 days, without a discount, and only
without a line; after that the estimate fell overnight to the floor.

If there is no carried-forward one, `watts`, `low` and `high` are the floor. Without either, the
section is missing.

**Bike traffic light** (only in the app, not in the export; #978): the estimate from heart rate on
the reference day (`P₁`, `band₁`) against the one 42 days earlier (`P₀`, `band₀`), each computed as
above, before the floor limits them. There is no verdict if either has none, or if either is
carried forward (`carriedFrom` set: today's would rest on the same old rides, an earlier one has
faded with its gap). The row shows the reference day's `watts`, after the floor. Otherwise the change is `r = P₁ ÷ P₀ − 1` with
the relative deviations `d₁ = band₁ ÷ 1.28 ÷ P₁` and `d₀ = band₀ ÷ 1.28 ÷ P₀`; it is rising (falling)
if `r ≥ 0.02` (`r ≤ −0.02`) and `|r| ≥ max(d₁, √max(0, d₀² − d₁²))`, otherwise stagnating, like the
main lift's traffic light. It used to compare watts per heartbeat of the session ridden most often
and needed four rides of it in six weeks, which hardly ever happened.
Assumes: the 84-day line follows a real change of fitness within a few weeks.
If not: a gain shows late. In a simulation with day form of 3 beats, no light moved at equal fitness
in 720 weekly readings, and a real +8 % over six weeks read rising three weeks after it was complete
in 39 of 40 riders, but only in 19 of 40 right at its end.

**Aerobic power:** `aerobicWatts = P(aerobic HR)` from the same line, even if the band at threshold
is too wide; without a line it is missing.

**Suggestion** (`proposedWatts`), against the entered FTP `F`, from the state on the reference day
and the one 14 days before (both must exist): upwards if the smaller of the two `low` is at least
`F + 5`, to that `low`, rounded down to 5 W. Downwards if the heart-rate estimate counts both times,
neither of the two is carried forward, and the larger of the two `high` is at most `F − 5`, to that
`high`, rounded up to 5 W. The floor alone never lowers it. For a carried-forward estimate, only the
floor counts upwards instead of its `low` (0 without one). The app changes nothing by itself.

`segments` carries the counting segments of the 98 days up to the export (84 + 14), for a
carried-forward estimate of the 828 days (730 + 84 + 14), so both can be recomputed.

Since #748, when heart rate carries it, the estimate also stands, converted to 20 minutes, as the
bike's `now` in `focus.standing` (see "Focus").

Assumes: heart rate and power lie on one line across all rides of the window, reaching up to the
threshold, and the threshold heart rate is right.
If not: a heart rate raised across all rides (heat, fatigue) lowers the estimate, by about 2.3 W per
beat at 0.43 beats per watt; a threshold heart rate 2 beats too high raises it by about 5 W. After 90
days without a hard ride the floor falls to 95 % of the best easy ride, and then the line alone holds
the estimate.

### RPO 1-12 test (#946)

Not in the export; the app shows it on the ride's page. A finished, recorded ride is a test when its
segments hold exactly one free 60 s segment named "RPO 1" and after it exactly one free 720 s segment
named "RPO 12" (letter case and surrounding spaces ignored). Each effort runs over its ridden seconds;
its power is their mean with a second without power counting as 0 W, rounded to whole watts.
`Segment.avgPower` in the export may leave such seconds out, so a value worked out from it can differ
slightly.

- **FTP** = round(RPO 12 − 0.05 × RPO 1) (Brambilla, GCN Italia 2019; Gotti et al., Int J Sports
  Med 2026, doi 10.1055/a-2974-4845).
- **Not valid** (no FTP), checked in this order: an effort ridden shorter than 95 % of its planned
  seconds; power missing in more than 5 % of an effort's seconds; an ERG second in an effort apart from its first and last 3 s, where a late
  tick can carry the neighbouring segment's ERG (without ERG flags, its `modeUsed` `erg`/`mixed`); a pause starting inside an effort; more than 10 s in a row at 0 W in
  RPO 12; RPO 1 ≤ 1.2 × RPO 12; the seconds between the efforts averaging more than 70 % of the
  start FTP.
- **Hints** (FTP still offered): RPO 12's first 2 min above 115 % of its mean and its last 4 min
  below 95 % (started too hard), else its last 2 min above 110 % or its last full minute at least 5 %
  above every other (power left over); RPO 1's last 15 s above its first 15 s; the FTP more than 8 %
  from the start FTP; RPO 1 ÷ RPO 12 outside 1.4–3.0; the power from another source than most
  recorded rides of the athlete's 84 days before.
- **Start FTP**: the FTP the ride started with (`rideScaling`), else the history's newest entry that
  began before the ride's day, so a test that was applied keeps comparing against the old value.
- **Information only**: the mean heart rate of RPO 12's last 480 s; two-point CP =
  (RPO 12 × 720 − RPO 1 × 60) ÷ 660 and W′ = (RPO 1 − RPO 12) × 60 × 720 ÷ 660 J.
- On a test ride the bests suggest no FTP from 95 % of the 20-minute best.

Assumes: the 5 % deduction holds for the athlete; the study had 23 trained men, and the limits of the
checks and hints are a coach's heuristics. If not: the FTP can be off by about as much as the study's
limits of agreement; the hint at more than 8 % from the start FTP is the guard.

### Verdicts on a session (#748)

Since #856 the export carries the efficiency (watts per heartbeat over the work seconds,
`result.work.wattsPerBeat`, see "Work values"), and the MCP server's `ride_history` judges with the
same rule over the rides it lists: only rides trained in Capybara of one version of the session,
never imported rides, always over the work seconds. Watts per heartbeat of the same
session scatter by about 2.4 % per ride at the same power (the change from ride to ride by 3.4 %,
standard deviation). The app therefore calls a session "fitter" or "less fit" (the session's history,
the block page's Stronger list) only if, among the rides with an efficiency, from four rides the mean of the last
two deviates by at least 4 % from the mean of the first two, with two or three rides the last one by
at least 6 % from the first. The bike traffic light reads the running FTP estimate since #978
(see "Running FTP estimate").
Which rides are the same session (#856): rides of templates of one lineage with the same segment
count, order and seconds, rides in watts with the same name and segment seconds (`plan-v1.md` ›
"Comparing rides"); another version of a template is a session of its own.
Assumes: efficiency scatters by about 2.4 % per ride, approximately normally distributed; the
thresholds are set so that with unchanged form about one verdict in ten is wrong.
If not: with more scatter the app judges wrongly more often, with less it overlooks small real
changes for longer.

### Zones

- Power, share of FTP: Z1 below 55 %, Z2 up to below 75 %, Z3 up to below 90 %, Z4 up to below
  105 %, Z5 up to below 120 %, Z6 above.
- Heart rate from the LTHR (Coggan, since #849; before that Friel with 81/90/94/100 %): Z1 below
  69 %, Z2 69–83 %, Z3 84–94 %, Z4 95–105 %, Z5 from 106 %.
- Easy, middle and hard time of a ride: by power below 75 % of the FTP, from 75 % and from 105 %;
  without power by heart rate below 84 % of the LTHR, from 84 % and from 100 % (from max HR: below
  70 %, from 70 % and from 90 %).
- Heart rate from max HR, if the profile has no LTHR: limits at 60, 70, 80 and 90 %.

## Focus (`focus`, #658)

The context file's `focus` section shows, per main lift and for the bike, where the athlete stands:

- Strength: the values are the e1RMs per calendar day, as in the exercise's history: the day's best
  reliable set from the done sets of the main lift itself (also when it was logged as a substitute;
  variations don't count), completed days only. A day whose sessions all lie in deload weeks (rule as
  `deload` of the weekly series) doesn't count. Only main lifts with weight and reps have values.
- Bike: the best 20-minute power of every ride, with the time of the ride (trained and imported
  rides).
- `nowDate`, `bestDate`: for strength the calendar day (start of day), for the bike the time of the
  ride.
- `recent` (since #708): the highest value of the last 42 days before the export; the earliest on a
  tie. Missing if there is none there.
- `now` of a main lift with measurements (since #708): the running 1RM estimate, see "Running 1RM
  estimate".
- `now` of the bike (since #748, `rulesVersion` 7): the running FTP estimate at the export (see
  "Running FTP estimate") converted to 20 minutes, `now = watts ÷ 0.95`, and
  `nowBand = (high − low) ÷ 2 ÷ 0.95`, both from the whole-number `watts`, `low`, `high` and rounded
  to one decimal. `nowSessions` = `rides` of the heart-rate estimate. Carried forward (`carriedFrom`
  is set): `nowDate = carriedFrom`, `nowRecent = false`; otherwise `nowDate` = start of the newest
  ride with a counting segment up to the export, `nowRecent = true`. `recent` and `best` stay the
  best 20 minutes.
  Assumes: the heart-rate estimate counts, from the line at the export or carried forward
  (`heartRateWatts` is set); no imported ride is still waiting for its segments.
  If not: as for "`now` otherwise"; the floor alone (`floorWatts`) is only what was ridden.
- `now` otherwise (bike without a heart-rate estimate or export before `rulesVersion` 7, main lift
  without a measurement, export before #708): `recent`; if there is none, the newest value of all,
  then `nowRecent = false`.
- `best` of a main lift with measurements (since #745, `rulesVersion` 6): the highest level of the
  running 1RM estimate up to the export, see "Running 1RM estimate" › "Highest level"; `bestDate` is
  its day.
- `best` otherwise (bike, main lift without a measurement, export before `rulesVersion` 6): the
  highest value of all (the earliest on a tie).
- Values rounded to one decimal, ride hours to two.
- `weeks`: the last 12 weeks (ISO weeks, Monday first) up to the week of the export, with ride hours
  (`rideMinutes` ÷ 60), rides (`rideSessions`) and strength sessions (`strengthSessions`) from the
  weeks of `trainingLoad`; weeks without training stand with 0.
- A weekly target is met in a week if its value reaches at least the minimum; the running week is
  open until then, every earlier one not met.

## Planned figures (`validate_plan` › `summary.context`, #1075)

The MCP server works these out for a plan before it is saved; they aren't in the export. Only
numbers: none of them is a warning or an error.

- **Window.** The days the plan writes, with every day of the export (trained or planned, any
  block, the free rides and the imported rides of `trainingLoad.sessions`) in the calendar weeks
  they touch and on the day before and after them. Skipped days, the days the plan rewrites and a
  block the plan replaces (`replacesBlockId`) leave it. A trained day keeps the `load` of its
  session; every other day gets the estimate below.
- **Minutes of a strength day.** Time to the first set + sets × gap between sets, the medians of
  the last 12 completed strength days with a stopwatch time (`profile` › `sessionTiming`); without
  them 180 s per set (`fallbackSecondsPerSet`). At most 4 hours. A trained day keeps its stopwatch
  minutes.
- **Planned load of a strength day.** Mean planned RPE of its lifting sets (main lift, variation,
  accessory; without one 7) × minutes ÷ 6, as the load of a session counts it.
- **Planned load of a ride.** hours × (NP ÷ FTP)² × 100 with the FTP of the profile. NP comes
  from the target watts: the fourth root of the mean of watts⁴ over the segments' seconds; a
  segment's watts are its ERG target (the middle of its power range), a segment without one counts
  at 50 % of FTP. A library ride is resolved with the profile and its own `scalePercent`, without
  the day's form. Without an FTP a ride has minutes but no load.
- **Hard ride.** At least 5 minutes at 90 % of FTP or more (power zone 4 and up). An imported ride
  has no segments: it counts as hard when its intensity, read back from its load
  (√(load ÷ hours ÷ 100)), is 0.8 or more.
- **Heavy legs.** A set at RPE 8 or more of a squat or deadlift: the built-in ones, a main lift
  with at least half of its muscle shares in quads, glutes and hamstrings, or a variation of one
  of them.
- **Long ride.** 150 minutes or more: a planned ride from its segments' seconds, a trained or
  imported one from its duration.
- **Hard day** (`hardDays`, since #1140 as the coach guide counts it). Heavy legs, a hard ride or a
  long ride. A long ride doesn't pair with heavy legs in `legsAndHardRide`, which is about intensity.
- **Heavy-lift day** (`heavyLiftDays`, #1140). A set at RPE 8 or more of any main lift or
  variation, bench too. Up to MCP 1.62.0 this counted as a hard day, and a long ride didn't.
  **Free days** of a week: 7 minus the days with a session.
- **Weeks** run Monday to Sunday.
- **Against the last weeks.** The mean `total` of the 4 weeks of `trainingLoad.weeks` before the
  first week the plan touches, leaving out a week that wasn't over when the export was written; `vsRecentPercent` = week's planned load ÷ that mean − 1.
- **Weight of a main-lift set.** The plan's weight, else 1RM × the lift's load curve for its reps
  at its RPE after the sets of the same exercise before it that day with an RPE (`WeightSuggestion`,
  since #1091; see "Fatigue over the sets"), rounded to the lift's own weight step (0.5 kg without one;
  the app rounds to the step in Settings). A line holds equal sets of equal weight in a row. The 1RM is the plan's start 1RM, else the one in Settings
  valid on the first day; for a revision the block's frozen 1RM.
- **Start 1RM against the estimate.** `differencePercent` = start ÷ running estimate − 1;
  `withinBand` when the difference is at most the estimate's spread (`nowBand`).

## What the second calculator can't check yet

The planned figures of `validate_plan` (#1075) aren't in the export, so it doesn't recompute them.


For the `focus` section (#658), the bike needs the recordings of the imported rides
(`--recordings`); without them it stays unchecked, except for a `now` from the FTP estimate (#748),
which it recomputes from the exported segments.

For the FTP estimate (#712), it recomputes line, estimate, spread and aerobic power from the exported
segments, the segments of the imported rides only with the recordings. It takes floor and suggestion
as they stand: for those it would need the rides of 90 days and the state of two weeks earlier, so
also the series of the sessions ridden in Capybara. It takes an LTHR learned from hard rides (#736)
as it stands too: the export doesn't carry the rides' 20-minute heart rates.

Zone times are not in the export. The power profile of the ride's day and the estimates can only be
checked with an export that has the columns `ftpThen`, `maxHrThen` and `lthrThen` (since #631).
