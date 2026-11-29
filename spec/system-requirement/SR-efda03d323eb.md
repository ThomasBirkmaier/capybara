---
id: bc59018a-c59f-45f4-a622-efda03d323eb
type: system-requirement
status: draft
title: Take over the focus from a plan file
requirement-type: functional
acceptance-criteria:
  - key: rwv0
    text: Given a focus file in the documented shape, when it is read, then it decodes; an unknown stance is a format error, and invalid content or another athlete's focus is rejected, with warnings for doubtful values.
  - key: vm27
    text: Given a valid focus, when it is previewed, then old and new values are listed and a dropped lift shows as removed.
  - key: ky8w
    text: Given a focus is imported, when it is stored, then only the focus changes, older versions stay in order, and an unreadable history is never overwritten.
packages:
  - { id: 6d1ba678-d34d-4383-9dae-44381b789a11, version: n2:7aadbb60d2b4db81, title: "Today, training load and focus" }
verification-method: test
derives-from:
  - { id: 470d9fd5-9299-4d06-80d9-20d8c982dca7, version: n2:9c471f34e90cd1c6, title: See my progress against my focus }
---

The app SHALL import the athlete's [Focus](reqseq:03829b75-0925-4e5b-b1df-368e03ffb758?version=n2:b932b85f96fb6f64) from a [plan file](reqseq:8e21ad55-5b9e-4b31-b4df-6b7d7d42082b?version=n2:87181f1c57736686) after a preview of old and new values, SHALL store nothing else from that file, and SHALL keep the older focus versions in order.
