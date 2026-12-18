---
id: 9ff67987-edb5-40fb-86f2-4eec0cffc904
type: system-requirement
status: draft
title: Tick before a segment changes
requirement-type: functional
acceptance-criteria:
  - key: vnqb
    text: Given a running ride in a 60-second segment followed by another segment, when the screen shows 3, 2 and 1 seconds left, then the app gives one tick at each of them and no tick at 4 seconds left or earlier.
  - key: wz43
    text: Given a running ride whose ticks at 3, 2 and 1 seconds left have played in a segment, when the screen updates again within those seconds, also after a pause and a resume there, then no tick plays a second time.
  - key: ccc9
    text: Given the last segment of a ride, or a segment shorter than 10 seconds, when its last 3 seconds run, then the app gives no tick.
  - key: xr2q
    text: Given a paused ride or a ride not started yet, when its segment shows 3, 2 or 1 seconds left, then the app gives no tick.
  - key: j5b7
    text: Given a screen update that comes late and finds 2 seconds left before the tick at 3 seconds played, when it runs, then the app gives only the tick at 2 seconds.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: b0fadfa4-52c5-4c19-abd6-9ee7504bb3c1, version: n2:cb120c1fbc1a71e5, title: Follow the ride without watching the screen }
---

During a running [ride](reqseq:a9e28cfd-5c74-41f7-a9bd-c85f5d989127?version=n2:48072c22be67f31d) the app SHALL give one light tick at each of 3, 2 and 1 seconds left in a [segment](reqseq:56ff8b16-2207-4291-8308-e93e920e0e33?version=n2:4eb0a9ef3b18941e) that lasts at least 10 seconds and is followed by another segment. It SHALL give each of these ticks at most once per segment.
