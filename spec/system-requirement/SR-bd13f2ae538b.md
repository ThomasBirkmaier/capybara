---
id: 0d952442-08aa-4789-afb0-bd13f2ae538b
type: system-requirement
status: draft
title: Work out a block's systemic load per week and exercise
requirement-type: functional
acceptance-criteria:
  - key: mgcc
    text: Given a completed week with Squat 3 sets at RPE 8, Bench Press 2 sets at RPE 9 and a Lateral Raise set at RPE 6, when the block's systemic load is worked out, then the week's done load is 3.12, Squat's 2.1 and Bench Press's 1.02.
  - key: sbf9
    text: Given a done set without a logged RPE, an extra set beyond the plan, a skipped set, a swapped slot, a timed exercise with an RPE and a day not completed, when the week is worked out, then the first counts with its planned RPE, the extra one with the slot's last planned set, the skipped set nothing, the swapped slot for the exercise performed, the timed set by its RPE, and the open day adds nothing done.
  - key: jt8f
    text: Given a week with a completed and a skipped strength day, when its planned load is worked out, then it sums the planned sets of both days, and ride days add nothing.
  - key: ct7k
    text: Given a block with two trained weeks, a trained deload week and a week not yet trained, when the load per training week is worked out, then it is the mean of the two trained weeks without the deload, and each exercise's load, share and hard sets per week are over the same two weeks.
  - key: kbn6
    text: Given a block whose only trained week is a deload week, when the load per training week is worked out, then it is that week's load.
  - key: j9vm
    text: Given a week built in the app and exported, when the MCP server's weekly series is asked for, then its done and planned systemic load equal the app's to two decimals.
  - key: dxvz
    text: Given a block with planned sets but no done hard set of a lifting exercise, when its systemic load is worked out, then there is none to show.
packages:
  - { id: a7d70f5c-a953-4712-bee0-6b653ae97954, version: n2:b6fe06b2985767bc, title: Progress and statistics }
verification-method: test
derives-from:
  - { id: 0449163e-be19-4375-a2d6-5443301f6192, version: n2:21cfbc5963f86e33, title: See what tires me in a block }
---

For a block, the app SHALL sum the systemic load of the hard sets per week, done and planned, and per exercise. It SHALL count the sets as the hard sets per muscle count them. It SHALL give the load per training week as the mean over the trained weeks without a deload week.
