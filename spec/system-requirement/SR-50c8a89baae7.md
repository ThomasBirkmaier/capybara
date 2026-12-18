---
id: ca2b03f0-6a59-4d0a-880c-50c8a89baae7
type: system-requirement
status: draft
title: Confirm a logged set by touch
requirement-type: functional
acceptance-criteria:
  - key: tsv0
    text: Given an exercise with three open sets, when the athlete logs the first of them, then the app gives the cue for a saved set.
  - key: xph3
    text: Given an exercise with one open set left, when the athlete logs it and another exercise of the session is still open, then the app gives the cue for a finished exercise.
  - key: wfgj
    text: Given a session with one open set left, when the athlete logs it and the session finishes, then the app gives no set cue.
  - key: q5q3
    text: Given a logged set, when the athlete reopens it, or a log waits for the question about another running session, then the app gives no set cue.
packages:
  - { id: 517ffd01-1331-4312-b758-e159745dcf07, version: n2:fb0ec387d004d0c9, title: Strength session }
verification-method: test
derives-from:
  - { id: 093ecc37-273e-4948-8193-e34e68b90b7b, version: n2:1c5f705fb38669a9, title: Log every set quickly and correctly }
---

When the athlete logs an open [set](reqseq:f1dd015c-2421-4c2f-8ae4-b2e0768abc3b?version=n2:ca64c8fa8dd116e2), the app SHALL give a firm tap, or a success cue when that set was the last open set of its exercise. A set whose log finishes the session SHALL get no set cue. Reopening a set SHALL give no cue.
