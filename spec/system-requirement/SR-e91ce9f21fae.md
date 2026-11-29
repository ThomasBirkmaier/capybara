---
id: 3f69e4ca-4ebc-4996-9147-e91ce9f21fae
type: system-requirement
status: draft
title: Give Claude the training load
requirement-type: functional
acceptance-criteria:
  - key: v9jd
    text: Given the training load, when it is exported, then the context keeps the last 26 weeks, blocks and recent sessions, the history the weeks older than 8, with weeks in one decimal and minutes whole.
  - key: f877
    text: Given Claude asks for the load, when a range is given or not, then the weeks with totals come back for it or for the last 16 weeks, sessions only on request and from the right file, and a missing load says so.
packages:
  - { id: 6d1ba678-d34d-4383-9dae-44381b789a11, version: n2:7aadbb60d2b4db81, title: "Today, training load and focus" }
verification-method: test
derives-from:
  - { id: 0e1e76c6-0d17-4ea1-a804-88e6f727c734, version: n2:2c67e37fa4713ee6, title: See the strain of all my training together }
---

The export SHALL carry the training load of the last 26 weeks, the blocks and the recent sessions, and the history file SHALL carry every older session, so that Claude can read the load without the whole history.
