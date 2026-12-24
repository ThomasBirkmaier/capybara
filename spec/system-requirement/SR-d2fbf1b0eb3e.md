---
id: 20fbe36d-44c9-48f8-84ce-d2fbf1b0eb3e
type: system-requirement
status: draft
title: Show where each lift and the bike stand against the focus
requirement-type: functional
acceptance-criteria:
  - key: p5qn
    text: Given a lift's estimates, when its standing is shown, then now is its running estimate, the best of six weeks and the highest state are shown, and an estimate without recent sessions is marked as not recent.
  - key: f940
    text: Given the values shown, when the bars are drawn, then the scale covers every value and a limited lift's entry never falls below its floor.
  - key: vgwt
    text: Given rides, when the bike's standing is shown, then it uses the 20-minute bests, the FTP estimate once heart rate places it, and the weekly targets over twelve weeks.
  - key: xgbd
    text: Given the focus, when it is exported for Claude, then every lift and its standing go along, and the bike is left out without rides or focus.
packages:
  - { id: 6d1ba678-d34d-4383-9dae-44381b789a11, version: n2:7aadbb60d2b4db81, title: "Today, training load and focus" }
verification-method: test
derives-from:
  - { id: 470d9fd5-9299-4d06-80d9-20d8c982dca7, version: n2:9c471f34e90cd1c6, title: See my progress against my focus }
---

In Progress the app SHALL show for each main lift its current estimate, the best of the last six weeks and its best ever, and for the bike its FTP estimate and 20-minute bests. Behind the card's info button it SHALL show in how many of the last twelve weeks each weekly target was met.
