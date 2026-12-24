---
id: 4f974145-6fa4-46fc-af60-cacc1bb88f9c
type: system-requirement
status: draft
title: Let a focus begin on a later day
requirement-type: functional
acceptance-criteria:
  - key: g9dm
    text: Given a focus in force and a newer focus whose start day is after today, when the focus is shown, then the older focus is shown with the start day of the newer one.
  - key: tv4y
    text: Given no focus in force and a focus whose start day is after today, when the focus is shown, then that focus is shown marked with its start day.
  - key: p6mr
    text: Given a focus waiting for its start day that a newer focus replaces before that day, when the start day comes, then the replaced focus never comes into force.
  - key: g1t6
    text: Given a focus with a start day and an entry without its own since, when its standing is worked out, then the entry counts from the start day.
  - key: by50
    text: Given a focus file whose start day lies before today, when it is validated, then it warns and the focus stays valid.
  - key: z9kd
    text: Given a focus waiting for its start day, when it is exported for Claude, then the export carries it with its start day and the focus in force until then.
verification-method: test
derives-from:
  - { id: 470d9fd5-9299-4d06-80d9-20d8c982dca7, version: n2:9c471f34e90cd1c6, title: See my progress against my focus }
packages:
  - { id: 6d1ba678-d34d-4383-9dae-44381b789a11, version: n2:7aadbb60d2b4db81, title: "Today, training load and focus" }
---

The app SHALL put a focus with a start day in force only from that day. Until then it SHALL show the focus in force before it with the start day of the new one. Without a focus in force it SHALL show the new focus marked with its start day.
