---
id: 02fc0af2-b077-45e0-8333-be7f5be73f5b
type: system-requirement
status: draft
title: Replace a block that has not begun
requirement-type: functional
acceptance-criteria:
  - key: txrk
    text: Given an unstarted block, when a plan replaces it, then it keeps its id, state and calendar entries, and the same plan again shows no differences.
  - key: yx7g
    text: Given a block with a running session or a skipped day, when a plan would replace it, then that is refused.
packages:
  - { id: 124d743d-08f1-4de8-8ae2-92903f572f37, version: n2:48780ed73aa8a13c, title: Claude exchange - block plans }
verification-method: test
derives-from:
  - { id: 6def439a-77d8-4ade-af4e-665318b3a18d, version: n2:fd6d160791e68494, title: Swap a planned block for a better plan }
---

The app SHALL let a plan replace a block that has not begun in place, keeping its identity, state and calendar entries, and SHALL refuse to replace a block with a running session or a skipped day.
