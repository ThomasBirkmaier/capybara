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
    text: Given power, cadence and heart rate, when they are shown, then power is the mean over the last five seconds of every reading and cadence and heart rate the mean over the last three seconds.
  - key: mwg7
    text: Given the live graph, when it is drawn, then its line is a five-point mean that keeps its gaps.
  - key: z9fg
    text: Given a power target planned as one value, when it is shown, then it becomes a band of ±5 % around that value, at least ±5 W, the in-target state uses that band, and a target planned as a range stays as planned.
  - key: s68k
    text: Given heart-rate zones, when the heart rate is shown, then its scale runs from 85 % of zone 2's lower bound to 110 % of the top zone's lower bound in every segment, and widens to include a planned heart-rate target.
  - key: g0mk
    text: Given heart-rate zones from the LTHR, when the heart rate is shown without a heart-rate target, then its share is given in percent of the LTHR; with zones from the maximum heart rate, in percent of the maximum; without either, no share is shown.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: fb457d8f-c698-40e7-9bd4-394cdbf741c6, version: n2:0580e7044a290855, title: Ride with my sensors and trainer }
---

During a ride the app SHALL show power as a 5-second mean against the segment's target corridor, widening a power target planned as one value to a band of ±5 % (at least ±5 W), SHALL show heart rate on a scale fixed by the athlete's heart-rate zones with its share of the heart rate those zones come from, and SHALL change the in-target state only after a short delay, showing "no signal" for a silent sensor.
