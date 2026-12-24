---
id: 24559580-76c7-4069-bf2c-9cdbfc5bbb90
type: system-requirement
status: draft
title: Create the later weeks from week 1
requirement-type: functional
acceptance-criteria:
  - key: wccw
    text: Given week 1 holds no exercise and no ride, when the athlete wants to create the weeks, then the app does not offer it.
  - key: hkd9
    text: Given week 1 holds only a ride, when the weeks are created, then every later week gets that ride.
  - key: s5s7
    text: Given a block of six weeks with a progression, when the weeks are created, then weeks 2 to 6 exist and each is one progression step further than the week before.
  - key: hs74
    text: Given the weeks were already created, when they are created again, then untrained weeks are made anew and every week from the first to the last trained one stays as it is, with its logged sets.
  - key: v92z
    text: "Given week 1 planned for three weeks and a week added by hand after it, when the plan asks which weeks wait to be created, then none does: the added week is one week, and week 1's own count is not rolled out behind it."
  - key: pzfd
    text: Given week 1 ends exactly seven days before week 2 starts, when the weeks are created, then no two weeks share a date.
  - key: jst5
    text: Given a ride the athlete started freely from the Ride tab, when weeks are created, then that ride is not copied into the new weeks.
  - key: v1cn
    text: Given week 1's last session trained on the Monday after it, when the later weeks of a four-week block are created, then they are planned on the block's weekdays one week apart from where week 1's sessions were planned, and the block lasts four weeks.
packages:
  - { id: 8ea18451-37a4-4b72-9cd8-50993d38861d, version: n2:7644c38d21cd484a, title: Block planning }
verification-method: test
derives-from:
  - { id: f74701aa-b12b-45f1-ab0b-f06c284e8ae4, version: n2:c2f8ae3de9858db6, title: Get harder week by week }
---

The app SHALL create the remaining weeks of a block from week 1, each later ordinary week one [Progression](reqseq:dcdcdab7-0ec7-4dc3-82ce-98e394414da4?version=n2:d2d6c8da4c287b4a) step harder than the week before.
