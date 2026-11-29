---
id: 372adf96-df91-4db9-aa2e-b9ad6e4d8aa4
type: system-requirement
status: draft
title: Run through the segments by the ride's time
requirement-type: functional
acceptance-criteria:
  - key: b3s3
    text: Given a running ride, when time passes, then the segments follow by elapsed time; a skip ends the segment early, later ones shift, and undo lets it run on.
  - key: c5q9
    text: Given a ride that ends early or is corrected, when its result is made, then segment times come from the timeline, a cut segment and unreached ones are reported as skipped, and a correction keeps times unless the duration changes.
  - key: stcc
    text: Given a ride day, when it is finished, skipped or reopened, then only that ride changes, and the ride state answers only for its own day.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: fb457d8f-c698-40e7-9bd4-394cdbf741c6, version: n2:0580e7044a290855, title: Ride with my sensors and trainer }
---

The app SHALL run through a planned ride's [segments](reqseq:56ff8b16-2207-4291-8308-e93e920e0e33?version=n2:4eb0a9ef3b18941e) by the ridden time, SHALL let the athlete skip a segment and undo the skip, and SHALL report segments cut short or not reached when a ride ends early.
