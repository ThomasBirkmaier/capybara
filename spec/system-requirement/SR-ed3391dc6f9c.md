---
id: 866036d7-ba17-4be3-8455-ed3391dc6f9c
type: system-requirement
status: draft
title: Show an exercise's systemic load as a level
requirement-type: functional
acceptance-criteria:
  - key: x37m
    text: Given systemic loads of 1.0, 0.9, 0.85, 0.6, 0.45, 0.3, 0.2, 0.1 and 0.05, when their level is named, then they are very high, very high, high, high, moderate, moderate, low, low and very low, and a stored value a hair below a bound still reaches it.
packages:
  - { id: 017bb126-7161-41a3-b232-460ec5346145, version: n2:148d2f441a512987, title: Exercise catalog }
verification-method: test
derives-from:
  - { id: 0e1e76c6-0d17-4ea1-a804-88e6f727c734, version: n2:2c67e37fa4713ee6, title: See the strain of all my training together }
---

The app SHALL show a lifting exercise's systemic load read only on its page, with its value and one of five levels: very high from 0.9, high from 0.6, moderate from 0.3, low from 0.1, very low below.
