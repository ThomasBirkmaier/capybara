---
id: a59864fc-1948-4fb7-8b0a-ce82d3eca6e2
type: system-requirement
status: draft
title: Learn a variation's 1RM factor
requirement-type: functional
acceptance-criteria:
  - key: pydd
    text: Given an entered factor that the sets contradict, when the factor is learned, then it moves to what the sets say and is proposed; a right factor stays and is never proposed.
  - key: m1v1
    text: Given fewer than six measured days or a difference within 3 % and one deviation, when proposals are checked, then none is made.
  - key: wywv
    text: Given a day before the base lift has an estimate, or sets outside the reliable range, when the factor is learned, then they teach nothing.
  - key: srvn
    text: Given a declined proposal, when proposals are checked again, then it comes back only once the learned factor moved by two steps.
  - key: v66d
    text: Given two athletes, when factors are learned, then each athlete's variations learn against their own base lift, in any import order.
packages:
  - { id: f336ac43-7dd1-4ca1-be56-972fcae88161, version: n2:bb7b103d859c0928, title: 1RM and learning the athlete }
verification-method: test
derives-from:
  - { id: 461b55f4-7c2e-4cdf-b90e-b64229af08e9, version: n2:1cd98c5789033036, title: Learn how I respond to load }
---

The app SHALL learn each [Variation](reqseq:b08f38c4-7037-4092-ad1d-139ad9bafd3f?version=n2:92db9b02877b2fd2)'s 1RM factor from its reliable sets against the base lift's estimate on the same day, and SHALL propose the learned factor only after six measured days when it differs by more than 3 % and one deviation from the entered one.
