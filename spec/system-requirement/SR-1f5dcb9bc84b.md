---
id: 3d0c0092-c407-473b-9ac3-1f5dcb9bc84b
type: system-requirement
status: draft
title: Estimate the 1RM from everyday sets
requirement-type: functional
acceptance-criteria:
  - key: fyx8
    text: Given sets that say nothing about the max, such as warm-ups without RPE or ratings below RPE 6, when the estimate is updated, then they are left out; equal sets in a row count once.
  - key: by37
    text: Given the first measurement, when the estimate starts, then it starts there with its own error; following sets move it toward a real change within a few sessions and make it surer.
  - key: qz0f
    text: Given a set with reps left in reserve, more reps or later in the session, when it is weighed, then it counts less than a near-max single.
  - key: yg4r
    text: Given no new sets, when time passes, then the estimate keeps its value and grows less sure.
  - key: d527
    text: Given the training history, when the estimate is updated, then only trained days count, and a substituted slot counts for the exercise done; it is compared with the running block's 1RM.
  - key: z2wt
    text: Given strength that stays the same with ±4 % day form, when the trend is judged, then it holds still; +1 % a week reads as rising; a lift not trained for over six weeks gets no verdict; one outlier day does not change a block's verdict or best.
packages:
  - { id: f336ac43-7dd1-4ca1-be56-972fcae88161, version: n2:bb7b103d859c0928, title: 1RM and learning the athlete }
verification-method: test
derives-from:
  - { id: d06e3007-6fdd-435a-a456-8b6f59ca77de, version: n2:d81632f87837b148, title: Keep my 1RM up to date without max tests }
---

The app SHALL keep a running estimate of each main lift's 1RM from the reliable sets the athlete trains, SHALL let precise sets count more than vague ones, and SHALL show how sure it is.
