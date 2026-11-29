---
id: ec49a20e-e786-493e-afd4-c0cdb2932a1c
type: system-requirement
status: draft
title: Bind each plan to its athlete
requirement-type: functional
acceptance-criteria:
  - key: j54q
    text: Given plans, when they are checked, then the own profile accepts none or its own id, a coached athlete's plan must carry exactly their id, also for week plans, and the id is optional and survives decoding.
  - key: msyq
    text: Given athletes' names, when their folders are named, then characters a file system rejects are dropped, two same names both get the start of their id, and the own profile has none.
packages:
  - { id: 62737c2d-60f7-4e96-938e-da8a22a246e6, version: n2:524390a378f5b30e, title: Claude exchange - changing the running block and logging from paper }
verification-method: test
derives-from:
  - { id: e1c5efb4-ed8b-4995-a1b2-faf8332ebf10, version: n2:da24f1e0ef7d66cd, title: Keep plans of each athlete apart }
---

The app SHALL accept a plan for the own profile only without an athlete id or with its own, and for a [coached athlete](reqseq:fece7604-109f-4b2f-9894-78ca0d675b37?version=n2:7886e1388b478447) only with exactly their id, and SHALL keep each athlete's files in their own folder.
