---
id: f8a8bc0a-ae12-46b9-969c-dfadb6470b7c
type: system-requirement
status: draft
title: Keep devices and screen awake only while the ride runs
requirement-type: functional
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: fb457d8f-c698-40e7-9bd4-394cdbf741c6, version: n2:0580e7044a290855, title: Ride with my sensors and trainer }
acceptance-criteria:
  - key: d4wn
    text: Given a ride paused or not started, when the app is in the background, then its devices go five minutes after the later of the pause and going to the background, a running ride keeps them however long, and in the front nothing goes.
  - key: v9zy
    text: Given the ride screen, when its stopwatch runs, then the screen does not lock on its own, and when it is paused or not started it may.
---

The app SHALL keep the screen from locking on its own only while the ride's stopwatch runs, and SHALL let the ride's devices go once the app has been in the background with the ride paused or not started for five minutes, connecting them again when the app comes back to the front.
