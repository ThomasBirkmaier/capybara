---
id: 3974302f-a74c-4db4-8763-d9b5a9d6ea7f
type: system-requirement
status: draft
title: Hand imported activities to Claude
requirement-type: functional
acceptance-criteria:
  - key: s6m5
    text: Given activities, when they are exported, then the history has every one, the context the last eight weeks, without activities the tables are left out, a coached athlete never gets them, and an older file still reads.
  - key: k41f
    text: Given Claude asks for activities, when the answer is put together, then the context's window wins, older ones come from the history oldest first, range, sport and totals apply, and a missing history or no activities is said.
packages:
  - { id: c10e880e-6124-4784-8f28-7dfbd06511ec, version: n2:0e289f89d2fa21e4, title: Imported activities }
verification-method: test
derives-from:
  - { id: 5321b4a6-3e96-4175-b86d-57c5eae69ccd, version: n2:cfaa8585c9bd63ea, title: See imported rides like my own }
---

The export SHALL list the last eight weeks of activities in the context and every activity in the history, never for a coached athlete, and Claude SHALL be able to ask for them by range and sport.
