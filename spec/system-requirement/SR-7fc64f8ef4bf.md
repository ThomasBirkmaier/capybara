---
id: 47dccac9-491e-46a8-b1b8-7fc64f8ef4bf
type: system-requirement
status: draft
title: Hide the ride's controls by pulling the cards
requirement-type: functional
acceptance-criteria:
  - key: scj1
    text: Given a running ride with its controls shown, when the athlete pulls the cards at least 90 points past their top or their bottom edge and lets go, then the controls are hidden.
  - key: d699
    text: Given a running ride with its controls hidden, when the athlete pulls the cards at least 90 points past either edge and lets go, then the controls show again.
  - key: gp6f
    text: Given a pull of less than 90 points, or one taken back below 90 points before letting go, when the athlete lets go, then the controls stay as they were.
  - key: k0c7
    text: Given a pull, when it first reaches 90 points, then the app signals once that letting go will switch, and again only after the pull went back below 90 points.
  - key: v1x3
    text: Given the ride screen opens, or the ride has not started, has reached its end or is paused, or VoiceOver or Switch Control is on, when the screen is drawn, then the navigation bar, the device rings and Pause and Skip show.
  - key: tdv8
    text: Given a running ride with its controls hidden, when the screen is drawn, then the navigation bar, the device rings and Pause and Skip are hidden, and the field at the foot, a device problem, the form hint, the heart-rate brake, the heart-rate hold and Undo after a skip still show.
packages:
  - { id: f18ff03a-8c00-437b-a59d-e2bcbd4b7e04, version: n2:253b807e763d7a76, title: Riding on the trainer }
verification-method: test
derives-from:
  - { id: 777979a4-5051-43ee-9914-aeaf4a8d4d40, version: n2:d4b1a01048b8358e, title: See the ride screen calm and consistent }
---

On the ride screen the app SHALL hide the navigation bar, the device rings and the Pause and Skip buttons when the athlete pulls the cards at least 90 points past their top or bottom edge and lets go. The same pull SHALL show them again. The ride screen SHALL open with them shown. Before the start, at the ride's end, while the ride is paused and while VoiceOver or Switch Control is on, the app SHALL always show them. The field at the foot (the next segment and the efforts, or a free ride's trainer settings), hints that need an answer and device problems SHALL stay visible while the controls are hidden.
