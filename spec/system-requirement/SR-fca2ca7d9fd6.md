---
id: 85fcc40b-c89a-472d-b149-fca2ca7d9fd6
type: system-requirement
status: draft
title: Keep rides when weeks are added or moved
requirement-type: functional
acceptance-criteria:
  - key: dg8y
    text: Given a week with a ride, when a week is added, then the ride is copied with its plan, strength stays on the training weekdays and the ride on its own.
  - key: x8pj
    text: Given the weekdays change, when the days are moved, then only strength days move and no ride is removed.
packages:
  - { id: d2fa0dc1-1c81-4c50-90ba-ce0e9bdab847, version: n2:579a061a26fb802c, title: Planning rides }
verification-method: test
derives-from:
  - { id: 403de636-cc0d-4f35-87a6-222f5e208d38, version: n2:01cdbe8cacbc54e1, title: Plan rides next to strength training }
---

When a [Week](reqseq:a222446d-6cd4-44eb-89bb-ee92905de4fc?version=n2:684b5e36c59a8413) is added or the training weekdays change, the app SHALL copy each ride day with its plan onto its own weekday and SHALL never remove a ride.
