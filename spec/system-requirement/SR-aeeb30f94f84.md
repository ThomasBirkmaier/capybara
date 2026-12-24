---
id: 3e6f9f8d-3cc4-4a3b-a5d1-aeeb30f94f84
type: system-requirement
status: draft
title: Guide Claude to raise open points and coach
requirement-type: functional
acceptance-criteria:
  - key: nfpc
    text: Given the planning guide's core, when it is served, then it tells Claude to answer the question first and then raise at most two points of attention, even when something else was asked, and names the topic coach and the tool session_review.
  - key: vqr6
    text: Given the topic coach, when it is served, then it lays out reviewing a session and the weekly look back, each ending with a journal entry, and handles a missed session by its reason.
  - key: jt45
    text: Given an export without a focus, when focus is called, then its hint asks Claude to propose a focus and to save it only after the athlete's go.
packages:
  - { id: d3441c6d-7b45-4873-95e4-c6ea1b75a48c, version: n2:795a0037be68f9a8, title: MCP server for Claude Desktop }
verification-method: test
derives-from:
  - { id: dee6fe3d-7568-4d49-a56e-c12f483aa0ac, version: n2:883620415eabd2b2, title: Let Claude bring up what matters on its own }
---

The planning guide SHALL tell Claude to raise at most two open points after each answer, SHALL lay out how to review a session and the week with the journal, and SHALL have Claude propose a focus when none is set.
