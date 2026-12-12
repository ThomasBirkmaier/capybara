# Capybara Design Overhaul — Phase 1: Audit & Design-Language Spec

*Deliverable for issue #172 (Phase 1 of #168). Written by Fable from the repo source and the
51-screenshot gallery in `docs/assets/#168` (iPhone 17 Pro Max, dark + light, Dynamic Type
AX3/AX5) — that gallery is untracked working material (`.gitignore`'s `docs/assets/#*/`), not
part of the repo; only this spec is checked in. No code changes — this document feeds the Phase 2
curation gate in #168.*

> **Phase 2 curation — decided 2026-07-09.** All 13 gate decisions in §6 were taken:
> 11 approved as proposed, two amended — **#1** approved with the calibration
> *“loud, not too loud”* (see §1 move 1), **#7** amended: completed set rows keep the
> dimming *and* gain the check mark (see §3 S0-1). Phase 3 (#173) is unblocked; this
> spec, as amended, is the binding design language.

---

## 0. How to read this

- **§1** names the design direction and what already works (keep-list).
- **§2** is the token spec — the future `CapyTheme` surface, one decision per table.
- **§3** is the per-screen usability critique, ranked by severity (S0 = breaks use → S3 = polish).
- **§4** is the onboarding & discoverability assessment.
- **§5** resolves the scope fork and maps findings to the in-flight functional issues.
- **§6** is the Phase 2 gate: the concrete decisions to approve, reject, or amend.

Everything is judged against the north star (#172): keep Capybara's identity, reach
award-level calm beauty, excellent discoverability with at most a minimal onboarding,
never intrusive or pushy. Existing training apps were used only as anti-patterns.

---

## 1. Direction: “Quiet gallery, loud numbers”

Capybara's restraint is real and worth protecting: near-black lilac surfaces, one
disciplined purple→pink gradient, rounded cards, no gamification. What keeps it from
award level is not the palette — it's that **nothing on screen is allowed to be
beautiful on purpose**. Every screen is the same two surface tones in the same rounded
rectangles with default system type. The design is coherent but mute.

The proposed direction, in one sentence: **calm, near-monochrome lilac rooms in which
the numbers — the athlete's actual work — are the only loud thing.**

Five moves carry the whole overhaul:

1. **Numbers as heroes.** Weights, reps, 1RMs, tonnage set in large **SF Rounded,
   monospaced-digit** numerals. A strength app's most emotional object is `172,5 kg` —
   today it renders in the same `.body` as a footnote. This is the single biggest
   beauty lever and it costs one type token.
   *Curated calibration: “loud, not too loud.”* Numbers stand out through the rounded
   design, weight and monospacing — not through maximal size. Their loudness is
   relative to a quiet room: `numXL` stays reserved for the celebration and a single
   hero KPI per screen; everything else uses `numL`/`num`. If a layout only works
   because a number is huge, the layout is wrong.
   *(#212 aligned the celebration with this: its bespoke 54 pt gold numeral is now `numXL`.)*
2. **A gradient budget.** The purple→pink signature appears **once per screen** — on
   the one thing that matters (Start hero, active set outline, Finish, PR button).
   Today it leaks into avatars, dots, badges, icons; rarity is what makes jewelry.
3. **Ambient depth instead of flat black.** A barely-there radial lilac wash behind
   each screen's top region (dark *and* light), cards elevated by surface tint
   (+4 % white in dark) rather than invisible shadows. The room gets air; nothing shouts.
4. **One icon language.** Single-tint SF Symbols on quiet circular/rounded tiles, tinted
   from a defined ramp (per exercise kind / per destination). Today: blue here, pink
   there, orange squares in Settings, multicolor figures in cards — friendly but noisy.
5. **Motion as physics, not decoration.** The snap/focus card stack is already the
   right instinct. Standardize on two springs + one celebration curve, honor Reduce
   Motion, and let confetti remain the app's only loud moment.
   *(Superseded by #212: the loud-moment exception is withdrawn — confetti is removed
   and the celebration follows the calm language like everything else.)*

### Keep-list (explicitly protected)

- The dark lilac identity, card shape (20 pt continuous), chip shape (12 pt).
- ~~Focus mode in training & day planner (one editable card, rest dimmed)~~ — withdrawn
  in #806: card lists scroll freely like any iOS list, since snapping uneven cards one at a
  time never felt native.
- The PR celebration: practical (“Adopt new record” writes the 1RM), joyful, skippable —
  celebration without streak-pressure. Keep, refine. *(#212 resolved “refine”: confetti,
  gold glow and the oversized numeral dropped — the adopt/decline card, gain capsule and
  success haptic stay, restyled to the calm card language.)*
- Bottom-anchored search in pickers (one-handed reach, matches iOS 26 idiom).
- Info footnotes under settings rows; confirmation dialogs for destructive acts.
- The a11y groundwork: named accessibility actions on swipe rows, labeled stepper
  chevrons, AX-size opt-outs of `minimumScaleFactor`.
- Monospaced digits everywhere values tick.

---

## 2. Token spec — the future `CapyTheme`

Today `CapyTheme` is 5 colors + 3 metrics. The spec below is the complete surface
Phase 3 (#173) should encode. Names are suggestions; semantics are the decision.

### 2.1 Type roles (all mapped to Dynamic Type text styles — never fixed sizes)

| Token | Base style + design | Usage |
|---|---|---|
| `display` | `.largeTitle` bold | Tab-root titles (Start greeting name, Planning, History, Settings) |
| `screenTitle` | `.title3` semibold | Pushed/sheet screen titles (inline nav) |
| `cardTitle` | `.headline` semibold | Exercise/card headers |
| `body` | `.body` | Prose, row labels |
| `label` | `.subheadline` medium | Secondary row text, chips |
| `caption` | `.caption` medium | Footnotes, tile captions |
| `overline` | `.caption2` semibold, uppercase, +0.6 tracking | Column headers (Weight/Reps/RPE), section eyebrows |
| `numXL` | `.largeTitle` bold, **rounded**, monospaced digits | 1RM celebration, hero KPI |
| `numL` | `.title2` bold, rounded, monospaced digits | Active set value, KPI tiles, 1RM entries |
| `num` | `.body` semibold, rounded, monospaced digits | Set-row values, list values |

*#212: the celebration now uses `numXL` exactly as specified here (it shipped Phase 4 with a
bespoke 54 pt gold numeral instead).*

Rationale: rounded numerals give the warmth the brand's paw/capybara identity promises,
without a custom font (SF Rounded ships with the system, full Dynamic Type support).
Text stays SF Pro — calm, native.

**AX rule (token-level, not per-screen):** every multi-column layout must declare its
accessibility reflow (see §3 S0-2). Components read `dynamicTypeSize.isAccessibilitySize`
and switch to a vertical single-column arrangement — never `minimumScaleFactor` below 1
at AX sizes (KPITile already does this correctly; make it the norm).

### 2.2 Spacing, radius, layout

| Token | Value | Notes |
|---|---|---|
| `space4 … space32` | 4, 8, 12, 16, 20, 24, 32 | The only allowed paddings/gaps |
| `screenMargin` | 20 | Horizontal screen inset |
| `cardPadding` | 16 | Exists — keep |
| `cardGap` | 16 | Between cards |
| `sectionGap` | 24 | Between logical sections |
| `rowGap` | 12 | Inside cards |
| `radiusCard` | 20 | Classic card (`CapyCardStyle.classic`), kept by the ride screens |
| `radiusCardRim` | 22 | Ride-style card (`CapyCardStyle.rim`, the `CapyCard` default since #525) |
| `iconBadge` | 28 | Round tinted icon badge (#525) |
| `radiusControl` | 14 | Buttons, input surfaces |
| `radiusChip` | 12 | Exists — keep |
| `minTarget` | 44×44 pt | Hard floor for anything tappable (S0-1 violates it today) |

### 2.3 Semantic color roles (adaptive light/dark, asset-catalog backed)

| Role | Today | Spec |
|---|---|---|
| `bg` | `CapyBackground` | Keep, plus optional `bgWash` radial lilac (≤ 6 % alpha) |
| `sheet` | `CapySheet` | Training-sheet surface tier (issue #191) — dark only, one step above `bg`; identical to `bg` in light |
| `surface` | `CapyCard` | Keep |
| `surfaceRaised` | `CapyCardSecondary` | Keep (chips, tiles) |
| `accent` | `CapyPurple` | Interactive tint, selected states |
| `accentAlt` | `CapyPink` | Value highlights only (chip accents, Next badge) |
| `gradient` | purple→pink | **Budget: one element per screen** |
| `success` | ad-hoc greens | One brand-tuned mint for completed/PR-positive |
| `destructive` | system red | Keep system red |
| `separator` | ad-hoc | Primary label at 8 % (dark) / 10 % (light) |
| — | stray blues (iteration icon, View-block tile) | **Delete blue from the app**; those icons take `accent` |
| `caution` | — | #525: the ride's zone-4 yellow; hint bands, "stalled" tags. As text use `cautionText` (amber in light mode) |
| `deload` | — | #525: the ride's zone-2 blue, the one blue that stays: deload weeks in strips, never interaction |

Muscle-group and exercise-kind palettes stay in `MuscleGroup+UI` / `ExerciseKind+UI`
but get re-derived from one ramp (same saturation/lightness band around the brand hues)
so the Sankey, editor sliders and kind icons feel like one family.

### 2.4 Elevation

| Level | Light | Dark |
|---|---|---|
| `e0` flat | none | none |
| `e1` card | **no shadow** (#803) | **no shadow; surface +4 % white tint** |
| `e2` overlay (menus, celebration, dialogs) | shadow 18 % / r24 / y8 | surface +8 % white tint + shadow 40 % |

Today's single shadow is invisible on the near-black background — dark mode has *no*
depth. Tinted elevation fixes it without brightening the room.

**Issue #191 amendment — black-anchored dark tier ramp.** The dark
ramp is re-anchored to near-black so each tier is a deliberate step up rather than a random
value: `bg #050508` → `sheet #101018` (the new training-sheet surface tier, dark only — the
full-height session sheet reads as its own layer over the dimmed root) → `card #1A1B26` →
`raised #262736`. Light values are untouched throughout (`sheet` is identical to `bg` in
light — the tier only exists in the dark ramp).

**Issue #803: cards are flat.** No card casts a shadow (light) or carries a rim light, bloom
or focus tint (dark); the `CardLift` shadow/glow recipe of #184/#191 is gone. Animating the blur
of two whole cards on every focus change made scrolling the card stack stutter, and the glow
was not wanted. Cards separate from the background by their surface colour. Only `e2`
overlays keep a shadow.

**Issue #806: card lists scroll freely.** The snap-card stack (one card in focus, the others
dimmed, one card per swipe) is gone from the finished-session view and the day planner. Both
are a plain `ScrollView` with a `LazyVStack` of full-height cards; the day planner moves an
exercise with "Move up"/"Move down" in the name's touch-and-hold menu in edit mode.

### 2.5 Motion

| Token | Curve | Usage |
|---|---|---|
| `tap` | `.snappy(duration: 0.2)` | Control state changes, chips, steppers |
| `move` | `.spring(response: 0.35, dampingFraction: 0.85)` | Programmatic scroll jumps, row insert/delete, sheet content |
| `celebrate` | `.bouncy` → `.spring(response: 0.4, dampingFraction: 0.85)` (#212) | PR overlay **only** |
| `introOutline` | `.timingCurve(0.65, 0, 0.35, 1, duration: 0.92)` | Launch intro (#641): the icon's line draws in, from 0 s |
| `introBar(index:)` | `.spring(response: 0.64, dampingFraction: 0.78)`, delay 0.40 / 0.52 / 0.64 s | Launch intro: the three bars grow from the ground line |
| `introFace` | `.easeOut(duration: 0.28)`, delay 0.68 s | Launch intro: eye and nose fade in |
| `introMarkExit` / `introVeil` | `.easeIn(0.36)` / `.easeOut(0.40)`, delay `introExitStart` 1.24 s | Launch intro: the mark grows 8 % and fades; the surface fades over Today |
| `introRise(index:)` | `.spring(response: 0.9, dampingFraction: 0.9)` + 0.4 s linear fade, 120 ms stagger from 1.24 s | Launch intro: Today's header, sessions and "This week" rise 16 pt into place |

The launch intro plays only on a cold start, at half the designed speed (Thomas, #641), as an
overlay that never blocks the app. Its mark is the app icon's line, measured from the icon
(`CapybaraMarkGeometry`), in the icon's blue → `accent` → `accentAlt` gradient, 168 pt wide,
glowing only in dark mode. The launch screen is `CapyBackground`, so the hand-off has no colour
jump. Reduce Motion: the finished mark holds 0.25 s, then the surface fades linearly in 0.25 s.

Reduce Motion: `move`/`celebrate` degrade to opacity crossfades; confetti is skipped
entirely (currently it isn't). *(#212 removed confetti altogether and retuned `celebrate`
to the gentle spring above — the celebration no longer bounces.)*

### 2.5a Ride-style building blocks (#525)

The ride screens (#447) set the look the whole app follows. Their recipes are shared
building blocks in `CapybaraIOS/DesignSystem/`; the ride keeps its exact pixels (its cards pin
`CapyCardStyle.classic`, its type uses the §2.1 roles, which are unchanged).

| Block | Spec |
|---|---|
| Type | `capyRoundedType()` on a screen root renders every role in SF Rounded with tabular digits. New heavy roles: `capyTabTitle` (`.largeTitle`, 34 pt), `capySectionTitle` (`.title2`, 22 pt), `capyCardHeading` (`.headline`, 17 pt), `capyTag` (`.caption`, 12 pt). |
| Card | `CapyCard` default `.rim`: radius 22, flat `surface`, no shadow or rim light (#803). |
| Icon badge | `CapyIconBadge`: 28 pt circle, tint at 16 %, 14 pt semibold symbol in tint. Replaces square icon tiles. |
| Tag | `CapyTag`: capsule, `capyTag` text in tint on tint 16 %, optional status dot. `CapyChip` stays the neutral grey chip. |
| Filter chip | `CapyFilterChip`: the ride library filter — capsule, min height 32, accent on accent 24 % when selected, secondary on `surface` otherwise. |
| Tab header (#572) | `CapyTabHeader` on all four tab roots (Today, Plan, Ride, Progress): the root hides its navigation bar; date line `.subheadline` semibold secondary over `capyTabTitle`, 12 pt from the top. The Settings gear lives only on Today, as a 44 pt glass circle (`SettingsHeaderButton`). Tab roots have no toolbar buttons. Next to the ride library's filter chips a sort chip steps A–Z → time ↑ → time ↓. |
| Profile strip | `CapyStrip` tokens (radius 3, gap 3, done accent 55 %, open `surfaceRaised`, current primary, deload `deload` 55 %) shared with `RideProfileStrip`. `CapyStepStrip`: equal-width steps, height ∝ level (floor 20 %), current step breathes; 64 × 28 in lists, full width in cards. |
| Hint band | `CapyHintBand`: `caution` at 10 %, radius 22, title in `cautionText` (the yellow in dark mode, amber #8A6200 in light mode for AA contrast), message, accept (yellow capsule) and decline (raised capsule) buttons, ≥ 44 pt. Inserted with `.transition(.capyHint(reduceMotion:))`. |
| Motion | `capyBreathe` (opacity 1 ↔ 0.55, 3.2 s per breath), `capyPulse` (ring around a live dot, 2 s), `capyDrawIn` (leading-edge reveal, 1.4 s), `capyGrowIn` (bars grow from their base, spring 0.7 s, 50 ms stagger). Under Reduce Motion each shows its static end state. |
| Charts (#527) | `StatsChartCard`: rim surface, `capyCardHeading` title, optional context on the right. `StatsChartStyle`: dashed 0.5 pt gridlines in `separator`, axis labels `.caption2` bold, plan corridor `accent` 16 %, muted mini-chart line `rgba(235,235,245,.45)`; the latest logged value is a pulsing dot; the plot draws in via `statsChartMotion()`. Every chart of values over days, sessions or a finished ride reads its values under the finger the same way (#865; the live ride's card graphs, #932, are glanced at, not read): `.chartReadout` (Swift Charts) or `.canvasReadout` (Canvas) — touch and hold, a 1 pt rule at the nearest point, an 8 pt dot per line ringed in `surface`, a `raised` box with a hairline at the top of the plot beside the rule; no shadow, no animation, gone when the finger lifts. Ranges are `CapyFilterChip`s, not segmented pickers. Share bars: 6 pt track, accent fill growing in from the leading edge. |
| Training (#526) | Header clock `.title3` heavy rounded with a pulsing accent live dot while it runs; stats as small chips. Exercise cards `.rim` (the stack's lift uses `radiusCardRim`), `CapyIconBadge` + `capyCardHeading`, a `CapyStepStrip` of the sets across the full card width (no e1RM sparkline, #801). Set values `.title3` heavy; the next set has a 12 % accent fill with a breathing accent edge (no gradient), logged sets a green check, later sets 50 %. Collapsed cards: mini strip or a green "Done" tag. Rest card: blue (`deload`) progress ring, time `.title` heavy. |
| Other screens (#528) | Card and sheet headings outside the ride use `capyCardHeading` (Today, Plan, the calendar sheet, Claude previews, statistics; ride planning keeps its roles). Rows that name an exercise or device lead with a `CapyIconBadge` in the kind's tint (plan cards, exercise picker and library rows, 1RM candidates, the exercise editor's name row, Settings and Devices). The new-max card uses `capySectionTitle`, a heavy rounded number and a tag-style gain chip. |

One gradient per screen stays the rule.

### 2.6 Control vocabulary (one grammar for the whole app)

| Control | Spec |
|---|---|
| **Primary action** | Gradient capsule, one per screen (Start hero, Finish, Save-equivalents in sheets stay text buttons) |
| **Secondary action** | Capsule, `accent` 12 % fill, `accent` label (today's Skip/Reopen style — keep) |
| **Inline add** (Add set / Add exercise) | The dashed capsule stays — it's become identity — but it is *the only* dashed element and always uses `accent` |
| **Tertiary/new-item** (“New iteration”) | Migrates to the dashed inline-add style; no bare text buttons for creation |
| **Value stepper** | See S0-1 redesign: whole-cell targets ≥ 44 pt, visible ± affordances, drag preserved as accelerator |

---

## 3. Per-screen critique, ranked by severity

Severity: **S0** breaks use for some users/contexts · **S1** major friction on a
high-traffic path · **S2** inconsistency that erodes quality/trust · **S3** polish.

### Summary table

| # | Sev | Screen | Finding |
|---|---|---|---|
| 1 | **S0** | Training set row | Stepper chevrons ≈ 15 pt targets; drag & long-press invisible; bare “—” target column ambiguous |
| 2 | **S0** | Training header / set table / Start (AX) | Layout collapses at AX3–AX5: KPI tiles wrap letter-by-letter (“Tim e / Iter-atio n / Ton nag e”), Start pill becomes a circle with wrapped “St ar t”, column headers shear |
| 3 | **S0** | Planning (concepts) | “Cycle”, “Iterations 4×”, “Materialize” are engineer terms; the app's central planning act is not understandable without them |
| 4 | **S1** | Start | Two identical action cards compete; primary action not dominant; W1/W2 dot grid cryptic (no block name, no “next” info, bare M/W/F letters) |
| 5 | **S1** | Training exercise card | Chip row (“1 sets · 8 reps · Target RPE 8”) is redundant with the table below, wrong grammar (“1 sets”), repeated on every card |
| 6 | **S1** | Training header | Skip (secondary) sits directly beside Finish (primary gradient) at equal size — misfinish risk mid-workout |
| 7 | **S1** | Session table | Planned-vs-done state is opacity-only (0.5); “—” placeholders read as data; per-card column headers repeat |
| 8 | **S2** | App-wide | Creation actions use three grammars: dashed capsule (Add set), text button (New iteration), filled card (New block) |
| 9 | **S2** | App-wide | Color drift: stray blue icons, arbitrary Settings tile colors (orange/purple/pink), green figures — no role system |
| 10 | **S2** | Dark mode | e1 shadow invisible → all cards optically flat on black |
| 11 | **S2** | Light mode | Washed lavender bg + white cards reads generic; brand disappears (gradient elements are the only signal) |
| 12 | **S2** | Plan day (empty) | Barren: one dashed button in a void; no guidance what a day should contain |
| 13 | **S2** | Cycle settings sheet | Progression types unexplained (“More weight/sets/reps” — how much? when?); sheet names the model, not the outcome |
| 14 | **S2** | Block days list | ⊘ status icons ambiguous (skipped? closed?); “No exercises” rows dominate young blocks |
| 15 | **S2** | 1RM screens | History list is one bare row + footnote; new-entry stepper heavy for far values (keypad path hidden behind long-press) |
| 16 | **S3** | Start | Greeting block (“👋 Welcome back … Ready for your next workout?”) is filler copy; emoji in UI text; paw avatar has no evident function |
| 17 | **S3** | Tonnage Sankey | Range-picker menu rows unlabeled; muscle colors not from one ramp |
| 18 | **S3** | Celebration | Confetti ignores Reduce Motion; overlay light-only styling in dark sessions *(#212 resolved this — confetti removed, overlay restyled to the calm card language in both modes)* |
| 19 | **S3** | Pickers | Category counts right-aligned like values (“226”) — fine, but rows lack kind tint continuity |
| 20 | **S3** | History (empty) | Good copy; icon could carry brand tint instead of grey |

### S0-1 — The set row (flagship, redesign in Phase 4 first)

Observed (dark/light active session): each value cell is a ~9 pt chevron above and below
a `.body` number; the actual increments happen via an invisible vertical drag or the
chevron micro-targets; exact entry hides behind an undocumented long-press (weight
only). The left columns are `Suggestion` (“72,5–75”) and a **bare “—”** (target weight,
empty for planned exercises) — two greyed columns before the first editable value, and
the em dash is indistinguishable from “no data yet” placeholders in untouched rows.

Direction for the redesign (A-level, detailed proposal happens in Phase 4 against the
post-#46 measurement model):

- **One row = one horizontal sentence:** `target → done` reading direction.
  Merge `Suggestion` and target weight into a single quiet “Target” cell
  (“72,5–75 kg”); never render a bare “—” column.
- **Value cells become real buttons:** full-height ≥ 44 pt tap surfaces set in `numL`
  rounded numerals. Tap = focus + visible `−`/`+` flanks appear on the active row;
  drag stays as the power-user accelerator; long-press keypad stays and gains a
  first-use hint (§4).
- **Done-state (as amended in Phase 2):** completed rows get a leading mint check
  **and keep the dimming** — the check states “done”, the reduced opacity keeps the
  eye on the active row. Upcoming rows use `tertiary` text without dashes.
- Column headers become `overline` tokens rendered **once** per card, aligned to the
  cells (already width-synced via `SetColumnWidth` — keep that mechanism).
- Leave room for #44's play control in the `.time` middle cell and #53's unit-aware
  labels (the cell reads a format token, never a hardcoded “kg”).

### S0-2 — Accessibility reflow

At AX3 the session header tiles already shear; at AX5 the app is unusable (see
`training--session--active-dynamic-type-ax5-light.png`). One rule fixes it structurally:
**every horizontal value arrangement (KPI tile row, set row, Start action cards' inner
HStacks, header buttons) must define an `isAccessibilitySize` variant that stacks
vertically at full width.** The set row becomes a small vertical card per set (Target /
value / reps / RPE as labeled lines); the three KPI tiles become three full-width rows;
Skip/Finish stack. This is a component contract, so it belongs in Phase 3's shared
components, not per-screen patches.

### S0-3 — Terminology

“Cycle settings…”, “Iterations 4×”, “Materialize expands them”, “New iteration” — the
planning model leaks its implementation into the UI. Proposal (copy-only; the data
model keeps its names):

| Today | Proposal |
|---|---|
| Cycle (W1, W2) | **Week pattern** (or simply the week name) |
| Iterations 4× | **Repeats 4 weeks** |
| Materialize | **Expand into weeks** (button: “Expand now”) |
| New iteration | **Add week** |

Validate exact wording with the owner (German localization pending); the decision here
is *that* user-facing planning language describes weeks and repetition, not CS verbs.

### S1-4 — Start

- **Hero:** one gradient card “Start training” with the *content* of the next session
  (weekday + date, exercise count, first lift) — the only gradient on the screen.
  “View current block” becomes a quiet secondary row (or the tap target of the
  progress module itself).
- **Progress module:** replace the bare W1/W2 dot columns with a named block header
  (“Test · Week 1 of 2”), a horizontal week strip with day dots sized ≥ 10 pt,
  today/next clearly marked, and the existing rule-explaining taps preserved.
  The dot grid's *idea* (whole block at a glance) is good — it lacks labels, not merit.
- Greeting slims to the name (`display`) — the wave emoji and “Ready for…” filler go;
  the freed space breathes (calm ≠ empty chatter).
- Coordinate with #48: the module header doubles as the two-open-blocks picker later.

### S1-5 / S1-7 — Exercise card noise

Drop the per-card chip row entirely; the table already states sets/reps/RPE, and the
target RPE belongs in the RPE column header cell (“RPE ・target 8”). What remains above
the table: kind icon + name + “Set 2 of 5”. One line, calm.

### S1-6 — Skip/Finish

Finish keeps the gradient; Skip moves into the header's overflow (⋯) or becomes a
text-weight action at the leading edge — never an equal-weight twin beside the primary.
(Skip is a rare, considered act — closing a missed day — not a per-session toggle.)

### S2 items (8–15) — one-line resolutions

8. One creation grammar per §2.6. 9. Color roles per §2.3. 10–11. Elevation & wash per
§2.3/2.4. 12. Empty plan day gets a two-line hint + example chips (“e.g. Squat · 3×8”).
13. Cycle sheet explains outcomes (“More weight: +2,5 kg each week on main lifts”) via
footnote derived from the actual `ProgressionConfig`. 14. Status icons get labels in
young blocks (“Planned”, “Skipped”) and the ⊘ glyph is reserved for skipped only.
15. 1RM entry: value cell opens the keypad on tap (stepper stays for ±); history rows
show delta chips (+2,5) in `success`.

---

## 4. Onboarding & discoverability assessment

Goal per north star: **a minimal tutorial must suffice** — so the audit lists what is
*not* discoverable today, and whether the fix is affordance (preferred) or tutorial.

### Invisible today (ranked by how much a first-timer needs it)

| Feature | Today | Fix |
|---|---|---|
| Set value stepping (drag) | Invisible gesture; chevrons imply tap-only | Affordance: visible ± on active row (S0-1); drag becomes bonus |
| Exact-value keypad | Long-press, weight cell only, undocumented | Affordance + one-time contextual hint bubble on first active set |
| Planning model (block→week→day) | “Materialize”/“Iterations” wall | Renames (S0-3) + the New-block form's existing footnotes |
| Swipe right/left on rows (complete/delete) | No visual hint | First-use hint once per surface; keep a11y actions |
| Cycle ⋯ menu (settings/expand/delete) | Ellipsis only | Acceptable iOS idiom — keep, but “Add week” moves out as a visible button (exists as “New iteration” → renamed) |
| Out-of-order day blocking | Explained on tap (good) | Keep — this is the model pattern |
| Reopen day / reopen block | Header button / History dialog | Findable — keep |
| Variation 1RM factor | Buried in exercise editor | Expert feature; footnote suffices |
| Tab persistence, read-only History | Implicit | No action needed |

### Onboarding recommendation

> **Superseded by issue #523:** the coach-mark tour and “Replay tutorial” are gone. Empty
> states explain in one sentence what to do instead (Today without a block, Progress without
> sessions, an empty library).

Three cards on first launch, nothing more:

1. **Plan** — “A block is a few weeks of training days. Build one in Planning.”
2. **Train** — “Log set by set. Tap a value to adjust it, hold it to type it.”
3. **Grow** — “PRs update your 1RMs; suggestions follow automatically.”

Plus exactly two contextual first-use hints (active set row; first swipeable row).
If, after the renames and the set-row affordances, any *third* hint feels necessary,
that is a design failure to fix in the UI — not a fourth tutorial card. Novice-to-pro
depth is already served by progressive disclosure (defaults + optional sheets); no
separate “beginner mode”.

---

## 5. Scope fork & coordination

**Recommendation: (A) refine within the identity — with two B-level flags.**
The audit found no need to abandon the interaction model: focus mode, snap stack,
per-set logging and the celebration are keepers (#212 later calmed the celebration's
dressing; its adopt/decline interaction stays). Two ideas exceed A and are flagged
for independent approval, both Phase 4, both touching tested session logic:

- **B1:** set-row input paradigm change (tap-to-focus with ±-flanks) — touches
  `SessionLogStore` call sites and the snap/focus gesture arbitration.
- **B2:** Start hero deep-linking into the next session with pre-warmed state.

Sequencing stays as agreed in #168: #46 lands before the set-row redesign (the row is
designed against the two-axis measurement model), #44/#53 build on the new row,
#48 on the new Start, #51 follows the approved icon language (§1.4, §2.3).

---

## 6. Phase 2 gate — decisions (curated 2026-07-09)

| # | Decision | Outcome |
|---|---|---|
| 1 | Direction “Quiet gallery, loud numbers” (§1) | ✅ **Approved, amended:** *“loud, not too loud”* — restrained number sizing, see §1 move 1 |
| 2 | Rounded numerals (`numXL/numL/num`) as the signature typographic move | ✅ Approved |
| 3 | Gradient budget: exactly one gradient element per screen | ✅ Approved |
| 4 | Ambient lilac wash + tint-based dark elevation (§2.3–2.4) | ✅ Approved |
| 5 | Icon monotint policy (delete blue; ramp-derived kind/muscle tints) | ✅ Approved |
| 6 | Terminology renames (S0-3 table) — wording finalized with the owner | ✅ Approved |
| 7 | Set-row direction (S0-1) | ✅ **Approved, amended:** check mark **and** dimming on completed rows |
| 8 | Start hero + labeled progress module (S1-4) | ✅ Approved |
| 9 | Chip-row removal on exercise cards (S1-5) | ✅ Approved |
| 10 | Skip demoted from the header twin-position (S1-6) | ✅ Approved |
| 11 | Control vocabulary incl. dashed = the one inline-add style (§2.6) | ✅ Approved |
| 12 | Onboarding = 3 cards + 2 contextual hints, nothing else (§4) | ✅ Approved, later dropped (#523: no tour, one-sentence empty states) |
| 13 | Scope fork: A, with B1/B2 as separately approvable flags (§5) | ✅ Approved |

Once curated, Phase 3 (#173) encodes §2 into `CapyTheme` + the shared components in one
PR, and Phase 4 screen issues are cut from §3 in pain-×-traffic order (set row → Start).
