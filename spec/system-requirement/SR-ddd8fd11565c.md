---
id: 19c84854-89a5-4fbd-93d0-ddd8fd11565c
type: system-requirement
status: draft
title: Offer the FTP of an RPO 1-12 test for the profile
requirement-type: functional
acceptance-criteria:
  - key: z181
    text: Given a valid test on the own profile with an FTP of 200 W and a test FTP of 194 W, when Apply is tapped, then the FTP is 194 W from the ride's start, the history records it, and the summary shows it as applied.
  - key: f3zg
    text: Given a valid test on a coached athlete's ride, when the summary is shown, then the test's values are shown without Apply.
  - key: r89p
    text: Given a valid test and a profile whose test date is later than the ride's start, when the summary is shown, then the test's values are shown without Apply.
  - key: ytjb
    text: Given a test ride whose 20-minute best would beat the entered FTP, when the bests suggest new values, then no FTP is suggested from it, while the other values are suggested as for any ride.
  - key: wzsy
    text: Given a valid test, when its hints and recovery check are worked out after Apply, then they compare against the FTP the ride started with, not against the applied one.
packages:
  - { id: dcd8bdfd-8200-4721-a5ba-8cfea17eda7e, version: n2:f6ef46e746ac937b, title: Power profile and thresholds }
verification-method: test
derives-from:
  - { id: d7c09987-75ff-4f6b-9086-009a6996a1e7, version: n2:e91806670d93b614, title: Get my FTP from a short field test }
---

The app SHALL show a valid RPO 1-12 test's FTP with its two efforts on the ride's summary. It SHALL set it as the own profile's FTP from the ride's start only when the athlete taps Apply, also when it is lower than before. It SHALL offer no Apply for another athlete's ride, nor when the profile's test date is later than the ride. It SHALL suggest no FTP from the 20-minute best of a test ride.
