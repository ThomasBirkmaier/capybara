---
id: f124b053-ea80-471f-8e4d-8e14a7fc38ca
type: system-requirement
status: draft
title: Reopen a finished day
requirement-type: functional
acceptance-criteria:
  - key: vst3
    text: Given a finished day, when it is reopened, then it is planned again, the stored time is handed back, and the finish figures stay so that finishing again keeps them.
  - key: t0ts
    text: Given another day holds the stopwatch, when a day is reopened, then its time stays recoverable and its start is cleared; with a free stopwatch it runs on from the stored time.
  - key: s6cc
    text: Given a finished day whose start is known, when it is reopened with a free stopwatch, then its start stays as it was.
packages:
  - { id: 517ffd01-1331-4312-b758-e159745dcf07, version: n2:fb0ec387d004d0c9, title: Strength session }
verification-method: test
derives-from:
  - { id: 92c6d276-68c0-4216-ace0-386cf9a707c4, version: n2:94262aff96d91db2, title: "Finish, skip and reopen a session" }
---

The app SHALL let the athlete reopen a finished day to correct it, SHALL let its stopwatch run on from the stored time when it is free, and SHALL keep the finish figures that cannot be worked out again.
