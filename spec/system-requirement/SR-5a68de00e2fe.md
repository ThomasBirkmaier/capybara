---
id: f41bb027-1b91-48b7-b5ae-5a68de00e2fe
type: system-requirement
status: draft
title: Show Claude a planned session's start time
requirement-type: functional
acceptance-criteria:
  - key: gfcd
    text: Given a planned session with the start time 18:30, when the export is written, then its day names the start time 18:30.
  - key: q7hb
    text: Given a planned session without a start time, when the export is written, then its day names no start time and keeps the checksum it had before start times existed.
  - key: t9yx
    text: Given a session with a start time that was trained, skipped, started or has a logged set, when the export is written, then its day names no start time.
  - key: bc8b
    text: Given an exported planned session with the start time 18:30, when the MCP server shows its week, then the day names the start time 18:30.
packages:
  - { id: 4ca9eacb-7fa8-4088-917b-0b7512b2baa7, version: n2:2d935f91a2a82b07, title: Claude exchange - export }
verification-method: test
derives-from:
  - { id: fc4cfa64-ba95-40e8-a153-ebcfa7d5e0fe, version: n2:43a081ebc2914cff, title: Let Claude see my training }
---

The export for Claude and the MCP server SHALL name the start time of each planned session that has one, as a time of day, and SHALL name none for a session that was trained, skipped, started or has a logged set.
