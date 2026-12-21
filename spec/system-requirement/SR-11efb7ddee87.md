---
id: 69fb1504-f022-4626-81c2-11efb7ddee87
type: system-requirement
status: draft
title: Judge each lift's trend over six weeks
requirement-type: functional
acceptance-criteria:
  - key: hfyt
    text: Given a lift's estimates, when its trend is judged, then it compares now with six weeks ago, and the change must reach 2 % and the estimate's spread.
  - key: b3ny
    text: Given fewer than three measured days over two weeks, a pause of more than six weeks, or no logged day, when the trend is judged, then there is no verdict, the estimate still shows in the paused case, and a lift never trained is still listed without a value, so its page and its first 1RM can be reached.
  - key: s3wd
    text: Given a lighter deload week, named or not, when the trend is judged, then it counts but does not by itself make the lift falling.
  - key: v0kk
    text: Given first sets at different weights, when the first-set RPE is charted, then the weight trained most often is used, on a tie the one used last.
packages:
  - { id: a7d70f5c-a953-4712-bee0-6b653ae97954, version: n2:b6fe06b2985767bc, title: Progress and statistics }
verification-method: test
derives-from:
  - { id: ee65a8c1-6aad-43ef-9648-2025e0b52625, version: n2:992272c05302cf69, title: See whether I am getting stronger }
---

The app SHALL judge a lift by its running 1RM estimate now against six weeks ago, needing a change of 2 % that also exceeds the estimate's own spread, and at least three measured days over two weeks.
