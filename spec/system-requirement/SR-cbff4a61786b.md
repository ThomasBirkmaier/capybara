---
id: 56666434-f2fb-4f6f-9285-cbff4a61786b
type: system-requirement
status: draft
title: Keep a ride's time safe in the one stopwatch
requirement-type: functional
acceptance-criteria:
  - key: ndz4
    text: Given a free or the ride's own paused stopwatch, when the ride starts, then the stopwatch starts or runs on with its timeline and start, and a free ride keeps its chosen settings.
  - key: mw1s
    text: Given another session holds the stopwatch, when a ride takes over, then only a confirmed take-over replaces it, a strength day keeps its time, a ride goes back to planned and leaves nothing behind, and a ride that does not hold it cannot touch the ride state.
  - key: n8ww
    text: Given a running ride, when it is skipped, ended, cancelled, saved, discarded or another ride is logged by hand, then each frees only its own stopwatch, a cancelled summary lets it run on, and a discarded ride stays planned.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: 23625c6d-0832-4c4e-be3e-a1ee2242d4bf, version: n2:19397d05f8ee3a6b, title: Never lose a ride }
---

A ride SHALL hold the one stopwatch while it runs, SHALL take it from another session only after the athlete confirms, and the session it takes it from SHALL keep its time, so that no ride or training day loses ridden time.
