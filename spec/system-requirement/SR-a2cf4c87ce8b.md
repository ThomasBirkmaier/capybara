---
id: 503f1832-5777-43d1-a0cb-a2cf4c87ce8b
type: system-requirement
status: draft
title: Keep the 1RM history by date
requirement-type: functional
acceptance-criteria:
  - key: md4q
    text: Given a value recorded for today, when another is recorded today, then it replaces it; recorded for a past date, a new dated value is kept.
  - key: x47r
    text: Given a value recorded for a past date, when later dates held the copied old value, then they take the new one, up to the next real change; a value before all others leaves later values alone.
  - key: b9bk
    text: Given a change of the 1RM, when it is removed, then the value before it applies again, and removing the earliest value removes the 1RM.
  - key: zr4n
    text: Given a value, when it is recorded, then it is entered unless said otherwise, its source follows it forward and back on removal, and an old value without a source reads as entered.
  - key: npp3
    text: Given an exercise's 1RM is removed, when the history is read, then its value and source are gone and every other exercise keeps its own.
  - key: dx22
    text: Given dated values, when the value of a date or of a moment is looked up, then it is the latest value on or before it, also at any hour; before every value, the earliest one.
packages:
  - { id: f336ac43-7dd1-4ca1-be56-972fcae88161, version: n2:bb7b103d859c0928, title: 1RM and learning the athlete }
verification-method: test
derives-from:
  - { id: d06e3007-6fdd-435a-a456-8b6f59ca77de, version: n2:d81632f87837b148, title: Keep my 1RM up to date without max tests }
---

The app SHALL keep each 1RM with the date from which it holds and where it came from (entered, tested or estimated), so that every training day reads the 1RM valid on its date.
