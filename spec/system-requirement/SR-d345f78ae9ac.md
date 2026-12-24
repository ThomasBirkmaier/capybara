---
id: b9ea103d-4837-4c43-8631-d345f78ae9ac
type: system-requirement
status: draft
title: Freeze a block's 1RMs at its start
requirement-type: functional
acceptance-criteria:
  - key: j7q1
    text: Given 1RMs recorded before the start date, when the block is created, then they are frozen into it.
  - key: cps2
    text: Given a block with a session or ride logged, when a later 1RM is recorded, then the block keeps planning with its frozen value; a lift not frozen falls back to the dated 1RM.
  - key: bggt
    text: Given no 1RM was recorded, when a block is created, then it freezes nothing and reads the dated 1RM.
  - key: r5n7
    text: Given a block with nothing logged yet, when a 1RM is recorded or deleted, then a frozen value that matched the dated 1RM on its start takes the new one; a value that differed, such as one from a plan by Claude, stays.
packages:
  - { id: f336ac43-7dd1-4ca1-be56-972fcae88161, version: n2:bb7b103d859c0928, title: 1RM and learning the athlete }
verification-method: test
derives-from:
  - { id: c321b37c-ccb1-4fec-bd28-8d6acd199c38, version: n2:b347f4332bc1d07f, title: Keep a running block's weights stable }
---

When a block is created, the app SHALL freeze the 1RMs of its main lifts valid at its start date, SHALL let a frozen value that matched them follow a 1RM recorded or deleted before anything of the block is logged, and the block SHALL plan with them even when a later 1RM is recorded.
