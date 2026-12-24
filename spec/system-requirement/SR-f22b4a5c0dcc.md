---
id: 77bb9988-6bce-4003-a0f5-f22b4a5c0dcc
type: system-requirement
status: draft
title: Show what comes next at the foot of the ride
requirement-type: functional
acceptance-criteria:
  - key: ryc9
    text: Given a planned ride, when a segment runs, then the field at the foot shows the next segment with a length, its duration and its targets, and says so in the last segment.
  - key: r20x
    text: Given a ride with at least two efforts, when a segment runs, then the interval card counts the running effort, or during a recovery the next one, among all efforts, and counts nothing after the last effort.
  - key: jxq6
    text: Given a segment that runs, when the interval card is drawn, then it shows the time left until the plan ends, the rest of the running segment and every later one.
verification-method: test
derives-from:
  - { id: ea27836a-1f54-4195-a46c-3736433f6c43, version: n2:fcc882421023af16, title: Finish a ride whose hard parts are too hard today }
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
---

During a planned ride the app SHALL show in one field at the foot of the screen the next segment with its duration, power and cadence target. The interval card SHALL show which effort of how many runs or comes next and the time left in the plan. In a free ride the foot of the screen SHALL hold the trainer's settings.
