---
id: 83703da1-bc6e-4b50-aa69-9abf185faea7
type: system-requirement
status: draft
title: Offer a plan saved again under the same name
requirement-type: functional
acceptance-criteria:
  - key: v5vp
    text: Given a plan file that was imported or rejected, when Claude saves a corrected plan under the same name, then the app offers it at the next look into the folder without a relaunch.
  - key: yjky
    text: Given a plan file that was imported or rejected, when the folder still holds it with the same content, then the app does not offer it again in that run.
  - key: rx37
    text: Given a plan the athlete set aside or a file not readable yet, when the app returns to the foreground, then it is looked at again; before that only other content under its name is offered.
verification-method: test
derives-from:
  - { id: 7191fcb1-acfc-422a-81f0-4a024a4d468b, version: n2:f8e217cb9dd944b8, title: Bring Claude's plan into the app safely }
packages:
  - { id: 124d743d-08f1-4de8-8ae2-92903f572f37, version: n2:48780ed73aa8a13c, title: Claude exchange - block plans }
---

The app SHALL offer a plan file in the exchange folder whose content differs from every plan it imported, rejected or set aside under that name in the same run, and SHALL never offer the same content under that name twice in a run.
