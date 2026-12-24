---
id: 09563aaa-527d-4615-97e8-0100bd4fafa3
type: system-requirement
status: draft
title: Write each done set into the strength workout
requirement-type: functional
acceptance-criteria:
  - key: d4cx
    text: Given done sets, when they are written, then they follow check-off order with rest in between, reps times 3 seconds is the working time and never reaches back past the previous set, and the file is valid with one set message per set.
  - key: px90
    text: Given loads, when the weight is written, then it is kg when loaded, the added weight for bodyweight + weight, and none for bodyweight or +0; a hold carries its time and no reps even when reps were logged.
  - key: xxym
    text: Given skipped and swapped work, when it is written, then skipped or unlogged sets are left out, the done sets of an exercise skipped after them are written, and a swapped exercise is written as the one trained.
  - key: jzt3
    text: Given the catalog, when exercises are mapped, then every entry has a FIT family, the main lifts their own, an own or unknown exercise is unknown but keeps reps and weight, and the numbers are the FIT profile's.
packages:
  - { id: 205e52cb-92cf-45b9-bbce-363e37035c2f, version: n2:4bbc873b298ab616, title: Strength days for Strava }
verification-method: test
derives-from:
  - { id: 06d2ceda-b0ed-4240-a984-c0b408e82f87, version: n2:d356253775691d76, title: Show my strength days on Strava }
---

The FIT workout SHALL hold each done set in the order it was checked off, with rest between sets, its reps and weight in kg (only the added weight for bodyweight + weight), holds by their time, and each exercise under its FIT exercise family.
