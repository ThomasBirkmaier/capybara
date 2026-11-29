---
id: 56577a1f-bf36-4cde-903c-ecbe3a7c1fe6
type: system-requirement
status: draft
title: Turn reps and RPE into a share of the 1RM
requirement-type: functional
acceptance-criteria:
  - key: vdpf
    text: Given reps and RPE, when the share is looked up, then 1 at RPE 10 is 100 %, 5 at RPE 8 about 81 %, half steps interpolate, RPE is limited to 6 to 10, reps to the table's end, and no reps give 0.
packages:
  - { id: f80ac9d5-a995-4b65-ab62-ef74182d4ad8, version: n2:ffd37a8608bf5a89, title: Calculation rules }
verification-method: test
derives-from:
  - { id: e5a29f7a-5abf-456d-a888-c8ddf91853f9, version: n2:5a081360147c9169, title: Get numbers I can trust }
---

The app SHALL turn reps and [RPE](reqseq:51da4d8a-6beb-445c-b560-0a3f3630a72e?version=n2:6355db8d7900b675) into a share of the [1RM](reqseq:be102aad-8f56-4af8-b9b4-bd3855fe79e2?version=n2:0760fd9f9262399d) by its RPE table, where 1 rep at RPE 10 is 100 % and 5 reps at RPE 8 about 81 %, interpolating half steps and limiting RPE to 6 to 10.
