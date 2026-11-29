---
id: e4459bdf-0b4c-4755-a9dc-f8b51fb0da5c
type: system-requirement
status: draft
title: Show whether the export worked
requirement-type: functional
acceptance-criteria:
  - key: tcsp
    text: Given exports, when they finish, then a success records time and size, a failure its message, and a failure before a write shows unless one is running.
  - key: x4gn
    text: Given a write that times out, when time passes, then a new write may start, a late success counts only while it is the latest, and a timeout after the write ended changes nothing.
packages:
  - { id: 4ca9eacb-7fa8-4088-917b-0b7512b2baa7, version: n2:2d935f91a2a82b07, title: Claude exchange - export }
verification-method: test
derives-from:
  - { id: fc4cfa64-ba95-40e8-a153-ebcfa7d5e0fe, version: n2:43a081ebc2914cff, title: Let Claude see my training }
---

The app SHALL show when the last export was written and how large it was, or why it failed, and SHALL not let a write that hangs block a new one.
