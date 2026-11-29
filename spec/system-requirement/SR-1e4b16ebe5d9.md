---
id: 37679cae-7932-4907-abcc-1e4b16ebe5d9
type: system-requirement
status: draft
title: Take over adjusted variation factors
requirement-type: functional
acceptance-criteria:
  - key: d08b
    text: Given a valid adjustment, when it is checked, then it gives old and new with the base lift and the trimmed reason; unknown, non-variation, out-of-range, reasonless or duplicate entries are errors, and a change over 0.15 or none warns.
  - key: c54w
    text: Given a block plan, when it carries adjustments, then the summary shows them and the factor is written with the block; an invalid one rejects the whole plan, and a plan file without adjustments changes no factor.
  - key: zdxv
    text: Given the import time, when the variation lost its base or its factor was edited in the app after the preview, then nothing is written or the edit is kept.
  - key: wvd6
    text: Given a week plan, when it carries only adjustments, then Apply writes the factor; neither days nor adjustments, or an invalid one, rejects it.
packages:
  - { id: 62737c2d-60f7-4e96-938e-da8a22a246e6, version: n2:524390a378f5b30e, title: Claude exchange - changing the running block and logging from paper }
verification-method: test
derives-from:
  - { id: e84352ee-89a7-479b-b0f7-192a1a06ecce, version: n2:410759a56d1f0ac7, title: Let Claude adapt my running block }
---

The app SHALL let a block or week plan change a [Variation](reqseq:b08f38c4-7037-4092-ad1d-139ad9bafd3f?version=n2:92db9b02877b2fd2)'s [1RM factor](reqseq:419007dc-949e-47d4-9132-55d61a8b8dad?version=n2:141b136cfaa1345f) with a reason, SHALL show old and new value in the preview, SHALL warn on a change of more than 0.15, and SHALL never overwrite a factor edited in the app after the preview.
