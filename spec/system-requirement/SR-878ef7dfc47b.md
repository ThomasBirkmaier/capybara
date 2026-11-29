---
id: 355a3c90-a2a0-4794-9bf4-878ef7dfc47b
type: system-requirement
status: draft
title: Keep the exchange folder in its layout
requirement-type: functional
acceptance-criteria:
  - key: tvk4
    text: Given an older folder, when it is tidied, then files move into Export, Plans, FIT and Athletes, nothing is lost, a second run changes nothing, loose plans stay when asked, and a failed move is retried next time.
  - key: nsfw
    text: Given a loose export next to a newer one, when the folder is tidied, then the loose one is dropped, and a plan is never overwritten.
  - key: y37f
    text: Given two picked folders, when they are compared, then the same folder in other spellings or through a link is the same, and a same-named folder elsewhere or a folder inside is different.
packages:
  - { id: 4ca9eacb-7fa8-4088-917b-0b7512b2baa7, version: n2:2d935f91a2a82b07, title: Claude exchange - export }
verification-method: test
derives-from:
  - { id: 1da6094d-d084-40a6-907f-328591183e2d, version: n2:e5eca00a94724335, title: Keep the exchange folder tidy }
---

The app SHALL keep the exchange folder in the folders Export, Plans, FIT and Athletes, SHALL move files of an older layout there without losing or overwriting any plan, and SHALL tell two picked folders apart by their real location.
