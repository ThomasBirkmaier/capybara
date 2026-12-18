---
id: f3872106-0aa1-48d5-87cb-f0a2acb180b0
type: system-requirement
status: draft
title: Mark the start of a segment by its effort
requirement-type: functional
acceptance-criteria:
  - key: gkwf
    text: Given a running ride in a segment that targets 150 W, followed by one that targets 250 W, when the 250 W segment begins, then the app gives the cue for a harder segment.
  - key: kv2r
    text: Given a running ride in a segment that targets 250 W, followed by one that targets 150 W, when the 150 W segment begins, then the app gives the cue for an easier segment.
  - key: qdcy
    text: Given a running ride whose next segment targets the same watts, or where one of the two segments has no power target, when the next segment begins, then the app gives the cue for an equal segment.
  - key: ys4d
    text: Given a running ride, when the athlete skips the running segment, then the app gives the cue for the segment that follows.
  - key: wm80
    text: Given a ride that comes back from the background two segments further on, takes back a skip, or ends with its last segment, when the screen updates, then the app gives no segment cue.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: b0fadfa4-52c5-4c19-abd6-9ee7504bb3c1, version: n2:cb120c1fbc1a71e5, title: Follow the ride without watching the screen }
---

When a running [ride](reqseq:a9e28cfd-5c74-41f7-a9bd-c85f5d989127?version=n2:48072c22be67f31d) moves on to the next [segment](reqseq:56ff8b16-2207-4291-8308-e93e920e0e33?version=n2:4eb0a9ef3b18941e), by the plan or by a skip, the app SHALL give one cue as that segment begins. The cue SHALL be a heavy tap when the new segment targets more watts than the one before, a soft tap when it targets fewer, and a light tap otherwise. A segment targets its planned ERG watts, else the middle of its power range.
