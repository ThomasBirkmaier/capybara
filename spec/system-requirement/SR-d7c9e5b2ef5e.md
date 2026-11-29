---
id: 26e55711-aee0-481a-b225-d7c9e5b2ef5e
type: system-requirement
status: draft
title: Show every ride on one kind of page
requirement-type: functional
acceptance-criteria:
  - key: tc92
    text: Given a recording, when it becomes a page, then it carries over second by second, speed sums up to a distance, and without speed there is no distance.
  - key: jjb7
    text: Given a ridden day or a manual log, when its page is shown, then it is measured like an imported ride from its stored values, and a manual log has only what was typed.
  - key: qztz
    text: Given the live graph of the last minutes, when it is drawn, then it has 60 points of 5-second means, empty before the start and for seconds not yet recorded, and a scale that covers points and corridor, never below zero.
packages:
  - { id: 55562e9f-240c-4413-9116-884509fc357f, version: n2:352b0960cc093d52, title: Reviewing rides }
verification-method: test
derives-from:
  - { id: d509876a-4d8a-4ef0-8107-569ed5b37286, version: n2:ef8a9fdc4e52b1ec, title: Understand how a ride went }
---

The app SHALL show a ride trained in the app on the same kind of page as an imported [Activity](reqseq:6071a57d-f7c4-449d-8c35-d273e3319c91?version=n2:6e7608ffb84e9b84), measured the same way, with distance from the trainer's speed and decoupling only from two minutes of power and heart rate together.
