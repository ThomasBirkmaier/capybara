---
id: 21a6fc3b-cb86-4d0b-9aa8-7a95cc5b2df0
type: system-requirement
status: draft
title: Mark a set as AMRAP
requirement-type: functional
acceptance-criteria:
  - key: mdng
    text: Given a set, when it is marked AMRAP, then only that set changes; marking it again restores it.
  - key: yzb7
    text: Given an AMRAP set, when its reps are stepped or a set is added after it, then the set and the new set stay AMRAP.
  - key: ryz6
    text: Given a hold set, when AMRAP is asked for, then it does not apply; a set with 8 reps marked AMRAP reads "8+".
  - key: b83d
    text: Given only AMRAP sets, when the plan is saved, then they are kept per set; once the marks are cleared they are stored as one plan again.
  - key: mn9d
    text: Given plans saved before AMRAP existed, when they are read, then no set is AMRAP and hold times read as unset.
  - key: zmht
    text: Given the wheels of one set or of all sets, when AMRAP is switched on or off, then exactly those sets change, and the change is offered for the later weeks as that value.
packages:
  - { id: 8ea18451-37a4-4b72-9cd8-50993d38861d, version: n2:7644c38d21cd484a, title: Block planning }
verification-method: test
derives-from:
  - { id: 511c33fa-b546-48e7-b5dd-23032b763e71, version: n2:e08bb9d21a7d300c, title: Change the plan as life happens }
---

The app SHALL let the athlete mark any set with a reps target as [AMRAP](reqseq:44428fe1-8747-4728-9e85-a0ede1b95e31?version=n2:29a68c233c643116) with a switch on the wheels of that set or of all sets, and SHALL show it as "reps+".
