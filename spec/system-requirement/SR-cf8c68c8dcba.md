---
id: a2c94ef0-2227-44c5-98ee-cf8c68c8dcba
type: system-requirement
status: draft
title: Show the coach notebook and what changed
requirement-type: functional
acceptance-criteria:
  - key: wy31
    text: Given entries, when they are shown, then open complaints come restrictions first, resolved ones newest first, decisions not yet in the plan first and then newest first in file order within a day, and the week lists all seven days from Monday.
  - key: hz6b
    text: Given the last look, when changes are marked, then what was edited after it is marked, journal entries included, a first look marks nothing, and seen means the newest stamp so a later edit always counts.
  - key: g3rs
    text: Given the notebook, when its card is shown, then the headline names the confirmed restrictions, counts the watched complaints, those whose recheck day has come and the changes, and a lapsed complaint counts nowhere.
  - key: h84m
    text: Given a decision whose inPlan is false, when the notebook is shown, then the decision is marked as not yet in the plan; a decision with inPlan true or without it carries no such mark.
  - key: gz79
    text: Given complaints, agreements and decisions on a given day, when the page lists them, then complaints from their recheck day on are listed with the current ones and marked, lapsed ones are listed with the resolved ones by the day they ended, and agreements and decisions past their end day come after the others.
  - key: p23n
    text: Given journal entries, when they are listed, then the newest day comes first and within a day the entry written last.
packages:
  - { id: fff5e56a-9fa2-4fe8-9ac2-3e5cbe2453d1, version: n2:265310a2ff97e24a, title: Athletes and coach notes }
verification-method: test
derives-from:
  - { id: 9ee12d15-be63-4c19-8cf0-b7d7cf1e81a0, version: n2:2f2b061b4a57f600, title: Read what Claude keeps in mind about me }
---

The app SHALL show open complaints with restrictions first, decisions not yet in the plan first and marked as such, resolved complaints and the other decisions newest first, the journal newest first, the week from Monday, a headline naming the restrictions, and SHALL mark what changed since the athlete last looked. It SHALL mark complaints whose recheck day has come, SHALL list lapsed complaints with the resolved ones, and SHALL list agreements and decisions past their end day after the others.
