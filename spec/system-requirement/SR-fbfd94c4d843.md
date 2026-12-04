---
id: d0aaac79-8705-4cd2-b464-fbfd94c4d843
type: system-requirement
status: draft
title: Rate each exercise's systemic load
requirement-type: functional
acceptance-criteria:
  - key: qx43
    text: Given the catalog, when the systemic load of named exercises is read, then Squat and Front Squat are 1.0, Deadlift 0.95, Good Morning 0.8, Barbell Row and Overhead Press 0.7, Bench Press, Hip Thrust and Hack Squat 0.6, Leg Press and Pull-Up 0.45, Barbell Curl 0.15, and Lateral Raise and Leg Curl 0.05.
  - key: s5cw
    text: Given the rubric table, when it is compared with the catalog, then every lifting entry has a row, each row's score is the sum of its four marks, its value is the one the score maps to, and the catalog resolves the same value.
  - key: j87z
    text: Given a lifting exercise without a value of its own and without a base that has one, when its systemic load is chosen, then a main lift gets 0.9, a variation 0.85 and an accessory 0.2.
packages:
  - { id: 017bb126-7161-41a3-b232-460ec5346145, version: n2:148d2f441a512987, title: Exercise catalog }
verification-method: test
derives-from:
  - { id: 0e1e76c6-0d17-4ea1-a804-88e6f727c734, version: n2:2c67e37fa4713ee6, title: See the strain of all my training together }
---

The app SHALL give every lifting exercise of the catalog a systemic load per hard set between 0.05 and 1.0 from a rubric of moved muscle mass, absolute load, axial loading and stabilisation, SHALL let a variation without its own value take its base's, and SHALL use 0.9 for a main lift, 0.85 for a variation and 0.2 for an accessory that has none.
