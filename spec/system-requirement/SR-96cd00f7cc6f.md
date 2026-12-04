---
id: 21344281-8087-4fd9-bd94-96cd00f7cc6f
type: system-requirement
status: draft
title: Offer a short library of proven rides
requirement-type: functional
acceptance-criteria:
  - key: kp2m
    text: Given the built-in library, when it is checked, then it is short with unique ids, every ride has positive durations and uses ERG only with a power target, and the must-have rides have their structure.
  - key: fvd3
    text: Given a ride id, when it is looked up, then built-in rides come first, then the athlete's own; an unknown id has nothing to ride.
  - key: hhtg
    text: Given the library list, when it is sorted, then a tap steps from A to Z to shortest to longest and back, ignoring case, equal lengths by name.
  - key: hk11
    text: Given a ride, when its strip is drawn, then it spans the full width, keeps short sprints visible and is coloured by zone.
  - key: gvp6
    text: Given the built-in 30/15 ride, when it is checked, then its 30-second efforts and its 15-second recoveries between them aim at a cadence of 90 to 100 rpm, its warm-up, the rest between the sets and its cool-down at 75 to 85 rpm, and its segment durations are those of before.
  - key: v96g
    text: Given the built-in 60-minute endurance ride and the sub-threshold 2 × 20 ride, when they are checked, then warm-up, recoveries and cool-down aim at 75 to 85 rpm, the endurance part at 85 to 90 rpm and the sub-threshold efforts at 85 to 95 rpm, and their segment durations are those of before.
packages:
  - { id: d2fa0dc1-1c81-4c50-90ba-ce0e9bdab847, version: n2:579a061a26fb802c, title: Planning rides }
verification-method: test
derives-from:
  - { id: dab0b9c6-e791-4c8f-85a3-1357dfce9091, version: n2:a8012b56690300eb, title: Pick rides from a library }
---

The app SHALL offer a short built-in library of valid rides, including a 30/15 interval ride and a 3 × 8 minute threshold ride in [ERG mode](reqseq:5e4b1682-43c9-4ba9-a1cd-eb53bdf5b7d5?version=n2:e81563ebdb7a492c), and SHALL look up the athlete's own rides after the built-in ones.
