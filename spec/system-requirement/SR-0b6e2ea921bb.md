---
id: 72e09fb7-c6bc-4eb3-ace8-0b6e2ea921bb
type: system-requirement
status: draft
title: Break the PDF into pages cleanly
requirement-type: functional
acceptance-criteria:
  - key: fdpy
    text: Given rows, when they are laid out, then they flow down a page with their spacing, an overflow starts a new page, spacing counts toward the break, and no input gives no pages.
  - key: vm80
    text: Given headings and rows kept together, when they are laid out, then a heading never strands at a page bottom, consecutive headings stay together, a run that cannot fit falls back to its single row, and an oversized row stands alone on a new page.
  - key: jng8
    text: Given a forced page break, when it is laid out, then it starts a new page even with room left, adds no empty page on the first row, and ends a run kept together.
packages:
  - { id: a43ef683-3f50-445f-a1e5-296ff065f883, version: n2:f1b43f9126803de4, title: PDF export }
verification-method: test
derives-from:
  - { id: 67315901-e1aa-40d7-9da5-b57a60bc7742, version: n2:68292c949007f68c, title: Have my block on paper }
---

The PDF SHALL break rows onto pages so that a heading never stands alone at the bottom of a page, rows that belong together stay together where they fit, and a forced page break starts a new page without leaving an empty one.
