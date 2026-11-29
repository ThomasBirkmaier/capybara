---
id: 3f4aecbd-1380-47bd-a6c0-328ab06ddd8b
type: system-requirement
status: draft
title: Review a finished block
requirement-type: functional
acceptance-criteria:
  - key: x7xy
    text: Given a closed block, when it is reviewed, then each lift's change runs from the estimate after the first day to the one after the last, deload included, and the latest trained day ends the block.
  - key: h9fk
    text: Given a top set heavier than in any earlier block, when the block is reviewed, then it is a record.
  - key: r6b0
    text: Given a deload week, when the block is reviewed, then the last day before it is compared with the first after it, by the estimate alone when the top sets differ; without deload there is no effect.
  - key: kb2k
    text: Given rides in the block, when it is reviewed, then they add up and the change of efficiency counts as better or worse only beyond the ride-to-ride noise.
packages:
  - { id: a7d70f5c-a953-4712-bee0-6b653ae97954, version: n2:b6fe06b2985767bc, title: Progress and statistics }
verification-method: test
derives-from:
  - { id: e0828526-d798-4bae-a589-f80a0ce9c03c, version: n2:ae3c695c2184605a, title: Review a finished block }
---

For a finished [Block](reqseq:f10d759e-858e-4945-8fae-66736cc5fcca?version=n2:5182dde5c15ea17e), the app SHALL show the change of each main lift's estimated 1RM from its first to its last day, the heaviest top sets that beat earlier blocks, the effect of the [Deload](reqseq:3f77f21a-1afd-44c7-b6fd-0eaf3e7b3d5c?version=n2:3c369c5e1e06d479), and the block's rides.
