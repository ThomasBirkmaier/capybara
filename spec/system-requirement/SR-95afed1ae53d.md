---
id: 88c21fcf-096a-4b2e-8988-95afed1ae53d
type: system-requirement
status: draft
title: Remind of weeks not yet created
requirement-type: functional
acceptance-criteria:
  - key: vjm0
    text: Given a new six-week block with only week 1, when the block is shown, then the app reports five pending weeks, and none once they are created.
  - key: nvc2
    text: Given the athlete chose to keep only the planned weeks, when the block is shown again, then the app reports no pending weeks.
  - key: jrht
    text: Given the number of weeks was raised after creating them, when the block is shown, then only the missing weeks count as pending.
  - key: zwg2
    text: Given weeks added one by one, a one-week block, or a block without days in week 1, when the block is shown, then no week is pending.
packages:
  - { id: 8ea18451-37a4-4b72-9cd8-50993d38861d, version: n2:7644c38d21cd484a, title: Block planning }
verification-method: test
derives-from:
  - { id: f74701aa-b12b-45f1-ab0b-f06c284e8ae4, version: n2:c2f8ae3de9858db6, title: Get harder week by week }
---

The app SHALL tell the athlete how many planned weeks of a block are not yet created, until they are created or the athlete keeps only the weeks planned so far.
