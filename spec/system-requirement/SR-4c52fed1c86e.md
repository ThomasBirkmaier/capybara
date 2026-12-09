---
id: 829c22d4-09db-47e7-a6d9-4c52fed1c86e
type: system-requirement
status: draft
title: Find paired devices again or say they need pairing
requirement-type: functional
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: fb457d8f-c698-40e7-9bd4-394cdbf741c6, version: n2:0580e7044a290855, title: Ride with my sensors and trainer }
acceptance-criteria:
  - key: mn20
    text: Given a paired device the phone no longer knows, when a scan finds a device of the same name that offers its role's service while the paired one is not connected, then it is recognised for that role; a device without a name, of another name, without the service, or paired already under its own identifier is not.
  - key: tnyc
    text: Given paired devices the phone doesn't know, when the scan has looked for them for 30 seconds, then the search ends and names those still missing as not found, a device found in time is not named, asking again keeps the first start, and nothing to look for ends the search.
---

The app SHALL recognise a paired Bluetooth device that the phone knows under a new identifier by its name and the service of its role, pair it under the new identifier, and SHALL say after 30 seconds of searching which paired devices it couldn't find and that they need pairing again.
