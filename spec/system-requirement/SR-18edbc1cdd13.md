---
id: 2d858a26-e0ed-4ef4-bebd-18edbc1cdd13
type: system-requirement
status: draft
title: Find rides on the same route
requirement-type: functional
acceptance-criteria:
  - key: qscy
    text: Given two rides with positions, when their routes are compared, then each track is a position every 50 m along the way, and they are the same route when they start within 300 m, their distances differ by at most 10 % and every point of each track lies within 150 m of the other track.
  - key: fhm3
    text: Given a ride, when its route's rides are listed, then they are newest first and rides without a route stay out.
  - key: xvs7
    text: Given two rides on the same roads where one leaves them for a detour of 500 m, when their routes are compared, then they are the same route.
  - key: mh3k
    text: Given two rides that share start and distance but where one takes another road for more than 1 km in one piece, or leaves the other track for more than 2 % of its length in all, when their routes are compared, then they are not the same route.
  - key: m1gr
    text: Given a loop and the same loop ridden the other way round from the same start, when their routes are compared, then they are not the same route.
packages:
  - { id: c10e880e-6124-4784-8f28-7dfbd06511ec, version: n2:0e289f89d2fa21e4, title: Imported activities }
verification-method: test
derives-from:
  - { id: 5321b4a6-3e96-4175-b86d-57c5eae69ccd, version: n2:cfaa8585c9bd63ea, title: See imported rides like my own }
---

The app SHALL treat two rides as the same route when they start within 300 m of each other, their distances differ by at most 10 %, they go the same way round, and their tracks lie on each other, and SHALL list the other rides on it, newest first. A track lies on the other when at most 2 % of it, and never more than 1 km in one piece, is farther than 150 m from the other track.
