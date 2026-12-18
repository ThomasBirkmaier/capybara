---
id: fa8266b9-47fe-41f6-bc5b-a6ad042b55ef
type: system-requirement
status: draft
title: Warn once when the ride leaves its target
requirement-type: functional
acceptance-criteria:
  - key: vp44
    text: Given a running planned ride whose power card shows below target, when it has shown that for 10 seconds of ride time, then the app gives one warning, and no warning after 9 seconds.
  - key: xgx6
    text: Given a running free ride with an ERG target whose cadence card shows above target, when it has shown that for 10 seconds of ride time, then the app gives one warning.
  - key: r489
    text: Given a warning has played and the power stays outside its target, when another 60 seconds pass and a new segment begins, then the app gives no further warning.
  - key: wrpp
    text: Given a warning has played, when the power comes back into its target and then stays outside it for 10 seconds again, then the app gives a second warning.
  - key: nczm
    text: Given the power has been outside its target for 8 seconds, when the ride is paused, a reading goes missing for a second, or the target changes, then the 10 seconds start again from the next time it is outside.
  - key: pw2c
    text: Given a running ride whose heart rate is outside its target while power and cadence are in theirs, or a heart-rate hold segment whose power is outside its target, when 30 seconds pass, then the app gives no warning.
  - key: cd8b
    text: Given a warning falls due in the same second as a tick or a segment cue, when that second runs, then the app gives the other cue, and gives the warning in the next second that has no other cue.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: b0fadfa4-52c5-4c19-abd6-9ee7504bb3c1, version: n2:cb120c1fbc1a71e5, title: Follow the ride without watching the screen }
---

The app SHALL give one warning when the power or the cadence of a running [ride](reqseq:a9e28cfd-5c74-41f7-a9bd-c85f5d989127?version=n2:48072c22be67f31d) has been outside its target for 10 seconds of ride time without a break, as its card shows it. After a warning it SHALL warn again only once the ride has been back in its targets. The heart rate SHALL not count, and in a [segment](reqseq:56ff8b16-2207-4291-8308-e93e920e0e33?version=n2:4eb0a9ef3b18941e) where the heart-rate hold sets the watts the power SHALL not count either.
