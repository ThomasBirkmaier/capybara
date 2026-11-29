---
id: 3ce127af-a2f6-42bc-931f-7dd647dbb0ce
type: system-requirement
status: draft
title: Keep the Bluetooth connection to the Edge in the background
requirement-type: constraint
acceptance-criteria:
  - key: tskh
    text: Given the app's Info.plist, when its background modes are read, then they include Bluetooth central (bluetooth-central).
packages:
  - { id: c10e880e-6124-4784-8f28-7dfbd06511ec, version: n2:0e289f89d2fa21e4, title: Imported activities }
verification-method: test
derives-from:
  - { id: e37073ac-5006-4740-9393-acd53484d6c5, version: n2:362c756119924205, title: Bring the rides from my Garmin Edge into the app }
supersedes:
  - { id: 37bd1850-c7a5-4332-940c-258954fb2944, version: n2:da579e8223238595, title: Keep importing from the Edge in the background }
---

The app SHALL declare Bluetooth central as a background mode, so that an import from the Edge keeps its connection and goes on while the athlete has left the app.
