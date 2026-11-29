---
id: 8b5aa5d6-aa34-4b58-8e0f-67e5ff8a1ef3
type: system-requirement
status: draft
title: Suggest the weight from 1RM and target RPE
requirement-type: functional
acceptance-criteria:
  - key: z94j
    text: Given a main lift with a 1RM, when a set is shown, then its suggested weight range comes from the 1RM, reps and target RPE, also per set when the sets differ.
  - key: cv9j
    text: Given a variation, when its range is worked out, then it uses the base lift's 1RM times the factor.
  - key: gx0k
    text: Given an exercise without a 1RM, an exercise added in the gym without planned sets, or a bodyweight + weight exercise, when a range is asked for, then there is none.
  - key: byp5
    text: Given two athlete profiles, when the range is worked out for the own profile, then the own profile's 1RM is used.
packages:
  - { id: 517ffd01-1331-4312-b758-e159745dcf07, version: n2:fb0ec387d004d0c9, title: Strength session }
verification-method: test
derives-from:
  - { id: 4282b496-c552-48d3-adb8-b2248f90f1ed, version: n2:4438352262ce29a9, title: Know which weight to put on the bar }
---

For a [Main lift](reqseq:9ac48207-c58c-41d2-9a00-78f2e9b40233?version=n2:19fed30978e9e1a2) or a [Variation](reqseq:b08f38c4-7037-4092-ad1d-139ad9bafd3f?version=n2:92db9b02877b2fd2), the app SHALL suggest a weight range for each set from the [1RM](reqseq:be102aad-8f56-4af8-b9b4-bd3855fe79e2?version=n2:0760fd9f9262399d), the planned reps and the target [RPE](reqseq:51da4d8a-6beb-445c-b560-0a3f3630a72e?version=n2:6355db8d7900b675); for a variation it SHALL use the main lift's 1RM times the variation's [1RM factor](reqseq:419007dc-949e-47d4-9132-55d61a8b8dad?version=n2:141b136cfaa1345f).
