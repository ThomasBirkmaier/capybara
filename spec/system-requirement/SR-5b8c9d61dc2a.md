---
id: 8b73f137-4ce7-4ff8-af10-5b8c9d61dc2a
type: system-requirement
status: draft
title: Show calm live values against the target
requirement-type: functional
acceptance-criteria:
  - key: pj37
    text: Given a target band, when its scale is drawn, then a reversed pair is put in order, the band is padded and centred, a narrow band is widened, the scale never goes below zero, and a value outside pins to the edge.
  - key: p0pc
    text: Given readings, when the state is shown, then without readings there is no signal, the first and the first after a loss show at once, a short excursion does not change the state, a longer one does, and a sensor silent past the timeout shows no signal.
  - key: gb4h
    text: Given power and heart rate, when they are shown, then power is the mean over three seconds of every reading, heart rate is not smoothed, and the heart-rate frame follows the power target's zone.
  - key: mwg7
    text: Given the live graph, when it is drawn, then its line is a three-point mean that keeps its gaps.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: fb457d8f-c698-40e7-9bd4-394cdbf741c6, version: n2:0580e7044a290855, title: Ride with my sensors and trainer }
---

During a ride the app SHALL show power as a 3-second mean against the segment's target corridor, heart rate unsmoothed, and SHALL change the in-target state only after a short delay, showing "no signal" for a silent sensor.
