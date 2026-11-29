---
id: 779c1476-48e0-47c5-9338-b6a994bfc6e0
type: system-requirement
status: draft
title: Analyse an imported ride
requirement-type: functional
acceptance-criteria:
  - key: zb48
    text: Given a file with or without summary or samples, when it is analysed, then the file's summary wins, the series fills the rest with zones from the profile, its maxima are kept, and without samples only the summary stays.
  - key: whs8
    text: Given a series, when it is drawn, then short gaps carry the earlier value and long ones stay empty, climbing ignores noise, curves keep to the point budget without pauses, and the nearest point is found on time or distance.
  - key: ggkz
    text: Given a route, when its map is drawn, then the line is thinned but keeps its end, finds the position for a second, and distances are measured on the globe.
  - key: yp1q
    text: Given an imported ride, when it is evaluated, then its series is decoded once and its bests and route found, with a note for a best so far or a best since a ride long ago.
packages:
  - { id: c10e880e-6124-4784-8f28-7dfbd06511ec, version: n2:0e289f89d2fa21e4, title: Imported activities }
verification-method: test
derives-from:
  - { id: 5321b4a6-3e96-4175-b86d-57c5eae69ccd, version: n2:cfaa8585c9bd63ea, title: See imported rides like my own }
---

The app SHALL show an imported ride's summary from its file, completed from its series, with filled short gaps, climbing without altimeter noise, curves and a thinned map line, and its bests compared with earlier rides.
