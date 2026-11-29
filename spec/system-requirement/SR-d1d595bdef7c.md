---
id: 9faf9555-67ad-4a3d-988a-d1d595bdef7c
type: system-requirement
status: draft
title: Lead to the next exercise
requirement-type: functional
acceptance-criteria:
  - key: ngbc
    text: Given the athlete leaves an open exercise, when they switch, then it is remembered; leaving a finished one, tapping the current one or having none current changes nothing, and switching to the remembered one clears it.
  - key: md54
    text: Given an exercise is finished, when the next one is chosen, then it is the remembered one, else the next open one in plan order, wrapping to an earlier one; a finished memory is ignored and with nothing open there is none.
  - key: yphb
    text: Given open exercises, when the queue of what comes next is shown, then it leaves out the current and the remembered one, and a finished memory is neither shown nor hidden.
packages:
  - { id: 6d1ba678-d34d-4383-9dae-44381b789a11, version: n2:7aadbb60d2b4db81, title: "Today, training load and focus" }
verification-method: test
derives-from:
  - { id: 9f7e3e76-c764-4550-9d66-99ceaea945db, version: n2:507e14859b5a0e0a, title: Be guided through a training day }
---

During a strength day the app SHALL remember an open exercise the athlete leaves for another one, SHALL go back to it when the other is finished, and otherwise SHALL go to the next open exercise in plan order, wrapping around to earlier open ones.
