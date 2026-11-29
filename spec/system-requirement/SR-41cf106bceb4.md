---
id: 1e87c257-69b2-4d54-9a96-41cf106bceb4
type: system-requirement
status: draft
title: Judge a trend as rising, stagnating or falling
requirement-type: functional
acceptance-criteria:
  - key: r2f8
    text: Given values over a window, when the trend is judged, then a 2 % rise is rising, a 2 % fall falling and less stagnating, and one outlier does not flip it.
  - key: xzth
    text: Given too few values, too short a span or only old values, when the trend is judged, then there is no verdict.
packages:
  - { id: a7d70f5c-a953-4712-bee0-6b653ae97954, version: n2:b6fe06b2985767bc, title: Progress and statistics }
verification-method: test
derives-from:
  - { id: ee65a8c1-6aad-43ef-9648-2025e0b52625, version: n2:992272c05302cf69, title: See whether I am getting stronger }
---

The app SHALL call a value rising when its fitted trend over the window rises by 2 % or more, falling when it falls as much, and stagnating otherwise, and SHALL give no verdict on too few or too old values.
