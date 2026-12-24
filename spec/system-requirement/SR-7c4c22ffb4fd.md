---
id: 236ac9d8-6fd9-40d2-8cca-7c4c22ffb4fd
type: system-requirement
status: draft
title: Show Claude what came before a ride and how to read its form
requirement-type: functional
acceptance-criteria:
  - key: syn8
    text: Given a ride the day after a trained leg day and a ride without a strength session the day before, when the unit's rides are asked for, then the first is marked legs and the second is not marked.
  - key: cbr5
    text: Given rides whose first segment was ridden, when the unit's rides are asked for, then each row carries that segment's mean power and heart rate.
  - key: xhh9
    text: Given the two newest rides of a unit turned down and the one before at the planned form, when the unit's rides are asked for, then the answer counts two rides turned down in a row and carries the hint how to read the form.
packages:
  - { id: d3441c6d-7b45-4873-95e4-c6ea1b75a48c, version: n2:795a0037be68f9a8, title: MCP server for Claude Desktop }
verification-method: test
derives-from:
  - { id: 07e3a6e2-9096-472a-8152-374b0b302659, version: n2:ce60e228b3cc5168, title: Let Claude read my data without reading whole files }
---

The MCP server SHALL show, for each ride of a unit, whether a trained strength session lay on the day before or earlier on the same day, and whether it trained the legs. It SHALL show the power and heart rate of the ride's first segment when it was ridden. It SHALL count how many of the newest rides in a row the athlete turned down, and SHALL say in the answer how to read a turned-down ride.
