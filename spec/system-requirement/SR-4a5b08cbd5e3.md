---
id: e529d070-0fe7-4dfe-8f67-4a5b08cbd5e3
type: system-requirement
status: draft
title: Keep the power profile's history by date
requirement-type: functional
acceptance-criteria:
  - key: j8st
    text: Given no stored history, when the profile is read, then the entered profile is one entry from its test day; saving records it, the same day is replaced, an unchanged profile adds nothing.
  - key: p11h
    text: Given earlier values, when they are added, then they merge into their day and change only what they hold, the list shows each entry's changes, and the history round-trips.
  - key: sxfk
    text: Given a date, when its values are looked up, then the newest entry or ride start on or before it applies, the oldest as a last resort, today's profile from its test day, and a value cleared there is gone from then on.
  - key: ywkn
    text: Given the stored history, imported rides and rides started in the app, when the timeline is built and exported, then all three feed it and the export carries the history and each imported ride's values of its day.
packages:
  - { id: dcd8bdfd-8200-4721-a5ba-8cfea17eda7e, version: n2:f6ef46e746ac937b, title: Power profile and thresholds }
verification-method: test
derives-from:
  - { id: aac4da96-e5f3-4752-be87-3bee7cfb034b, version: n2:928fae20f334b39a, title: Keep my power profile with its history }
---

The app SHALL keep each change of the power profile from its test day, SHALL show what each entry changed, and SHALL use for every date the values valid then, a ride trained in the app keeping the values it started with.
