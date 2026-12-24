---
id: d1e9ab66-51a3-49a8-8af5-fb77ad78b3c0
type: system-requirement
status: draft
title: Change a set's values with wheels
requirement-type: functional
acceptance-criteria:
  - key: kwsc
    text: Given the weight wheel, when it opens, then it runs from 0 on the weight grid to at least 40 steps above the current weight, keeps an off-grid current weight selectable, and never shows rounding noise.
  - key: tjg1
    text: Given the reps and RPE wheels, when they open, then reps reach at least 30 and 10 above the current count, and RPE runs 6 to 10 in halves and keeps an off-list current value.
  - key: zy67
    text: Given a weighted set without a weight or a reps set without a rep, when the athlete wants to save it, then Save is disabled.
  - key: pw8v
    text: Given a typed weight "62,5", "+5" or with spaces, when it is read, then it is taken as a number; anything else is refused; typed hold times read "1:30" and bare seconds.
  - key: yjp7
    text: Given a set, when its weight or reps are set from the wheels or its RPE or time is stepped, then the weight keeps four decimals, RPE and time stay on their grid, nothing goes below 0, RPE stays between 6 and 10, and the set is marked as touched.
  - key: pr39
    text: Given a set's own target weight is stepped, when it changes, then only that set changes, never another set or the plan, and never below 0.
  - key: nzf9
    text: Given a wheel in the set sheet turned hard to its first row, when the athlete drags it the other way, then the wheel turns to another value instead of the sheet changing its height.
  - key: zjts
    text: Given pounds as the unit, when 135 lb is picked on the wheel or typed, then the set stores the weight that reads back as 135 lb, not 134.99 lb.
  - key: z47k
    text: Given a weight of 1050, when it is put into the field for typing, then it is written without a group separator, so it reads back as 1050.
packages:
  - { id: 517ffd01-1331-4312-b758-e159745dcf07, version: n2:fb0ec387d004d0c9, title: Strength session }
verification-method: test
derives-from:
  - { id: 093ecc37-273e-4948-8193-e34e68b90b7b, version: n2:1c5f705fb38669a9, title: Log every set quickly and correctly }
---

The app SHALL let the athlete change a set's weight on the weight grid, reps, RPE from 6 to 10 in half steps and hold time in 5-second steps, never below 0, and SHALL allow typing a weight with a comma.
