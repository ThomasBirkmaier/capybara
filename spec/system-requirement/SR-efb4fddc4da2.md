---
id: 9f77052c-21d0-4a91-8730-efb4fddc4da2
type: system-requirement
status: draft
title: Count hard sets per muscle group and week
requirement-type: functional
acceptance-criteria:
  - key: bgv4
    text: Given planned sets of any load, when hard sets are counted per muscle, then only sets at RPE 7 or more count, each as 1 for the exercise's direct muscles and 0.5 for its other muscles with a share of at least 15 %, as a mean over the weeks in range.
  - key: hdxs
    text: Given logged sets, when done hard sets are counted, then the logged RPE counts, else the planned one, over the weeks trained.
packages:
  - { id: a7d70f5c-a953-4712-bee0-6b653ae97954, version: n2:b6fe06b2985767bc, title: Progress and statistics }
verification-method: test
derives-from:
  - { id: 077ad7e9-bbce-4704-84bb-66c3d1ee54ed, version: n2:90925253757bc4f6, title: See where my training volume goes }
---

The app SHALL count hard sets, sets at RPE 7 or more, per muscle group as a mean per week, planned or done, counting a set fully for the exercise's direct muscles and half for its other muscles with a share of at least 15 %.
