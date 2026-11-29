---
id: 81b79d34-99c5-4a06-b683-0a4dddd0ec67
type: system-requirement
status: draft
title: Show the next block and the days until it starts
requirement-type: functional
acceptance-criteria:
  - key: gd7y
    text: Given no running block, a draft and two scheduled blocks, when the next block is looked up, then it is the scheduled block starting soonest, never the draft, and only from the athlete's own blocks.
  - key: qwss
    text: Given the next block's first day has come, when the next block is looked up, then it is no longer next because it runs.
  - key: g3rv
    text: Given a block starting tomorrow morning and it is late evening today, when the days until it starts are counted, then the count is 1.
packages:
  - { id: 8ea18451-37a4-4b72-9cd8-50993d38861d, version: n2:7644c38d21cd484a, title: Block planning }
verification-method: test
derives-from:
  - { id: c149bbb8-e359-41cc-aeef-969a09bab67f, version: n2:4d4263d93a77f659, title: Decide when a block runs }
---

When no block is running, the app SHALL name the scheduled block that starts soonest and the number of calendar days until it starts.
