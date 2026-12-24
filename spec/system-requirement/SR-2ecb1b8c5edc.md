---
id: b27d16e4-e2af-4126-80b5-2ecb1b8c5edc
type: system-requirement
status: draft
title: Read stored tables only once
requirement-type: functional
acceptance-criteria:
  - key: rg88
    text: Given a cached value, when a new key is read, then it is decoded and stored; a matching key returns the memo.
  - key: vc72
    text: Given the 1RM tables of a snapshot and a block, when they are read again and again, then each decodes once, a write and an outside change show on the next read, and nil and empty read the same.
  - key: hgwq
    text: Given set plans, power profile, its history, form changes, muscle shares and ride samples, when they are read again and again, then each decodes once and follows a write.
  - key: c5fz
    text: Given a ride's recording, when the load, the training time, the power curve or the export reads it, then the recording is not kept decoded afterwards, and one that a screen already holds is not decoded again.
packages:
  - { id: a31e6b73-6b69-4412-b906-9de4ce5d8430, version: n2:44bc9a6906409a84, title: Backup and stored data }
verification-method: test
derives-from:
  - { id: 8878cf81-4fb6-4710-a94c-c96fe8dbbb58, version: n2:966db468d4c3092f, title: Keep my data through every update }
---

The app SHALL decode each stored table, such as 1RMs, set plans, the power profile and ride samples, only once per object, and SHALL show a write or a change of the stored data on the next read.
