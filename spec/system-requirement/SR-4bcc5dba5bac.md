---
id: 6e85b935-804d-4ac5-bdef-4bcc5dba5bac
type: system-requirement
status: draft
title: Hold the heart rate in its planned band by steering the trainer
requirement-type: functional
acceptance-criteria:
  - key: jxx1
    text: Given a planned ride, when a segment runs, then the hold works only in an ERG segment marked to hold that has a heart-rate target, with an FTP in the profile, and not after the athlete switched it off for the ride.
  - key: fywr
    text: Given a hold segment, when its first 8 minutes run, then the trainer holds the start target and no step is taken.
  - key: wghp
    text: Given the recording of a hold segment, when the steady heart rate is predicted at a second, then it is the 60-second mean heart rate plus 0.35 bpm per W times the target minus the 60-second mean of the measured power passed through a 66-second lag that starts at the start target and keeps its last value through seconds without power.
  - key: w9xg
    text: Given the predicted heart rate stayed at or above the upper bound of the band at every second of the last 60 seconds and 60 seconds have passed since the last step, when the hold checks, then the target drops by 5 W.
  - key: z06t
    text: Given the predicted heart rate stayed at or below the lower bound of the band at every second of the last 90 seconds and 90 seconds have passed since the last step, when the hold checks, then the target rises by 5 W, never above 75 % of the FTP rounded down to 5 W, or above the start target where that is higher.
  - key: dbyz
    text: Given a target 25 % below the start target, rounded down to 5 W, when the predicted heart rate stays high, then the target drops no further and the athlete is told once per ride.
  - key: gp8g
    text: Given a second without power or below half the target in the 60 seconds a prediction looks back on, when the hold checks, then that prediction counts as missing and nothing changes.
  - key: pnfw
    text: Given more than 5 seconds of clock time passed between two checks, because the stopwatch was paused, the app was in the background or it was restarted, when the ride goes on, then no step follows for 60 ridden seconds.
  - key: g1x3
    text: Given fewer than 45 heart-rate seconds in a 60-second window the hold judges, when it checks, then nothing changes.
  - key: sj93
    text: Given the athlete switches the hold off, when the ride goes on, then the running segment keeps its last target and no step follows for the rest of the ride.
  - key: jknh
    text: Given a hold segment ended with a changed target, when a later segment starts, then it starts at its own plan, and the heart-rate brake carries no change from a hold segment.
  - key: tq2h
    text: Given hold steps were taken, when the ride is stored and exported, then the day keeps them, its targets include them, the result names the start and last target and the number of steps per hold segment, the export lists them in watts, and a fresh start or a discard clears them.
  - key: xk2w
    text: Given a synthetic rider whose heart rate follows the power with a 66-second lag at 0.4 bpm per W, drifts 8 bpm per hour and carries noise, when a 60-minute hold segment with an 8 bpm band starts 20 W above or below the fitting target, then from minute 15 the 60-second mean heart rate is within 1 bpm of the band at least 85 % of the time and the target changes direction at most once.
  - key: wjdf
    text: Given the same synthetic rider with 0.2 or 0.8 bpm per W and a lag of 30 or 130 seconds, when the same hold segment is ridden, then the target changes direction at most twice and never leaves its limits.
  - key: n886
    text: Given a ridden hold segment, when its time in target is worked out, then only the heart rate counts, in the segment, in the ride's share, in the history of its unit and in the export.
verification-method: test
derives-from:
  - { id: 2cb1f47f-5725-46ac-b20a-97cd6caa673c, version: n2:f3e569937f2dd4ce, title: Ride an easy segment at a heart rate Claude planned }
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
---

In a planned ERG segment marked to hold the heart rate, the app SHALL set the trainer's target in steps of 5 W so that the predicted steady heart rate stays inside the segment's heart-rate target. The target SHALL stay between 75 % of the start target and 75 % of the FTP, each rounded down to 5 W.
