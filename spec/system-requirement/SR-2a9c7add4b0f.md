---
id: 66227d60-1617-42d8-b6b7-2a9c7add4b0f
type: system-requirement
status: draft
title: Add, swap and remove rides in a block
requirement-type: functional
acceptance-criteria:
  - key: q055
    text: Given a week, when its dates are worked out, then they run seven days from its first day.
  - key: tft6
    text: Given a library ride, when it is added on a strength day's date, then a ride day follows that strength day; swapping changes the ride and keeps the day's own percentage; removing deletes it.
  - key: b55r
    text: Given a started or ridden ride, when it is to be swapped or removed, then that is not allowed.
  - key: kmj6
    text: Given a planned library ride, when its own percentage is set, then it is limited to −20 to +10 %, 0 means none, and the watts worked out for it follow it; a started or ridden ride keeps its percentage.
  - key: s1mm
    text: Given a ride copied into a new week, when it is a library ride, then the copy keeps its library reference and percentage, not the watts the ride was resolved to.
  - key: q09g
    text: Given a block, when its weeks are shown, then adding a ride from the library is offered while the block is a draft or waits for its first day, and not once it runs or is closed.
packages:
  - { id: d2fa0dc1-1c81-4c50-90ba-ce0e9bdab847, version: n2:579a061a26fb802c, title: Planning rides }
verification-method: test
derives-from:
  - { id: 403de636-cc0d-4f35-87a6-222f5e208d38, version: n2:01cdbe8cacbc54e1, title: Plan rides next to strength training }
---

The app SHALL let the athlete add a ride from the library to a week of a block that is not running yet, and swap or remove a planned ride. A planned library ride keeps its own percentage from the plan, and the block's page offers no control to change it; the athlete adjusts a ride on its own page with the day's form. The app SHALL offer no percentage that scales all rides of a week.
