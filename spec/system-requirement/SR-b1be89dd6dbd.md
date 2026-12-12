---
id: ab131b1d-abd9-4927-8815-b1be89dd6dbd
type: system-requirement
status: draft
title: Show each device's battery as a ring
requirement-type: functional
acceptance-criteria:
  - key: r3r4
    text: Given a battery level, when its band is chosen, then 25 % and more is fine, 10 % to 24 % is low, and below 10 % is critical.
  - key: h51f
    text: Given a power meter whose two pedals report different levels, when the band and the shown percentage are chosen, then the weaker pedal counts and is named left or right.
  - key: d47z
    text: Given every battery of a device at 25 % or more, when its chip is drawn, then no percentage is shown; given one below 25 %, then the percentage of the weaker battery is shown.
  - key: xyzn
    text: Given a device that is not connected now but whose battery was read before, when its ring is drawn, then it shows the last level as old, with the time of that read.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: 8d03f62b-e38e-4989-84ab-616029fff416, version: n2:da7a699e3f09726e, title: See how full my ride devices are }
---

The app SHALL show the battery level of each paired device as a ring around the device's symbol on the ride screens and the Ride tab. The app SHALL colour the ring by the band of the level. The app SHALL show the percentage beside the ring only below 25 %.
