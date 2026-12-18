---
id: 08bf305d-07b9-4b47-ba34-04bffecb6c4d
type: system-requirement
status: draft
title: Tap once when 10 seconds of a rest are left
requirement-type: functional
acceptance-criteria:
  - key: pqs4
    text: Given a running rest of 90 seconds, when 80 seconds have passed and 10 seconds are left, then the app gives one light tap.
  - key: g84v
    text: Given a running rest of 90 seconds, when the athlete adds 15 seconds with 20 seconds left, then the light tap comes when 10 seconds of the longer rest are left.
  - key: rsd9
    text: Given a running rest that already gave its light tap, when the athlete adds 15 seconds, then the app gives no second tap.
  - key: t56w
    text: Given a running rest with 20 seconds left, when the athlete takes 15 seconds away, then the app gives no light tap for that rest.
  - key: gmkj
    text: Given a rest of 10 seconds, or a running rest picked up at a relaunch with 5 seconds left, when it runs down, then the app gives no light tap.
packages:
  - { id: 517ffd01-1331-4312-b758-e159745dcf07, version: n2:fb0ec387d004d0c9, title: Strength session }
verification-method: test
derives-from:
  - { id: 17a76414-f776-40c3-8a54-b81d87e5c771, version: n2:ec16395da5bcc9cf, title: Know how long I trained and rested }
---

While a rest between sets runs with the app in front, the app SHALL give one light tap when 10 seconds of the rest are left. The app SHALL give this tap at most once per rest. The app SHALL give no tap when the rest reaches its last 10 seconds by a start, a shortening or a relaunch rather than by running down.
