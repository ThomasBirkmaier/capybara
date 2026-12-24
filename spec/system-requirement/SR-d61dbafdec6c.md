---
id: 7fd7b931-6acb-4f41-a3be-d61dbafdec6c
type: system-requirement
status: draft
title: Add one more week
requirement-type: functional
acceptance-criteria:
  - key: hndh
    text: Given a block, when a week is added, then it is a progressed copy of the latest week, scheduled on the block's weekdays.
  - key: pqpf
    text: Given the last week is a deload, when a week is added, then it continues from the last ordinary week, is dated after the deload and is named with its week number.
  - key: mghj
    text: Given a block without any week, when a week is added, then nothing is created.
  - key: qdpt
    text: Given week names ending with a number, when a week is added, then the number counts up by one.
  - key: q0y3
    text: Given two weeks, when the weeks between them are counted, then they are counted from first day to first day and never come out negative.
  - key: tygx
    text: Given the last session of the latest week was trained on the Monday after it, when a week is added, then the new week starts on the block's first weekday after the latest week's planned sessions.
  - key: vpzv
    text: Given an exercise added in the gym to the latest week without planned sets, and an exercise with a note, when a week is added, then the new week has no such exercise and keeps the note.
packages:
  - { id: 8ea18451-37a4-4b72-9cd8-50993d38861d, version: n2:7644c38d21cd484a, title: Block planning }
verification-method: test
derives-from:
  - { id: f74701aa-b12b-45f1-ab0b-f06c284e8ae4, version: n2:c2f8ae3de9858db6, title: Get harder week by week }
---

The app SHALL let the athlete add one more week to a block, dated a week after the last one and one progression step harder than the last ordinary week.
