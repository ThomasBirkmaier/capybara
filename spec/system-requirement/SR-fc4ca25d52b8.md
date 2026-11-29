---
id: 6ebd630e-59bb-4857-adca-fc4ca25d52b8
type: system-requirement
status: draft
title: Finish a day with its time
requirement-type: functional
acceptance-criteria:
  - key: pvh4
    text: Given a day without a stored time, when it is finished, then it is trained with the stopwatch's time; an existing time and existing finish figures are kept.
  - key: v00w
    text: Given a day is finished or skipped, when the stopwatch and draft are looked at, then the day's own are freed and another day's stopwatch stays.
packages:
  - { id: 517ffd01-1331-4312-b758-e159745dcf07, version: n2:fb0ec387d004d0c9, title: Strength session }
verification-method: test
derives-from:
  - { id: 92c6d276-68c0-4216-ace0-386cf9a707c4, version: n2:94262aff96d91db2, title: "Finish, skip and reopen a session" }
---

When the athlete finishes a day, the app SHALL mark it trained, store the session's time and its finish figures once, and free the stopwatch.
