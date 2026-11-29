---
id: 7761b18c-1690-48fb-9092-d6f8daeb09b9
type: system-requirement
status: draft
title: Show whether the reps and RPE matched the plan
requirement-type: functional
acceptance-criteria:
  - key: yn8j
    text: Given compared sets, when full reps are counted, then each set counts once if it reached its planned reps; AMRAP sets are left out, and a hold with a stale AMRAP mark is not.
  - key: k065
    text: Given sets with and without a logged RPE, when the RPE difference is shown, then it is the plain mean in RPE points over sets with both RPEs, and none without such a set.
  - key: vgf2
    text: Given several days, when the differences are shown per main lift and per day, then the lifts are pooled over days by name, and days are ordered by week then date, with open days left out.
packages:
  - { id: a7d70f5c-a953-4712-bee0-6b653ae97954, version: n2:b6fe06b2985767bc, title: Progress and statistics }
verification-method: test
derives-from:
  - { id: 3a19331c-9f79-4d70-a988-a33f860b1471, version: n2:c2138a4e6d1e3c3f, title: Compare what I did with what was planned }
---

The app SHALL show the share of sets that reached their planned reps and the mean difference between logged and planned [RPE](reqseq:51da4d8a-6beb-445c-b560-0a3f3630a72e?version=n2:6355db8d7900b675), per set and per main lift, leaving out [AMRAP](reqseq:44428fe1-8747-4728-9e85-a0ede1b95e31?version=n2:29a68c233c643116) sets from the reps count.
