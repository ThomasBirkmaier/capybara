---
id: 4d51721e-9e92-42ba-a279-52cffd85c76d
type: system-requirement
status: draft
title: Show which set comes next
requirement-type: functional
acceptance-criteria:
  - key: kxkc
    text: Given an exercise with logged and open sets, when it is shown, then the first open set is current, the logged ones done and the rest upcoming; once all are logged, none is current.
  - key: kntk
    text: Given a finished, skipped or read-only day, when its sets are shown, then a logged set shows as done, and a set never logged shows its number and a dash instead of each value.
  - key: c9jw
    text: Given an exercise, when its progress is shown, then it names the current set out of all sets, the last set once all are logged, and no set when the exercise has no rows; the log sheet names the set it is open for.
  - key: t0w9
    text: Given a set with values but no time stamp, when it is checked, then it counts as logged; an empty unstamped set does not.
  - key: c6yk
    text: Given an exercise, when it is checked, then it is done once all its sets are logged or it is skipped, and not without any set.
  - key: ts2h
    text: Given a day, when it is checked, then it has open sets while any not-skipped exercise has one, and it is fully logged once every set is logged and at least one was performed.
  - key: d2c0
    text: Given a day status stored as text, when it is read, then planned, skipped and the other statuses read back, and an unknown value reads as planned.
packages:
  - { id: 517ffd01-1331-4312-b758-e159745dcf07, version: n2:fb0ec387d004d0c9, title: Strength session }
verification-method: test
derives-from:
  - { id: 093ecc37-273e-4948-8193-e34e68b90b7b, version: n2:1c5f705fb38669a9, title: Log every set quickly and correctly }
---

The app SHALL show each set as done, current or upcoming, with the current set being the first open one, and SHALL name the current set out of all sets of the exercise.
