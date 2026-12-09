# Mutation testing

Answers one question: **which bugs would the tests of `Packages/CapybaraTraining` not notice?**

`mutate.py` plants a few hundred small deliberate bugs ("mutants") in the package's logic, one
at a time: `<` becomes `<=`, `+` becomes `-`, a constant grows by 10 %, a `guard` no longer
stops anything, a statement disappears. Then it runs the tests against each one. A mutant the
tests catch is fine. A mutant that survives marks a blind spot.

## Safety

- The bugs only ever exist in a detached, throw-away git worktree (default
  `/tmp/capybara-mutation-sandbox`). The real checkout is used for nothing but
  `git worktree add`.
- The sandbox contains a generated `MutationSwitch.swift`. It and the mutated sources must
  never be committed; the worktree is detached and is removed with `cleanup`.

## Running it (on the Mac)

```bash
export DEVELOPER_DIR=/Applications/Xcode.app
python3 scripts/mutation-testing/mutate.py run \
    --repo ~/Developer/Capybara-Workspace/Capybara-iOS --ref <commit> \
    --out ~/Developer/capybara-mutation-results --sites 600 --budget-minutes 150
python3 scripts/mutation-testing/mutate.py cleanup --repo ~/Developer/Capybara-Workspace/Capybara-iOS
```

It builds once, runs the clean tests once, then runs the tests once per mutant (stopping at
the first failing test) until the mutants or the time budget run out. `summary.md` and
`results.json` in the output folder are rewritten after every mutant, so a run can be read
while it is going and still has its results when it is stopped.

After adding tests, check that they close the gaps by planting the same mutants again:

```bash
python3 scripts/mutation-testing/mutate.py run --repo ~/Developer/Capybara-Workspace/Capybara-iOS --ref <new commit> \
    --out ~/Developer/capybara-mutation-rerun \
    --reuse ~/Developer/capybara-mutation-results/results.json --only survived,not_covered
```

`--focus data-loss` (with `scan` or `run`) narrows the mutants to the paths where a bug can lose
logged training: backup and restore, the session and stopwatch, and the importers that write into
the store (`FOCUS_SETS` in the script). About 1,000 possible mutants in 32 files.

`python3 scripts/mutation-testing/mutate.py scan --repo .` lists possible mutants without
building anything and works without a Swift toolchain.

## How it works

All mutants are compiled into one build. Each sits behind a runtime switch
(`CAPY_MUTANT=<id>`), so `a < b` becomes `a <~~ 17 ~~~ b`, an operator that behaves like `<`
unless mutant 17 is switched on. Mutants the compiler rejects (a `+` that joins strings, a
removed statement that initialised a constant) are dropped and the build repeated.

Results per mutant:

| status | meaning |
|---|---|
| `killed` | a test failed: the tests notice this bug |
| `timeout` | the tests hung: noticed as well |
| `survived` | the mutated code ran in a test, but every test passed: a blind spot |
| `not_covered` | no test ever reached the mutated code |
| `flaky` | a test failed although the mutated code never ran |

A surviving mutant is not always a missing test. Some change nothing that matters (a `<` vs
`<=` where both sides can never be equal). Read each one before writing a test for it.

## Scope

The logic folders of the package (`SCOPE_DIRS` in the script). Models, persistence and the
pure data tables of the exercise catalog and FIT categories are left out.
