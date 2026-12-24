---
id: c0335032-55eb-4726-9e06-2cfadb1c2de4
type: system-requirement
status: draft
title: Show how the rides of one unit went
requirement-type: functional
acceptance-criteria:
  - key: rqw3
    text: Given rides of several units in the context and history files, when one unit is asked for by its template id or name, then only rides with the comparison key of the template's current version are listed, the newest 8 by default with the earlier ones counted, and rides of the template's other versions are only counted per version.
  - key: q327
    text: Given a ride date, when it is asked for, then the unit of the ride trained that day is listed; with detail, only that ride is shown with one row per work interval.
  - key: vmh0
    text: Given a name that fits several units, when it is asked for, then every match is named and no ride is listed; given no unit at all, then the units ridden in the last 12 weeks are listed with name, rides, last ride, template id and key.
  - key: rfb0
    text: Given a ride of three sets of ten 30-second intervals with 15-second recoveries, when it is shown, then it has three series of ten with done and planned count, mean, lowest and highest power, first and last heart rate and time in target, recoveries only as means, and no series for warm-up and cool-down.
  - key: jktf
    text: Given a ride written in watts with a day's form, a library ride and a ride with a heart-rate brake step, when their targets are shown, then each target is the one the app rode against, and the brake's deepest cut is in the ride's row.
  - key: gbw6
    text: Given two or three rides with watts per heartbeat, when the trend is shown, then the last ride is compared with the first, and it says fitter or less fit only from a change of 6 %.
  - key: h7b9
    text: Given four or more rides with watts per heartbeat, when the trend is shown, then the mean of the last two is compared with the mean of the first two, it says fitter or less fit only from a change of 4 %, and it gives the first and last time in target and work watts.
  - key: zv6b
    text: Given an export whose rides carry no comparison key or no work values, when a unit is asked for, then the answer says to open Capybara so that it exports again.
  - key: yfpz
    text: Given a coached athlete, when rides are asked for, then no ride is listed and a note says that coached athletes ride no rides in Capybara.
  - key: n6s3
    text: Given free rides and imported rides of the same name, when a unit is shown, then free rides form no unit and imported rides are only counted.
  - key: kd08
    text: Given compared rides whose work watts differ by more than 3 %, a last compared ride at RPE 9.5 or more, or one with two or more work intervals not in target, when the trend says fitter or less fit, then it carries a caveat of that kind; rides without any of these carry none.
packages:
  - { id: d3441c6d-7b45-4873-95e4-c6ea1b75a48c, version: n2:795a0037be68f9a8, title: MCP server for Claude Desktop }
verification-method: test
derives-from:
  - { id: 07e3a6e2-9096-472a-8152-374b0b302659, version: n2:ce60e228b3cc5168, title: Let Claude read my data without reading whole files }
---

The MCP server SHALL show, for one unit of [rides](reqseq:a9e28cfd-5c74-41f7-a9bd-c85f5d989127?version=n2:48072c22be67f31d) the athlete trained in Capybara, how each ride went against its plan, per ride and per series of work intervals. It SHALL say whether the athlete got fitter in that unit by the app's rule for watts per heartbeat. A unit is the rides with the app's comparison key, and a library template counts in its current version. Work intervals are the segments whose power target, before the athlete moved the efforts by hand, reaches 90 % of the hardest one's; a ride without them counts as a whole.
