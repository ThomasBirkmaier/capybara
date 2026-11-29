---
id: e25ea76f-1b4b-4b55-b37a-da7e30bd34a2
type: system-requirement
status: draft
title: Split tonnage by muscle group
requirement-type: functional
acceptance-criteria:
  - key: shjw
    text: Given planned sets, when tonnage is worked out, then a set with a weight counts reps times weight, a main lift uses the middle of its weight range from the 1RM valid on that day, and extras that are only logged add nothing.
  - key: w843
    text: Given an exercise with muscle shares, when it is split, then the shares are normalised, groups are sorted heaviest first, exercises without shares go to the last bucket, and unknown shares survive a round trip.
  - key: bfv8
    text: Given holds and bodyweight exercises, when tonnage is worked out, then they carry none and appear only through their strain, if any.
  - key: rj9g
    text: Given logged sets, when the done tonnage is worked out, then only done sets count, extra sets count too, a substitute counts for its own groups, and without logs there is nothing.
  - key: t94n
    text: Given a group's exercises, when its contributions are listed, then an exercise split over two groups appears in both, they sort heaviest first and by name, each with its share, and an empty group lists nothing.
packages:
  - { id: a7d70f5c-a953-4712-bee0-6b653ae97954, version: n2:b6fe06b2985767bc, title: Progress and statistics }
verification-method: test
derives-from:
  - { id: 077ad7e9-bbce-4704-84bb-66c3d1ee54ed, version: n2:90925253757bc4f6, title: See where my training volume goes }
---

The app SHALL split each exercise's [Tonnage](reqseq:46997b67-1f96-488f-a192-140969b3caca?version=n2:5339c0e4dc909c40), planned or done, over its muscle groups by their shares, and SHALL list exercises without groups in a separate "No group" bucket.
