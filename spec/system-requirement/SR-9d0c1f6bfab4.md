---
id: 71f783ed-1fee-4072-9e59-9d0c1f6bfab4
type: system-requirement
status: draft
title: Track a 1RM for another loaded exercise
requirement-type: functional
acceptance-criteria:
  - key: f9ng
    text: Given the library, when candidates for a 1RM are listed, then loaded accessories appear by name ignoring case; main lifts, variations with a base, bodyweight and hold exercises do not; an empty library lists none.
packages:
  - { id: f336ac43-7dd1-4ca1-be56-972fcae88161, version: n2:bb7b103d859c0928, title: 1RM and learning the athlete }
verification-method: test
derives-from:
  - { id: d06e3007-6fdd-435a-a456-8b6f59ca77de, version: n2:d81632f87837b148, title: Keep my 1RM up to date without max tests }
---

The app SHALL let the athlete start tracking a 1RM for any loaded accessory, listed by name, and SHALL not offer it for main lifts, variations with a base, bodyweight or hold exercises.
