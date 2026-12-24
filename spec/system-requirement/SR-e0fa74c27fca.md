---
id: aa278833-4dc2-4987-9b31-e0fa74c27fca
type: system-requirement
status: draft
title: Choose one of five color schemes
rationale: Applying a scheme builds the screens anew. During a ride that would close the ride screen and let go of the trainer, so the choice waits for the end of the session.
requirement-type: functional
acceptance-criteria:
  - key: zqqn
    text: Given no stored scheme or a stored name the app does not know, when the app reads the scheme, then it is Lavender.
  - key: gvcq
    text: Given the athlete picked Fjord, when the app starts again and reads the stored scheme, then it is Fjord.
  - key: x8sz
    text: Given Settings › Appearance, when it lists the schemes, then it offers Lavender, Graphite, Fjord, Moss and Ember in this order.
  - key: y92f
    text: Given each of the five schemes in light and in dark mode, when the contrast is measured, then accent text, secondary text and text on the primary button each reach at least 4.5:1 on a card, secondary text at least 4.5:1 on the ground and on a tile inside a card, and text on the accent color at least 4.5:1 on it.
  - key: rpm0
    text: Given the five schemes, when the zone colors Z1 to Z7 are read in light and in dark mode, then each zone has the same color in every scheme.
  - key: ffkk
    text: Given a strength session or a ride is open, a session screen is shown or a screen holds the ride devices, when the athlete opens Appearance, then no scheme can be picked.
  - key: wphs
    text: Given the athlete picked another scheme and no session is open, when Settings closes, then the app applies it; a scheme that is already applied changes nothing.
  - key: rpxr
    text: Given each of the five schemes in light and in dark mode, when the strength and the ride color are measured on a card, then each reaches at least 3:1.
  - key: kdjj
    text: Given Increase Contrast is on in iOS, when the app resolves a scheme in light or dark mode, then chevrons and other quiet marks take the secondary text color, separators and card edges are twice as strong, and every other color stays as it is.
  - key: fjhm
    text: Given each of the five schemes in light and in dark mode, when the color of toolbar buttons, links and the chosen tab is measured, then it reaches at least 4.5:1 on the ground, on a card and on a tile inside a card.
packages:
  - { id: 7a592343-d94d-49f2-bfaf-f633f095d055, version: n2:981071a65df1090e, title: "Units, numbers and look" }
verification-method: test
derives-from:
  - { id: 449c2b5b-49f2-48a0-b2dd-0e6595b1fb69, version: n2:51bbb9b43d684a82, title: Pick colors I like }
---

The app SHALL let the athlete choose the color scheme in Settings › Appearance from Lavender, Graphite, Fjord, Moss and Ember. Lavender SHALL be the scheme of a new install. The app SHALL keep the choice on the device across restarts, apart from the training data and the backup. In every scheme, in light and dark mode, the app SHALL show text on cards, on the tiles inside them, on the ground and on the accent color with a contrast of at least 4.5:1, and the strength and ride colors of charts and marks with a contrast of at least 3:1 on a card. With Increase Contrast turned on in iOS, the app SHALL draw quiet marks in the secondary text color and separators and card edges twice as strong. The app SHALL show the heart-rate and power zones in the same colors in every scheme. The app SHALL not let the athlete pick a scheme while a strength session or a ride is open. The app SHALL apply a picked scheme when Settings closes.
