---
id: 4442e1ef-f408-41e6-818f-e59fed3c25b4
type: system-requirement
status: draft
title: Show the running interval on the Lock Screen
rationale: "Thomas decided against the heart rate on the Lock Screen: whoever holds the locked phone would read it."
requirement-type: functional
acceptance-criteria:
  - key: hqnb
    text: Given a running ride of four intervals, 30 seconds into the second one of 5 minutes with 200 W planned and 195 W measured, when the app builds the Live Activity, then it shows that interval by name as 2 of 4, ending in 4:30, with 200 W target and 195 W.
  - key: tbn0
    text: Given the same ride paused, when the app builds the Live Activity, then it shows 4:30 left without counting down.
  - key: hbd1
    text: Given a free ride at 180 W in ERG, running for 10 minutes, when the app builds the Live Activity, then it shows no interval, the ride time counting up from 10:00 and 180 W as target.
  - key: dzk9
    text: Given a ride whose every interval has ended, when the app builds the Live Activity, then it shows the plan as done.
  - key: jpyw
    text: Given a ride with a heart-rate strap, when the app builds the Live Activity, then its data holds no heart rate.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: b0fadfa4-52c5-4c19-abd6-9ee7504bb3c1, version: n2:cb120c1fbc1a71e5, title: Follow the ride without watching the screen }
---

While a ride screen holds the ride's devices, the app SHALL show the ride as a Live Activity on the Lock Screen and in the Dynamic Island. It SHALL show the running interval's name, its number and the number of intervals, the time left in it, its target watts and the measured power. On a free ride it SHALL show the ride's time and the watts set. It SHALL not show the heart rate there.
