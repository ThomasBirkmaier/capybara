---
id: 7f266027-51e1-4563-9bcf-55ad7fe2f10a
type: system-requirement
status: draft
title: Move on to the next exercise
requirement-type: functional
acceptance-criteria:
  - key: qpqx
    text: Given the last open set of an exercise is logged, when the next exercise is chosen, then it is the next open one; while sets of the same exercise are open, it stays.
  - key: vygw
    text: Given finished, skipped and open exercises, when the day's cards are shown, then every exercise shows in the day's order, the finished and skipped ones included.
  - key: pxff
    text: Given the last open exercise is finished, when the next exercise is chosen, then there is none.
packages:
  - { id: 517ffd01-1331-4312-b758-e159745dcf07, version: n2:fb0ec387d004d0c9, title: Strength session }
verification-method: test
derives-from:
  - { id: 093ecc37-273e-4948-8193-e34e68b90b7b, version: n2:1c5f705fb38669a9, title: Log every set quickly and correctly }
---

When the last open set of an exercise is logged or the exercise is skipped, the app SHALL move on to the next open exercise and pass over skipped ones.
