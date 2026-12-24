---
id: 51301afe-dbcd-4219-be7d-a9bb3aeba4db
type: system-requirement
status: draft
title: Tell Claude that form is load, not readiness
requirement-type: functional
acceptance-criteria:
  - key: nbqf
    text: Given a training load, when it is asked for, then its hint says that form measures load and not readiness.
packages:
  - { id: d3441c6d-7b45-4873-95e4-c6ea1b75a48c, version: n2:795a0037be68f9a8, title: MCP server for Claude Desktop }
verification-method: test
derives-from:
  - { id: 07e3a6e2-9096-472a-8152-374b0b302659, version: n2:ce60e228b3cc5168, title: Let Claude read my data without reading whole files }
---

The MCP server SHALL say with the training load that form is fitness minus fatigue and measures load, not the athlete's readiness to train.
