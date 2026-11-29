---
id: a5532b76-f0c2-4e2b-8ac4-f2d5edce6efa
type: system-requirement
status: draft
title: Finish the day after its last set
requirement-type: functional
acceptance-criteria:
  - key: p11z
    text: Given the last open set is logged, also out of order across exercises, when the app checks the day, then it offers to finish; while other sets are open or a set is reopened, it does not.
  - key: d7tg
    text: Given the only set of a day is logged with all values 0, when the app checks the day, then it does not offer to finish.
  - key: qg9z
    text: Given the last open exercise is skipped, when the app checks the day, then it offers to finish; while another exercise is open, it does not.
packages:
  - { id: 517ffd01-1331-4312-b758-e159745dcf07, version: n2:fb0ec387d004d0c9, title: Strength session }
verification-method: test
derives-from:
  - { id: 92c6d276-68c0-4216-ace0-386cf9a707c4, version: n2:94262aff96d91db2, title: "Finish, skip and reopen a session" }
---

When the athlete logs the last open set of a day, the app SHALL offer to finish the day, but not when nothing was performed.
