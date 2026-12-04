---
id: 837c809c-57cc-4af0-bb09-4d4c1bffe551
type: system-requirement
status: draft
title: Take over Claude's systemic load and muscle shares
requirement-type: functional
acceptance-criteria:
  - key: bbc3
    text: Given an adjustment with a systemic load or muscle shares, when it is checked, then it gives old and new values and the reason; an entry with no factor, load or shares, a load outside 0.05 to 1.0 or on a movement exercise, and empty or invalid shares are errors, and a load moved by more than 0.3 or a value left as it is warns.
  - key: wp5d
    text: Given a valid plan with such an adjustment, when it is imported, then the exercise's systemic load and muscle shares are written and its factor stays as it was.
  - key: sh8n
    text: Given the import time, when the exercise's systemic load or muscle shares changed in the app after the preview, then nothing is written.
  - key: gt6t
    text: Given a new lifting exercise with a systemic load, when the plan is imported, then the exercise keeps it, and without one it inherits; a load outside the range or on a movement exercise is an error.
packages:
  - { id: 62737c2d-60f7-4e96-938e-da8a22a246e6, version: n2:524390a378f5b30e, title: Claude exchange - changing the running block and logging from paper }
verification-method: test
derives-from:
  - { id: e84352ee-89a7-479b-b0f7-192a1a06ecce, version: n2:410759a56d1f0ac7, title: Let Claude adapt my running block }
---

The app SHALL let a block plan, week plan or revision set an existing lifting exercise's systemic load and muscle shares with a reason, and a new lifting exercise's systemic load, SHALL accept a systemic load only between 0.05 and 1.0, SHALL show old and new values in the preview, and SHALL never overwrite a value edited in the app after the preview.
