---
id: a2c94ef0-2227-44c5-98ee-cf8c68c8dcba
type: system-requirement
status: draft
title: Show the coach notebook and what changed
requirement-type: functional
acceptance-criteria:
  - key: wy31
    text: Given entries, when they are shown, then open complaints come restrictions first, resolved ones newest first, decisions newest first in file order within a day, and the week lists all seven days from Monday.
  - key: hz6b
    text: Given the last look, when changes are marked, then what was edited after it is marked, a first look marks nothing, and seen means the newest stamp so a later edit always counts.
  - key: g3rs
    text: Given the notebook, when its card is shown, then the headline names the restrictions and counts the rest.
packages:
  - { id: fff5e56a-9fa2-4fe8-9ac2-3e5cbe2453d1, version: n2:265310a2ff97e24a, title: Athletes and coach notes }
verification-method: test
derives-from:
  - { id: 9ee12d15-be63-4c19-8cf0-b7d7cf1e81a0, version: n2:2f2b061b4a57f600, title: Read what Claude keeps in mind about me }
---

The app SHALL show open complaints with restrictions first, resolved ones and decisions newest first, the week from Monday, a headline naming the restrictions, and SHALL mark what changed since the athlete last looked.
