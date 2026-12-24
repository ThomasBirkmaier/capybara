---
id: 30306336-9c3f-45fb-a4ae-c49cf01dfdf2
type: system-requirement
status: draft
title: Compare the last blocks in tiles
requirement-type: functional
acceptance-criteria:
  - key: gy1s
    text: Given two blocks in a row, when the later one is compared, then each change is its value divided by the earlier value minus one, for load per week, ride hours per week, best 20-minute and best 5-minute power.
  - key: ss32
    text: Given the first block, a block shorter than a week, or a block before it without the value or with a value of 0, when the change is worked out, then that change is missing.
  - key: r3jq
    text: Given a block closed or left open after training only its first days, followed by another block, when its figures are worked out, then it ends after its last trained or skipped day, so it counts none of the next block's sessions and its deload weeks end there too.
verification-method: test
derives-from:
  - { id: 0e1e76c6-0d17-4ea1-a804-88e6f727c734, version: n2:2c67e37fa4713ee6, title: See the strain of all my training together }
packages:
  - { id: 6d1ba678-d34d-4383-9dae-44381b789a11, version: n2:7aadbb60d2b4db81, title: "Today, training load and focus" }
---

The app SHALL compare the last four blocks in four tiles: load per week, ride hours per week, best 20-minute power and best 5-minute power. Each tile SHALL show the change of the chosen block against the block before it.
