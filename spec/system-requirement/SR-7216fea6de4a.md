---
id: 9911737d-10c9-4e4a-8534-7216fea6de4a
type: system-requirement
status: draft
title: Let old notebook entries stop counting
requirement-type: functional
acceptance-criteria:
  - key: yfyx
    text: Given an open complaint with a recheck day, when its state is read on the day before, on the recheck day and 28 days after it, then it is current, unconfirmed and lapsed in turn; a resolved complaint is resolved on every day.
  - key: nhss
    text: Given an open complaint without a recheck day or with one that is no real date, when its recheck day is read, then it is the day 28 days after the complaint's last change in the athlete's calendar, also across a change to summer time.
  - key: tftz
    text: Given a complaint resolved on a day, when the current view is taken 27 and 28 days later, then the complaint is in it on the first day and left out on the second; without a resolved date its last change counts.
  - key: dycq
    text: Given agreements and decisions with and without an end day, when the current view is taken, then those whose end day has passed are left out and the others stay, and an end day of today still counts.
  - key: rs90
    text: Given journal entries over several months, when the current view is taken, then it holds the entries of the last 56 days, or those from a given first day, and the week and the preferences always stay.
  - key: j0hb
    text: Given open complaints, when the unconfirmed and the recently lapsed ones are asked for, then the first are those from their recheck day on that haven't lapsed and the second those lapsed less than 28 days ago; the newest journal day is found in all entries or in those of one kind.
packages:
  - { id: fff5e56a-9fa2-4fe8-9ac2-3e5cbe2453d1, version: n2:265310a2ff97e24a, title: Athletes and coach notes }
verification-method: test
derives-from:
  - { id: 0b89b9e0-c9e6-42d3-96e6-59829ea95bcb, version: n2:2ab2f445f7a49abf, title: Old notes about me stop counting by themselves }
---

The [coach notes](reqseq:450441e6-098a-4fb1-9b49-d7014d8eafb8?version=n2:ece90c993efd5435) SHALL count an open complaint as unconfirmed from its recheck day on and SHALL stop counting it 28 days later. A complaint without a recheck day SHALL be rechecked 28 days after its last change. A resolved complaint SHALL stay in view for 28 days after it was resolved. An agreement or a decision SHALL stop counting after its end day. The journal's default view SHALL hold its last 56 days.
