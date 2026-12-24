---
id: 6077ab90-e667-436f-8329-6033a1bbbcd7
type: system-requirement
status: draft
title: Start with a ready block on first launch
requirement-type: functional
acceptance-criteria:
  - key: frcz
    text: Given a fresh install, when the starter block is created, then it is running at once, not a draft.
  - key: hmyh
    text: Given a fresh install, when the starter block is created, then it has one day on each default weekday strictly after today, and every day holds the full-body template resolved against the catalog.
  - key: d6c8
    text: Given a 1RM is already recorded, when the starter block is created, then the block keeps that 1RM in its plan; without any 1RM the plan holds none.
  - key: wt63
    text: Given no name is passed, when the starter block is created, then it gets the plain default name; a given name is used as it is.
  - key: n5d7
    text: Given the starter block was created once, when the athlete deletes it and the app starts again, then no starter block is created; a store that already held a block counts as having had one.
packages:
  - { id: 8ea18451-37a4-4b72-9cd8-50993d38861d, version: n2:7644c38d21cd484a, title: Block planning }
verification-method: test
derives-from:
  - { id: be8119ff-298c-45da-a9d3-f46fe802bdf6, version: n2:c2ef50975325ed86, title: Plan a block of training }
---

On first launch, the app SHALL create a running full-body starter [Block](reqseq:f10d759e-858e-4945-8fae-66736cc5fcca?version=n2:5182dde5c15ea17e) with one day on each default weekday after today, planned with exercises from the catalog.
