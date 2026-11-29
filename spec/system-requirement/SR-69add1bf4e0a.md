---
id: af72d75f-e30b-4993-b72c-69add1bf4e0a
type: system-requirement
status: draft
title: Start a scheduled block early
requirement-type: functional
acceptance-criteria:
  - key: h9gd
    text: Given a scheduled block whose first day is still ahead and of which nothing is trained, when the athlete starts it now, then its first session moves to today at the same time of day, every other session and the block's start date stay as planned, and the block runs.
  - key: xgf4
    text: Given another block is running, when the athlete starts a scheduled block now, then the started block runs and the block that was running moves to the earlier blocks and stays open.
  - key: wyrr
    text: Given a workout or a ride is running, or something of the block is trained, or the block is a draft or has already begun, when the athlete wants to start it now, then the app does not allow it and moves nothing.
  - key: f0dk
    text: Given rides planned before the block's first strength session, when the block is started now, then the first strength session moves to today; only a block without a strength session moves its first ride.
packages:
  - { id: 8ea18451-37a4-4b72-9cd8-50993d38861d, version: n2:7644c38d21cd484a, title: Block planning }
verification-method: test
derives-from:
  - { id: c149bbb8-e359-41cc-aeef-969a09bab67f, version: n2:4d4263d93a77f659, title: Decide when a block runs }
---

The app SHALL let the athlete start a scheduled block before its first day by moving its first strength session to today, SHALL keep every other session and the block's start date as planned, and SHALL leave the block that was running until then open.
