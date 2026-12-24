---
id: 6588f211-19c4-4622-b1ee-eeb0f3a630b8
type: system-requirement
status: draft
title: Count a block's sessions per week
requirement-type: functional
acceptance-criteria:
  - key: k02f
    text: Given a week without a deload flag that is named Deload, when the block page counts its weeks, then that week is a deload week in the sessions and in the RPE difference per week.
  - key: wjn5
    text: Given a skipped strength session and a skipped ride, when the skipped sessions are listed, then they come oldest first, the strength session named by its first main lift or variation and the ride by its name.
  - key: pcjm
    text: Given weeks with two and four sessions and a deload week with one, when the sessions per week are counted, then the mean is three; given no week with a session, then there is no mean.
  - key: td4m
    text: "Given a week of the plan whose seven sessions span eleven days, or a block that starts on a Thursday with three sessions a week and its last session moved a day past its week, when the sessions per week are counted, then they are three and a half, and three."
packages:
  - { id: a7d70f5c-a953-4712-bee0-6b653ae97954, version: n2:b6fe06b2985767bc, title: Progress and statistics }
verification-method: test
derives-from:
  - { id: e0828526-d798-4bae-a589-f80a0ce9c03c, version: n2:ae3c695c2184605a, title: Review a finished block }
---

The app SHALL count, for a [Block](reqseq:f10d759e-858e-4945-8fae-66736cc5fcca?version=n2:5182dde5c15ea17e), its sessions per seven days and list its skipped sessions, with its deload weeks marked alike everywhere on the block page. Each [Week](reqseq:a222446d-6cd4-44eb-89bb-ee92905de4fc?version=n2:684b5e36c59a8413) SHALL count as the days from its first to its last session in whole weeks, at least one.
