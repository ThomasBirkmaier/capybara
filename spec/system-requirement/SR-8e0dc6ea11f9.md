---
id: 85843f49-9a0e-4a77-84d5-8e0dc6ea11f9
type: system-requirement
status: draft
title: Keep ride figures right at the edges
requirement-type: functional
acceptance-criteria:
  - key: yr4p
    text: Given live readings and samples, when they are recorded, then values no sensor can mean are ignored, samples stop at the longest ride and ignore seconds before the start, an unknown or cut-off recording is not read, two points on one second merge field by field, and the trainer's speed counts late in a ride too.
  - key: yyp5
    text: Given gaps, spans and figures, when they are worked out, then a gap is filled up to the longest allowed length, a whole span never ends before it starts, a ride's figures leave out zeros, and cached bests and normalized power match the activity page.
  - key: yqk1
    text: Given balance and zones, when they are read, then exactly 100 % is a value and above it none, the note names the interval furthest from 50 %, power has six zones and heart rate five.
  - key: b47s
    text: Given the library and the profile, when they are read, then every built-in ride starts with a warm-up and ends with a cool-down, a template's main reference is the one with the most work seconds, and an empty or unchanged profile adds no history.
  - key: q7q8
    text: Given a skip and a gzip file, when they are handled, then a skip counts from just over a second into the segment, a double tap within it does not, and a gzip file with an extra header field and a name unpacks.
packages:
  - { id: f80ac9d5-a995-4b65-ab62-ef74182d4ad8, version: n2:ffd37a8608bf5a89, title: Calculation rules }
verification-method: test
derives-from:
  - { id: e5a29f7a-5abf-456d-a888-c8ddf91853f9, version: n2:5a081360147c9169, title: Get numbers I can trust }
---

Ride figures SHALL stay right at the edges - nonsense sensor values ignored, gaps filled only up to their limit, zero values left out, balance at exactly 100 %, and cached bests equal to the activity page.
