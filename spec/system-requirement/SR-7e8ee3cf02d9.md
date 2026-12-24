---
id: a59ccc19-1723-4b35-9ad6-7e8ee3cf02d9
type: system-requirement
status: draft
title: Show a plan's context in numbers
requirement-type: functional
acceptance-criteria:
  - key: zdws
    text: Given a block plan, when it is validated, then its summary lists per calendar week the sessions, hard days (heavy legs, a hard ride or a ride of 150 minutes or more), heavy-lift days (a set at RPE 8 or more of any main lift or variation), free days, planned strength, ride and total load and the change against the mean of the last four weeks of the training load, and per planned day its sets, hard sets, estimated minutes, planned load, why it is hard and whether it is a heavy-lift day.
  - key: gd2r
    text: Given heavy leg training (a squat or deadlift set at RPE 8 or more) and a hard ride (at least 5 minutes at 90 % of FTP or more) on the same or the next day, in the plan or against days already trained or planned around it, also across a week or block boundary, when the plan is validated, then the summary lists the pair with both dates and the plan gets no warning for it.
  - key: jm6n
    text: Given a block plan with main lifts, when it is validated, then its summary gives each main lift's start 1RM against the running estimate with its spread, each main-lift set's weight in kg from that 1RM and the lift's load curve, and the days since the last strength session and the last ride before the plan's first day.
  - key: tqvn
    text: Given a revision or a week plan, when it is validated, then its summary gives the same weeks, days and pairs for the weeks it touches, counted together with the block's days it leaves as they are, and a revision also the weight of each main-lift set.
  - key: r2m3
    text: Given a block plan whose squat begins with rows without RPE at 100 and 130 kg before two work sets at RPE 8, a squat day with a row at RPE 6 before one at RPE 9, and one with a row without RPE as heavy as its work set, when it is validated, then the rows without RPE show their kg and no RPE, the work sets are weighed without counting them, and a note names the second and third day.
  - key: pnb8
    text: Given a valid week plan, when it is checked, then the summary lists the whole week after it with each day's new date, start, kind, status, ride watts and the date a moved day came from, names a day moved past the block's last day with the next block's start, and the context gives the latest session of each sport still planned between today and the plan.
  - key: r6pn
    text: Given a block plan that trains a main lift only through a variation, when it is checked, then the main lift keeps its start 1RM row naming the variation under via, and the variation's main-lift sets name the lift they count for.
  - key: sz74
    text: Given a block plan or revision planning a main lift whose estimate has no measured day in the last six weeks, when it is validated, then its 1RM row names the last measured day and marks it stale, and a revision lists the block's frozen 1RM against the estimate.
verification-method: test
derives-from:
  - { id: a626ecdb-c4b9-44dd-962f-b69359584e54, version: n2:0081a804a38e3f64, title: Let Claude check a plan before I import it }
packages:
  - { id: d3441c6d-7b45-4873-95e4-c6ea1b75a48c, version: n2:795a0037be68f9a8, title: MCP server for Claude Desktop }
---

The server SHALL add to the summary of a checked block plan, revision and week plan the numbers a coach reads before a plan is saved: per week its sessions, hard days, heavy-lift days, free days and planned load against the last four weeks, per planned day its sets, estimated minutes and planned load, the pairs of heavy leg training and a hard ride on the same or the next day, the days since the last session of each sport, and for main lifts the start 1RM against the running estimate and the weight of each set. It SHALL only count, never turn these numbers into warnings or errors.
