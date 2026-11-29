---
id: 2d858a26-e0ed-4ef4-bebd-18edbc1cdd13
type: system-requirement
status: draft
title: Find rides on the same route
requirement-type: functional
acceptance-criteria:
  - key: qscy
    text: Given rides with positions, when routes are compared, then the key is the first position and the one at half the distance, and same start, similar distance and halfway point make the same route.
  - key: fhm3
    text: Given a ride, when its route's rides are listed, then they are newest first and rides without a route stay out.
packages:
  - { id: c10e880e-6124-4784-8f28-7dfbd06511ec, version: n2:0e289f89d2fa21e4, title: Imported activities }
verification-method: test
derives-from:
  - { id: 5321b4a6-3e96-4175-b86d-57c5eae69ccd, version: n2:cfaa8585c9bd63ea, title: See imported rides like my own }
---

The app SHALL treat rides with the same start, a similar distance and the same halfway point as the same route, and SHALL list the other rides on it, newest first.
