---
id: 032ece20-ff57-42af-b5c1-acdf6cfa7482
type: system-requirement
status: draft
title: End the ride's Live Activity with the ride
requirement-type: functional
acceptance-criteria:
  - key: q6x0
    text: Given Live Activities of rides A and B, when the app starts and picks up ride A, then it ends the one of ride B and keeps the one of ride A.
  - key: thty
    text: Given Live Activities of rides A and B, when the app starts without a ride to pick up, then it ends both.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: 23625c6d-0832-4c4e-be3e-a1ee2242d4bf, version: n2:19397d05f8ee3a6b, title: Never lose a ride }
---

The app SHALL end a ride's Live Activity when no ride screen holds the ride's devices any more. At launch it SHALL end every ride Live Activity that does not belong to the ride it picks up.
