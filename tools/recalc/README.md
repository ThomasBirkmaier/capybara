# recalc: a second calculator for the app's figures

`recalc` recalculates the derived figures of a Capybara export (1RM estimates, tonnage, the
weekly series, training load, fitness and fatigue, the ride figures) and lists every value that
differs from what the app wrote. It is written from the documentation in `docs/interchange/`
alone, above all `calculation-rules.md`, not from the Swift code. So a difference means one of two
things: the app has a bug, or a rule is not written down the way the app applies it.

It only reads. Plain Python 3 (3.9 or newer), no packages to install.

## Run it

```bash
python3 tools/recalc/recalc.py \
    --export "<exchange folder>" \
    --recordings "<exchange folder>/FIT" \
    --recordings "<unpacked Strava archive>" \
    --report /tmp/recalc.md
```

- `--export`: the Claude exchange folder (or its `Export/` subfolder) with
  `capybara-context.json` and `capybara-history.json`.
- `--recordings` (optional, repeatable): folders with the original FIT, TCX or GPX files. With
  them the tool also recalculates normalized power, best efforts and the load of every imported
  ride from the recording; without them those checks are skipped and say so.
- `--report`, `--json`: write the full list of differences to a file.
- The exit code is 1 when any value differs.

The export holds personal training data. Never commit an export, a recording or a report made
from them; the tests use made-up data only.

## Reading the result

Each check prints how many values it compared and how many differ. A `note` names values that
only match an older rule: the export was written by an app build from before a rule changed
(the tool recognizes this from the export itself, for example a missing `ftpThen` column or the
`rulesVersion` of the weekly series). Those are not deviations; a fresh export makes them go.

The `Data` check is not a calculation rule: it looks for a 1RM that was accepted from a set
which no longer backs it (issue #668).

## When a rule changes

1. Change the rule in the Swift package and its tests.
2. Change `docs/interchange/calculation-rules.md`.
3. Change the tool from the doc, and keep the old rule recognizable where exports written
   before the change would otherwise show up as deviations.

## Tests

```bash
python3 -m unittest discover -s tools/recalc -t tools/recalc
```

"Mac checks" also runs the tool on every change over the export the package's half-year
simulation writes (`CAPYBARA_SIM_EXPORT`, made-up data), so a rule the app applies differently
from the docs turns the check red.

## Layout

| File | Contents |
|---|---|
| `capyrecalc/export.py` | reads the two export files |
| `capyrecalc/fitfile.py`, `tracks.py` | FIT, TCX and GPX into a per-second series |
| `capyrecalc/rpe.py`, `strength.py` | RPE table and load curve with the fatigue per set (#1091), e1RM, tonnage, weekly series, running estimate |
| `capyrecalc/curves.py` | learning the personal load curve and fatigue of each main lift (#734, #1091) |
| `capyrecalc/factors.py` | learning a variation's factor from its own sets (#735) |
| `capyrecalc/rides.py`, `activities.py` | ride figures, matching recordings to activities |
| `capyrecalc/profile.py` | FTP, max heart rate and LTHR of a ride's day |
| `capyrecalc/threshold.py` | steady segments and the running FTP estimate |
| `capyrecalc/load.py` | load per session, fitness, fatigue, form, blocks |
| `capyrecalc/checks.py`, `report.py` | the comparisons and their output |
