---
id: 77612014-c878-4ce2-8222-9e316efaaef1
type: system-requirement
status: draft
title: Show Claude the hard sets per muscle and the systemic load per week
requirement-type: functional
acceptance-criteria:
  - key: nb3z
    text: Given a week with done and planned hard sets of a squat and a lat pulldown, when the weekly series is asked for, then the week lists quads and glutes 2, lower back and core 1, lats 1 and biceps 0.5 as done, lats 2 and biceps 1 as planned, and a systemic load of 1.77 done and 2.08 planned.
  - key: rm1j
    text: Given a done set without a logged RPE, an extra set beyond the plan, a skipped set, a set below RPE 7, a swapped slot and a day not completed, when the week is counted, then the first counts with its planned RPE and the extra one with the slot's last planned set, the skipped and the easy set count nothing, plan and sets of the swapped slot count for the exercise performed, and the day not completed adds no done sets.
  - key: qzq8
    text: Given the exercise table, when it is listed, then each exercise shows its systemic load, and given an export without the systemic load, when the weekly series is asked for, then a note asks to export again and the muscle table can be left out on request.
  - key: ncdp
    text: Given a block plan with a new exercise and an adjusted one, when it is validated, then its summary gives per week the planned hard sets per muscle and the planned systemic load, counted with the plan's own values for both.
  - key: jvw3
    text: Given a week built in the app and exported, with a set without a logged RPE, an extra set beyond a slot whose per-set plan covers only its first row, a skipped set and an easy set, when the weekly series is asked for, then its done and planned hard sets per muscle equal those of the app's statistics.
packages:
  - { id: d3441c6d-7b45-4873-95e4-c6ea1b75a48c, version: n2:795a0037be68f9a8, title: MCP server for Claude Desktop }
verification-method: test
derives-from:
  - { id: 07e3a6e2-9096-472a-8152-374b0b302659, version: n2:ce60e228b3cc5168, title: Let Claude read my data without reading whole files }
---

The MCP server SHALL list per training week the hard sets per muscle by their set credit and the systemic load, each done and planned, and the same for the weeks of a block plan it validates, SHALL show each exercise's systemic load in the exercise table, and SHALL say when the export doesn't carry the systemic load yet.
