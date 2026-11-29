---
id: 2e2bc30e-fb70-44cd-9d5c-ed341fd75f4c
type: system-requirement
status: draft
title: Pair a Garmin Edge as the bike computer
requirement-type: functional
acceptance-criteria:
  - key: p913
    text: Given a Garmin Edge that advertises Garmin's service or is connected by another app, when the athlete searches for devices, then it is offered as a bike computer and not as a trainer, power meter or heart-rate strap.
  - key: kr0f
    text: Given a paired bike computer, when the pairing is stored and read back, then it round-trips beside the trainer, power meter and strap, and forgetting it removes only the bike computer.
packages:
  - { id: c10e880e-6124-4784-8f28-7dfbd06511ec, version: n2:0e289f89d2fa21e4, title: Imported activities }
verification-method: test
derives-from:
  - { id: e37073ac-5006-4740-9393-acd53484d6c5, version: n2:362c756119924205, title: Bring the rides from my Garmin Edge into the app }
based-on:
  - { id: ac6a9854-e4be-4f1b-a195-9fc6565e8f9d, version: n2:6d99c425d10cd923, title: Talk to the Garmin Edge through Garmin's unofficial Bluetooth protocol }
---

The app SHALL let the athlete pair one Garmin Edge as the bike computer in Settings › Devices, SHALL find it also while Garmin Connect holds its connection, and SHALL keep the pairing until the athlete forgets it.
