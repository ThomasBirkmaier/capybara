---
id: c16945d6-25e0-49eb-a7dd-d4fadddc03c4
type: system-requirement
status: draft
title: Change a ride's RPE only on purpose
requirement-type: functional
acceptance-criteria:
  - key: f73t
    text: Given a finished ride's page, when it opens, then the RPE scale is greyed out and a tap on one of its values leaves the RPE as it was.
  - key: z1qq
    text: Given "Edit RPE" chosen in the ride's menu, when the athlete taps a value and then "Done", then the RPE takes that value and the scale is greyed out again.
verification-method: test
derives-from:
  - { id: d509876a-4d8a-4ef0-8107-569ed5b37286, version: n2:ef8a9fdc4e52b1ec, title: Understand how a ride went }
packages:
  - { id: 55562e9f-240c-4413-9116-884509fc357f, version: n2:352b0960cc093d52, title: Reviewing rides }
---

On the page of a finished ride the app SHALL show the [RPE](reqseq:51da4d8a-6beb-445c-b560-0a3f3630a72e?version=n2:6355db8d7900b675) locked and SHALL let the athlete change it only after choosing "Edit RPE" in the ride's menu. The RPE asked for when the ride is finished stays as it is.
