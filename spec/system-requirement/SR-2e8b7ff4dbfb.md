---
id: 26ba4a81-5d60-44f5-9b7f-2e8b7ff4dbfb
type: system-requirement
status: draft
title: Speak Garmin's file protocol
requirement-type: interface
acceptance-criteria:
  - key: j5cc
    text: Given a message to send, when it is framed, then it carries its length, type and Garmin's CRC-16, is COBS-encoded between zero bytes and is split into writes no longer than the link allows, each led by the channel handle; given notifications that split or join frames, when they arrive, then each frame is put back together once.
  - key: p173
    text: Given the Edge's device information, configuration and current-time request and any other request, when each arrives, then the app acknowledges it, answering with its own device information, the configuration and the current time and time zone where asked.
  - key: pkww
    text: Given a file download, when its parts arrive, then each part is acknowledged with the next offset, and a repeated or out-of-order part is not appended twice.
  - key: x3k4
    text: Given a device that sends a frame without end, a file part at the last possible offset or parts past any real file size, when they arrive, then the frame is dropped beyond 64 KB, the offset wraps instead of stopping the app, and the file grows no further.
packages:
  - { id: c10e880e-6124-4784-8f28-7dfbd06511ec, version: n2:0e289f89d2fa21e4, title: Imported activities }
verification-method: test
derives-from:
  - { id: e37073ac-5006-4740-9393-acd53484d6c5, version: n2:362c756119924205, title: Bring the rides from my Garmin Edge into the app }
based-on:
  - { id: ac6a9854-e4be-4f1b-a195-9fc6565e8f9d, version: n2:6d99c425d10cd923, title: Talk to the Garmin Edge through Garmin's unofficial Bluetooth protocol }
---

The app SHALL exchange messages with the Edge in Garmin's Multi-Link and GFDI format and SHALL answer the requests the Edge sends during an import.
