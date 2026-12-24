---
id: 1f47f0d7-da44-4012-b07a-8eb4e849ed8e
type: system-requirement
status: draft
title: Accept lighter plan rows without RPE
requirement-type: functional
acceptance-criteria:
  - key: k4m2
    text: Given a plan whose squat begins with rows of 60 and 100 kg without RPE before its work sets, when it is checked, then it is valid, and a row without RPE reads and writes without RPE.
  - key: q3rh
    text: Given a main-lift row without RPE that has no kg, comes after a row with an RPE or is an AMRAP, when the plan is checked, then each is an error; a main-lift row with an RPE and a kg still is one too.
  - key: wsqs
    text: Given that valid plan, when it is imported, then the two rows keep their kg without RPE, the work sets keep no kg, the exercise copies its first work set for a set added in the gym, and the first work set counts no set before it.
packages:
  - { id: 124d743d-08f1-4de8-8ae2-92903f572f37, version: n2:48780ed73aa8a13c, title: Claude exchange - block plans }
verification-method: test
derives-from:
  - { id: 7191fcb1-acfc-422a-81f0-4a024a4d468b, version: n2:f8e217cb9dd944b8, title: Bring Claude's plan into the app safely }
---

The app SHALL accept a plan row without RPE as a lighter set, such as a ramp-up before the work sets. For a main lift or variation, such a row SHALL carry its weight in kg and SHALL come before every row of the exercise that has an RPE. The app SHALL keep that weight when it imports the row and SHALL not count the row among the sets before a later set.
