---
id: 33f455d0-35ef-47d4-8a1d-fe6a3c26f93e
type: system-requirement
status: draft
title: Signal by touch when a chart reading moves to another point
requirement-type: functional
acceptance-criteria:
  - key: cx32
    text: Given a finger that starts reading a chart, when the reading shows its first point, then the app gives one plain signal.
  - key: nq3s
    text: Given a reading on a point, when the finger moves but the reading stays on the same point, then the app gives no signal.
  - key: x9k4
    text: Given a reading on a point, when the reading moves to another point that is not the highest, then the app gives one plain signal.
  - key: gbdh
    text: Given a chart over days whose first line has different values, when the reading moves to the point with that line's highest value, then the app gives one firm signal instead of the plain one.
  - key: rz35
    text: Given a chart over days whose first line has the same value on every point, when the reading moves to any of its points, then the app gives the plain signal.
  - key: bbz3
    text: Given a reading, when the finger lifts, then the app gives no signal.
packages:
  - { id: a7d70f5c-a953-4712-bee0-6b653ae97954, version: n2:b6fe06b2985767bc, title: Progress and statistics }
verification-method: test
derives-from:
  - { id: c8202f1d-0163-4f2a-90bb-7b9246301625, version: n2:2288dc2937e4ddd9, title: Read exact values in every chart }
---

While the athlete reads a chart with a finger, the app SHALL signal once by touch each time the reading moves to another data point. On a chart of values over days, when that point holds the highest value of the chart's first line and that line has different values, the app SHALL give a firmer signal instead.
