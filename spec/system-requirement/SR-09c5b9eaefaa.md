---
id: b3d509e0-9a07-4144-a002-09c5b9eaefaa
type: system-requirement
status: draft
title: Show the cadence spread of the running segment
requirement-type: functional
acceptance-criteria:
  - key: tpy8
    text: Given a planned ride, when the spread is built, then it counts every recorded cadence above 0 rpm since the running segment started, one column per whole rpm.
  - key: x16f
    text: Given a cadence target, when the spread's range is chosen, then it runs from 10 rpm below the target to 10 rpm above it, and a cadence outside the range counts in the column at its edge.
  - key: rp3x
    text: Given no cadence target, when the spread's range is chosen, then it runs 15 rpm either side of 90 rpm until 60 seconds are counted since the segment started, or a free ride started, and from then on 15 rpm either side of the median of those first 60 counted seconds, rounded to 5 rpm.
  - key: n5gh
    text: Given a cadence target, when the share is given, then it is the whole percent of the counted seconds inside the target; without a target or without counted seconds there is no share.
  - key: tzm6
    text: Given a free ride, when the spread is built, then it counts the last 600 ridden seconds and measures the share against the cadence target set now.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: fb457d8f-c698-40e7-9bd4-394cdbf741c6, version: n2:0580e7044a290855, title: Ride with my sensors and trainer }
---

During a ride the cadence card SHALL show how often each cadence in whole rpm was ridden in the running segment, or in a free ride in the last 10 minutes, and SHALL give the share of those seconds inside the cadence target.
