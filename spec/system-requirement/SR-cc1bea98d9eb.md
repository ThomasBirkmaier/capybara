---
id: 14a5c1b5-e221-4748-a5df-cc1bea98d9eb
type: system-requirement
status: draft
title: Count how much of the plan was done
requirement-type: functional
acceptance-criteria:
  - key: q7sr
    text: Given trained and skipped days, when completion is counted, then it is done planned sets divided by planned sets, open days are left out, a skipped day adds only to the planned sets, and with nothing planned there is no share.
  - key: gk72
    text: Given an exercise added in the gym or more sets than planned, when completion is counted, then the added exercise counts once as an extra exercise and the added sets as extra sets.
  - key: wqbc
    text: Given a substituted or a skipped exercise, when completion is counted, then the substitute stays in the count and the skipped exercise's sets stay planned.
packages:
  - { id: a7d70f5c-a953-4712-bee0-6b653ae97954, version: n2:b6fe06b2985767bc, title: Progress and statistics }
verification-method: test
derives-from:
  - { id: 3a19331c-9f79-4d70-a988-a33f860b1471, version: n2:c2138a4e6d1e3c3f, title: Compare what I did with what was planned }
---

The app SHALL count the share of planned [sets](reqseq:f1dd015c-2421-4c2f-8ae4-b2e0768abc3b?version=n2:ca64c8fa8dd116e2) done over trained and skipped days, SHALL count a skipped day's plan as not done, and SHALL show sets and exercises added in the gym as extra work.
