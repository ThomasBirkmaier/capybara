---
id: 77c42b01-bcf5-4384-b2e8-d98f62b1ffcd
type: system-requirement
status: draft
title: Confirm a copy briefly
requirement-type: functional
acceptance-criteria:
  - key: gyyh
    text: Given two quick taps, when the first timer runs out, then it does not clear the second's confirmation; the latest timer clears it.
packages:
  - { id: 7a592343-d94d-49f2-bfaf-f633f095d055, version: n2:981071a65df1090e, title: "Units, numbers and look" }
verification-method: test
derives-from:
  - { id: ee213955-ab7a-4266-a15f-bc6718eba890, version: n2:5ed2cca85f2f84e3, title: Read numbers at a glance }
---

After the athlete copies something, the app SHALL show a short confirmation that only the latest tap's timer clears.
