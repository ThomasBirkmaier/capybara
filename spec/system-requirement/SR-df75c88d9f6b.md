---
id: 2d576c55-d2f6-43c3-80b6-df75c88d9f6b
type: system-requirement
status: draft
title: Split the export into context and history
requirement-type: functional
acceptance-criteria:
  - key: k1zn
    text: Given the store, when the context is written, then it carries header, 1RMs, library index and categories, the active and planning blocks plus the latest closed one, and marks only the free-rides container.
  - key: ymrs
    text: Given sets and rides, when they become rows, then log times are seconds since the start or the first set, empty notes drop out, rides drop raw streams, muscle shares are kept per exercise, and numbers are integers or three decimals, invalid as null.
  - key: vzsk
    text: Given both files, when they are written, then they round-trip without line breaks and much smaller than before, unchanged data gives identical bytes, and the history is kept only when the folder holds exactly the last one written.
  - key: s5gx
    text: Given the weekly series, when it is exported, then its rows equal the statistics, two lifts in a week keep their own hard sets, ride rows equal the exported results, and deload weeks are found by name and by volume against the true median.
  - key: wbkn
    text: Given a finished block and, after it, a free ride from the Bike tab, when the context is written, then it carries the finished block as the latest closed one and not the free-rides container.
  - key: kywm
    text: Given free rides from the Bike tab in two calendar weeks, when the weekly series is exported, then it has one ride row per calendar week, each starting on its first ride.
  - key: fwtj
    text: Given a block whose plan marks a short first week as no deload and its last week as a deload, when the weekly series is exported, then only the last week is a deload, the first is not guessed by its light volume, and both marks are written.
packages:
  - { id: 4ca9eacb-7fa8-4088-917b-0b7512b2baa7, version: n2:2d935f91a2a82b07, title: Claude exchange - export }
verification-method: test
derives-from:
  - { id: 544c4636-00e8-4c35-b2e9-6fe2d5d10401, version: n2:8a06ed326de2fe3a, title: Keep the export small for Claude }
---

The app SHALL write a compact context file with the running and planned blocks and only the latest closed one, and a history file with the rest, both as table rows without line breaks, and SHALL rewrite the history only when it changed.
