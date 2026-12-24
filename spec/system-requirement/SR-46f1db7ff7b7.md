---
id: 2ba5d2a2-d561-4297-bb3f-46f1db7ff7b7
type: system-requirement
status: draft
title: Review one session against its plan
requirement-type: functional
acceptance-criteria:
  - key: j56j
    text: Given a trained strength day, when session_review is called with its id, then per exercise it lists planned and done sets, the first set's planned and logged RPE with their difference, the day's best e1RM and the running estimate with its band, and the duration next to the median of the other strength days.
  - key: rfzz
    text: Given a ridden ride, when session_review is called, then it lists planned and ridden minutes, time in target, intervals in target, the athlete's turn-down, every move of the efforts by hand with its interval, percentage and watts, the brake's deepest cut, skipped segments, RPE and note.
  - key: bft7
    text: Given no day, when session_review is called, then it reviews the newest trained or skipped session up to now and names the trained session before it with the days between.
  - key: r178
    text: Given a date with a session, when session_review is called with it, then it reviews that day; an unknown id or a date without a session is an error that says what to pass.
  - key: bhjy
    text: Given a trained strength day, when session_review is called with its id, then per set it lists the planned reps, RPE and kg, the done reps, kg and RPE with their differences, the sets of that exercise before it and the rest before it, and a planned set that was not done as planned only.
  - key: z40w
    text: Given a trained session, when session_review is called, then it names the session before it with the hours between, and lists the sessions of the 72 hours before it and of the 7 days after it.
  - key: ccyp
    text: Given an export whose rules know the fatigue per set, when session_review reviews a strength day, then a later set at the same RPE has a lighter planned kg and its measured e1RM counts the sets before it; given an export of older rules, the review says that every set reads as a fresh one.
  - key: n4mh
    text: Given a strength day whose squat began with a lighter row of 100 kg without RPE, when session_review is called, then the first set's planned and logged RPE come from the first work set, and the lighter row is listed with its 100 kg and no planned RPE.
packages:
  - { id: d3441c6d-7b45-4873-95e4-c6ea1b75a48c, version: n2:795a0037be68f9a8, title: MCP server for Claude Desktop }
verification-method: test
derives-from:
  - { id: dee6fe3d-7568-4d49-a56e-c12f483aa0ac, version: n2:883620415eabd2b2, title: Let Claude bring up what matters on its own }
---

The server SHALL compare one session with its plan on request and SHALL return the comparison as numbers: sets planned and done, RPE against plan and the running estimate for strength, time in target, turn-down and brake for a ride, and the session before it. For a strength session it SHALL compare every set with its planned row, and it SHALL list the sessions around the session.
