---
id: 0b0ae37c-1816-47ee-9d0c-d750a5e64bfc
type: system-requirement
status: draft
title: Open the privacy policy from About
requirement-type: functional
acceptance-criteria:
  - key: mm11
    text: Given Settings › About is open, when the athlete looks at the list, then a row labelled "Privacy policy" is shown that the athlete can tap.
  - key: dsyj
    text: Given the address the row "Privacy policy" opens, when it is read, then it is https://thomasbirkmaier.github.io/capybara-web/privacy.html, an HTTPS address without query or fragment.
verification-method: test
derives-from:
  - { id: e8e2cf38-8f08-42e0-8948-12d07876555b, version: n2:680460b345649d0f, title: Know how the app handles my data }
packages:
  - { id: 7a592343-d94d-49f2-bfaf-f633f095d055, version: n2:981071a65df1090e, title: "Units, numbers and look" }
---

The app SHALL show a row "Privacy policy" in Settings › About. Tapping it SHALL open the privacy policy on the product page (https://thomasbirkmaier.github.io/capybara-web/privacy.html) in the browser. The app SHALL send nothing to that page beyond opening it.
