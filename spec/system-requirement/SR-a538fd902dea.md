---
id: 24f7ceab-c21e-4a45-97d8-a538fd902dea
type: system-requirement
status: draft
title: Signal the end of a hold on a locked phone
requirement-type: functional
acceptance-criteria:
  - key: rvt5
    text: Given a 60 s hold, when it has run 0 s and 59 s, then the screen stays on; when it has run 60 s or longer, then the screen may lock by itself again.
  - key: vhdn
    text: Given a 60 s hold that has run 20 s, when the app plans the end notification, then it fires 40 s later.
  - key: fsrr
    text: Given a 60 s hold with less than 1 s left or already finished, when the app plans the end notification, then it plans none.
verification-method: test
derives-from:
  - { id: 093ecc37-273e-4948-8193-e34e68b90b7b, version: n2:1c5f705fb38669a9, title: Log every set quickly and correctly }
packages:
  - { id: 517ffd01-1331-4312-b758-e159745dcf07, version: n2:fb0ec387d004d0c9, title: Strength session }
---

While a [Hold](reqseq:a00bcfb5-f7a6-4142-b92a-2f5c30d3214e?version=n2:3f10b16c4cd28558) counts down, the app SHALL keep the screen from locking by itself. When the app is not in front at the end of a hold, the app SHALL signal the end with a notification.
