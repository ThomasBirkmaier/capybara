---
id: f26d8a58-bbf0-4b11-b2dd-f2a0eb2f30f4
type: system-requirement
status: draft
title: Recover the session time after a crash
requirement-type: functional
acceptance-criteria:
  - key: qgbh
    text: Given a running session and a later logged set, when the app launches, then the time is counted up to that set, never past now and never before the start.
  - key: rfj8
    text: Given only the first set's mark, when the app launches, then the time stops there; a first set of an earlier run adds nothing, and without any set the lost run counts nothing.
  - key: j9th
    text: Given a paused or no session, when the app launches, then it stays as it is; pauses survive and a second check changes nothing.
packages:
  - { id: 517ffd01-1331-4312-b758-e159745dcf07, version: n2:fb0ec387d004d0c9, title: Strength session }
verification-method: test
derives-from:
  - { id: 17a76414-f776-40c3-8a54-b81d87e5c771, version: n2:ec16395da5bcc9cf, title: Know how long I trained and rested }
---

When the app was ended while a session ran, the app SHALL stop the session's time at its last logged set at the next launch, and SHALL never invent time.
