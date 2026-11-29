---
id: 1d7794ce-bfb9-43d0-bc95-f7efa48b56b4
type: system-requirement
status: draft
title: Show a day's key figures in the PDF
requirement-type: functional
acceptance-criteria:
  - key: vrf0
    text: Given a completion, when it is shown, then it is a whole percent rounded at the boundary, or a dash without one.
  - key: z5bj
    text: Given extra work, when it is shown, then both counts are plus badges, zero shows as zero.
  - key: xcxs
    text: Given compared sets, when reps and RPE are shown, then full sets show out of compared sets, RPE in signed points, and nothing compared shows dashes.
packages:
  - { id: a43ef683-3f50-445f-a1e5-296ff065f883, version: n2:f1b43f9126803de4, title: PDF export }
verification-method: test
derives-from:
  - { id: 67315901-e1aa-40d7-9da5-b57a60bc7742, version: n2:68292c949007f68c, title: Have my block on paper }
---

The PDF SHALL show for each trained day its plan completion in whole percent, the extra exercises and sets, the full-reps sets out of those compared and the RPE difference in signed points, with dashes when nothing was compared.
