---
id: 0b85f5ec-c57f-45bb-9ec8-ca95fce0249b
type: system-requirement
status: draft
title: Work out the FTP of an RPO 1-12 test ride
requirement-type: functional
acceptance-criteria:
  - key: v6j7
    text: "Given a finished, recorded ride with a free segment \"RPO 1\" of 60 s and later a free segment \"RPO 12\" of 720 s, when it is evaluated, then the two powers are the means of those segments' ridden seconds and the FTP is RPO 12 − 0.05 × RPO 1, rounded: 420 W and 215 W give 194 W."
  - key: drth
    text: Given a second without power inside an effort, when the effort's power is worked out, then that second counts as 0 W.
  - key: my0c
    text: Given segment names that differ from "RPO 1" and "RPO 12" only in letter case or surrounding spaces, when the ride is evaluated, then it is a test.
  - key: tt2s
    text: Given a ride with only "RPO 12", with two segments "RPO 1", with "RPO 12" before "RPO 1", with a segment "RPO 1 test" instead of "RPO 1", or with an effort planned in ERG or of another planned length, when it is evaluated, then it is no test.
  - key: sd73
    text: Given a test ride that is not finished or has no recording, when it is evaluated, then it gets no evaluation.
  - key: cck1
    text: Given a valid test with heart rate, when it is evaluated, then it shows the mean heart rate of the last 480 s of "RPO 12", CP = (RPO 12 × 720 − RPO 1 × 60) / 660 and W′ = (RPO 1 − RPO 12) × 60 × 720 / 660 J.
packages:
  - { id: dcd8bdfd-8200-4721-a5ba-8cfea17eda7e, version: n2:f6ef46e746ac937b, title: Power profile and thresholds }
verification-method: test
derives-from:
  - { id: d7c09987-75ff-4f6b-9086-009a6996a1e7, version: n2:e91806670d93b614, title: Get my FTP from a short field test }
---

The app SHALL treat a finished, recorded ride as an RPO 1-12 test when its segments hold exactly one free segment named "RPO 1" of 60 seconds and, after it, exactly one free segment named "RPO 12" of 720 seconds. It SHALL take each effort's power as the mean over its ridden seconds, with a second without power counting as 0 W. It SHALL work out the FTP as the 12-minute power minus 5 % of the 1-minute power, rounded to whole watts. It SHALL also show the mean heart rate of the last 8 minutes of "RPO 12" and the critical power and W′ from the two efforts, for information only.
