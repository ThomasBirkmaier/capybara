# Ride view — design spec (issue #447)

Status: **approved and built** (#447, #448, amended by #466). It governs the live ride's
layout only. Colors, type, shapes and motion follow the binding design language in
[`design-language.md`](design-language.md), which wins wherever the two differ: the lilac
surfaces, rounded numerals and the gradient named below are withdrawn there (#952). The labels
quoted here in German are the app's English ones today.

Issues: #446 (data model), #447 (this), #448 (ride + manual log), #449 (Bluetooth),
#450 (ERG control), #451 (FIT export).

## 1. Constraints

- **Read from about one metre, under load.** The athlete glances at the phone on a
  stand; nothing may require reading body text mid-interval.
- **One screen, no scrolling.** Reference device iPhone 16 Pro Max, 440 × 956 pt,
  portrait only. The screen also has to fit the smallest supported iPhone in portrait
  without scrolling at the default text size (§6).
- **Portrait only.** No landscape layout; the ride view locks to portrait.
- **Three measured values at once** — power, heart rate, cadence — each against its
  own target range.
- Same language as the rest of the app ([`design-language.md`](design-language.md)): no
  gradient, the scheme's colors, SF Pro Expanded for the hero numbers.

## 2. Layout (top to bottom)

| # | Block | Content |
|---|---|---|
| 1 | Navigation row | Back chevron (minimises like the strength session), session stopwatch centred (`num`, semibold), device chips right: **KICKR**, **Pedale**, **Gurt** |
| 2 | Interval card | Eyebrow (`overline`): segment name left, right "Effort 5 of 16 · 18 min left", in a recovery "Effort 6 of 16 next · …", with fewer than two efforts "Interval n of m · …", after the last effort only the time left (issue #1144) · remaining time (`numRide`, §3) · **ERG \| Frei** segmented control right of it · interval progress bar (in the running segment's zone color, issue #1054) · whole-ride profile strip (bars = segments, width ∝ duration, height ∝ target power, each in its power zone color like the library, the ridden part veiled, an `ink` rule at the ridden second; issue #1054) |
| 3 | Power card | Target corridor (§4), source "Pedale" (or "Trainer" on fallback), target large under the value (§11) |
| 4 | Heart-rate card | Target corridor, "Ziel 150–165 bpm" |
| 5 | Cadence card | Target corridor, source "Pedale", "Ziel 88–95 rpm" |
| 6 | Field at the foot (issue #1144, pinned, never hidden) | One card, always in the same place. Left "Next · 0:15" (caption, with the segment's zone color as a small square), its watts (22 pt) and cadence; "Last interval" at the end. Right − / + as 52 pt circles around "Efforts", "−10 %" ("Plan" at 0) and "260 → 235" (the watts now, a cut of the heart-rate brake included): 5 % of the plan a tap, −30 to +15 %, for the running and every later effort; no − / + before the start, in a test, in a heart-rate hold and after the last effort. A free ride has its trainer bar here (ERG \| Free, watts or resistance, − / +) |
| 7 | Action row (pinned to the bottom) | Two secondary capsules: **Pause** · **Intervall überspringen**. Pulling the cards 90 pt past their top or bottom edge and letting go hides it together with the navigation bar and the device rings, and brings them back the same way; hints that need an answer and device problems stay (issue #1054) |

Spacing uses the existing tokens: `screenMargin` 20, `cardPadding` 16, `rowGap` 12 between
cards (tighter than `cardGap` 16 — a deliberate local choice so the stack fits; it stays a
token value). Cards are `surface` with `radiusCard`.

There is no Finish button on the live screen: the ride ends automatically after the last
segment (summary sheet, #448) or via the back chevron's minimise + the summary's "Beenden".
Skipping the last segment also ends it.

## 3. Amendment A — ride numerals (documented exception)

Spec §1 reserves `numXL` for one hero per screen. The ride view breaks that rule
deliberately: four numbers must be legible at once from a distance.

New token, used **only** on the ride view:

| Token | Base | Usage |
|---|---|---|
| `numRide` | `.largeTitle` bold, rounded, monospaced digits, scaled ×1.5 via `@ScaledMetric` relative to `.largeTitle` | Remaining time, power, heart rate, cadence |

- The remaining time is one step larger than the three metrics (×1.8) so it reads as
  the hero.
- Units (`W`, `bpm`, `rpm`) are `label` in secondary colour, baseline-aligned.
- Dynamic Type: `numRide` scales with the user's setting up to `.accessibility1`
  and is capped there (`dynamicTypeSize(...DynamicTypeSize.accessibility1)` on the ride
  view) — beyond that the one-screen constraint can't hold. Labels stay fully dynamic;
  at accessibility sizes the target text moves under the value instead of beside it.
- This is a user-approved deviation from §1, scoped to the ride view; it must not spread
  to other screens.

## 4. The target corridor component

One component, three instances. Anatomy (left → right, top → bottom):

1. **Header row:** metric name + source ("Leistung · Pedale") left; target text right
   (`label`, secondary).
2. **Value row:** value (`numRide`) + unit left; state text right (§5).
3. **Track:** full-width bar, 8 pt high, `surfaceRaised`, fully rounded.
   - **Target band:** `accent` at 38 % with a 1 pt inner `accent` stroke, 20 pt high,
     `radiusControl`-style 6 pt corners, positioned by the target range on the scale.
   - **Marker:** 4 × 28 pt rounded bar at the current value. White when inside the
     band, `accentAlt` outside.

**Scale.** The visible range is the target range padded so the band sits in the middle
and keeps a readable width: `span = max(hi − lo, minSpan)`, scale = `[lo − 2·span,
hi + 2·span]`, clamped at 0. `minSpan` per metric: power 10 W, heart rate 5 bpm,
cadence 4 rpm. Values outside the scale pin the marker to the edge (with the state text
still naming the direction). A power target planned as one value ("140–140 W") is shown
and judged as ±5 %, at least ±5 W, around it (#836; the free ride's ERG target too); ERG
still holds the planned value. Heart rate uses a fixed zone scale instead (§11).

**Motion.** Superseded by §11 (issue #466) and the design language §8: values glide, nothing
breathes, glows or repeats; under Reduce Motion nothing moves.

## 5. States

| State | Rule | Visual |
|---|---|---|
| In target | smoothed value within `[lo, hi]` | state text "im Ziel" in `success`, white marker |
| Below | smoothed value `< lo` for ≥ 3 s | "↑ höher" (power) / "↑ schneller treten" (cadence) / "↑ mehr" (heart rate) in `accentAlt`, marker `accentAlt` |
| Above | smoothed value `> hi` for ≥ 3 s | "↓ weniger" / "↓ langsamer treten" / "↓ ruhiger" in `accentAlt` |
| No target | segment defines no range for this metric | band hidden, value only, state text empty |
| No sensor | no reading for 5 s | value "—", state text "kein Signal", chip of that device dims |
| Paused | session paused | values frozen at 50 % opacity, interval card eyebrow reads "Pausiert" |
| Last 5 s of a segment | remaining ≤ 5 s | remaining time switches to `accentAlt`; one light haptic at 0 |

Smoothing (pure, in the package: `RideLiveReadings`, `TargetCorridor` + `CorridorTracker`,
#447, #481, #836): 5-second rolling mean for power, 3 seconds for cadence and heart rate; a state change needs the smoothed value to stay across the edge for
3 s (hysteresis), so ERG oscillation never flickers between in and out. Colour is never
the only signal: the marker position and the arrow text carry the same information
(colour-blind safe; `success` and `accentAlt` also differ in lightness).

No red for states: red stays reserved for destructive actions. The one exception is the
heart-rate card's heart symbol (§11).

Copy: the mockup and this spec quote German strings; the app ships English source strings
(`Localizable.xcstrings`, `en`) — "On target", "↑ Push harder" / "↓ Ease off" (power),
"↑ Spin faster" / "↓ Spin slower" (cadence), "↑ More" / "↓ Calm down" (heart rate),
"No signal", "Target 250–270 W", segmented control "ERG | Free".

## 6. Fit check

At default text size on 440 × 956 (safe area top 62, bottom 34):
nav 44 + interval card ≈ 190 + 3 × corridor card ≈ 134 + action row 52 + 5 gaps × 12
≈ 794 pt of 860 available. On the smallest supported portrait height the profile strip
is the first element to go (hidden below 760 pt available).

Since #1144 the cards fill the screen: the graphs are 72 to 180 pt high and share what is left, and
only when 72 pt don't fit does the page scroll. With the controls hidden everything fits from
390 × 844 up; at 375 × 812 the last few points of the cadence card scroll, on an iPhone SE the card.

## 7. Controls

- **ERG | Frei**: segmented control, 44 pt high, `surfaceRaised` track, selected segment
  `accent` 24 % with `accent` label. Defaults to the segment's planned mode; a tap
  overrides until the next segment starts (#450). In a `free` segment, choosing ERG uses
  the middle of the power range; with no power range ERG is disabled.
- **Pause / Intervall überspringen**: secondary capsules (`accent` 12 % fill), 52 pt.
  Skip always asks first (then "Undo" still shows for 5 s) and ignores a tap in the first
  1.5 s after the app comes back to the screen (#828). The summary lists each skipped segment.
- Device chips are status only on this screen; pairing lives in Settings (#449). Since #928 a
  chip is a ring around the device's symbol (trainer, pedals, strap, and the electronic shifting
  when one is paired) that fills with its battery: green, orange below 25 %, red below 10 %, the
  percentage beside it only below 25 %; the two pedals share the ring, left and right half. The
  track is dashed while a device connects or wasn't found, a level read earlier shows dimmed,
  and the trainer (mains power) only turns its symbol green once connected. A tap opens a
  popover with the names, each level and when it was read.
- **Heart-rate brake** (#852): in an ERG segment of at least 20 min below 75 % FTP the app
  lowers the target by 5 W when the 60 s mean heart rate stays at or above the zone 2 limit
  (planned heart-rate target, else the start of Z3) for 2 min, from 5 min into the segment and
  2 min after the last step, and gives 5 W back after 3 min at least 5 bpm below it; never above
  the plan, at most 15 % below it (then once "Heart rate stays high …"). It shows only once it
  has cut: a quiet bar above the actions like the form hint, with the cut and "Off" (back to the
  plan for the rest of the ride). The form hint (#468) stays away from those segments.
- **Heart-rate hold** (#936): a segment the plan marks to hold a heart-rate band (in % LTHR)
  carries "♥ HR hold" in the heart-rate red beside its name while the hold steers; the field at
  the foot shows a coming hold by its band ("♥ 124–132 bpm"). The power card's target reads "♥ 120",
  the watts the hold set. A quiet bar above the actions, like the brake's, says what
  the hold does ("Heart-rate hold starts at minute 8", "Heart rate in 124–132 bpm · holding
  125 W", "−5 W → 120 W · heading for 135 bpm", "No heart rate …") with "Off" (keep the watts
  for the rest of the ride); it lights up for a second on a step, without haptics. The brake and
  the form hint stay away from hold segments.

## 8. Accessibility

- Each corridor card is one VoiceOver element: "Leistung 262 Watt, Ziel 250 bis 270,
  im Ziel". Value changes are not announced continuously; a state change (in → below)
  is announced once.
- Interval card: "Schwelle 3 von 3, noch 4 Minuten 12, danach Erholung 3 Minuten".
- Profile strip: one element with a summary label, decorative bars hidden.
- Touch targets ≥ 44 pt throughout.

## 9. Planned ride day (Planning / Start tab)

Mockup artboard "Ride day in the plan": eyebrow date + "Ride", title (`display` on the
pushed screen's title role → `screenTitle` inline nav, large title in content), chips
(duration, segment count, FTP if known), the same profile strip at card size, a segment
table (name · duration · power range · cadence range, "frei" when none), note card.
Read-only; no editor (changes come from Claude via the plan import).
A heart-rate hold segment (#936) adds the chip "♥ Heart-rate hold 40 min", is hatched in the
heart-rate red in the strip, shows "♥ hold · start 125 W" under its name and its band ("♥ 76–81 %"
over "124–132 bpm") in the power column, with a footnote under the table.

## 10. Out of scope

Landscape, Apple Watch, a whole-ride chart during the ride, lap/interval history on the live screen,
audio cues beyond the single haptic, light-mode-specific tuning beyond the existing
token pairs.

## 11. Amendment B — metric cards with history and zones (issue #466)

Mockup artboards "Ride view (live, ERG)" and "2 · Free ride (live)", approved
23 Nov 2026. Replaces the corridor card of §4 for power, heart rate and cadence; the
interval card (§2 row 2) stays as it is. Heart rate is as large and prominent as power.

**Card** (`RideMetricCard`): `surface`, radius 22, padding 10 vertical / 16 horizontal,
6 pt between rows.

1. **Header:** symbol in a 28 pt circle of its colour at 16 %, symbol 16 pt — power bolt
   `#F2C94C`, heart rate heart `#FF5A64`, cadence crank `#5CB8FF`. Name + source
   (`label`, secondary); right (issue #1144) the status ("On target", "Holding" while ERG
   holds, "↑ Spin faster", "76 % HRmax" without a target) and the zone chip ("Z4 · Threshold").
   Too narrow, the source goes first, then the zone's name.
2. **Middle:** left column 144 pt: value 40 pt, its unit small, and under it the target at 26 pt
   semibold after a small "Target" (issue #1144: a target read from the saddle, not a caption):
   the watts ERG holds as one number, else the range; a free ride's cadence without one "off".
   Right: the graph, 72 to 180 pt high (§6), no background (issue #932, replacing the five-minute line
   of #466/#836, whose points all shifted every second). Each card answers its own question:
   - **Power — where am I, what comes next?** The full width is the whole ride from the start:
     a planned ride's total planned length (skips move nothing), a free ride's 30 minutes,
     then growing in 15-minute steps. One column per 30 s (60/120/300 s past 60/120/240 min),
     anchored to the ride clock, in its zone's colour at 80 %; a finished column never
     changes. A column that lay wholly inside one segment and off its target is dimmed to
     40 %. Behind the columns each segment's target band as a step (`rgba(141,126,255,.20)`,
     past steps at 60 %, coming steps with 0.5 pt hairlines); a form change, a brake step
     or efforts moved by hand count from their own second. A free ride shows its ERG settings as steps. A 1 pt rule
     marks the ridden second. Scale from 0 W to the highest planned target, step or finished
     column (at least 100 W) × 1.1, rounded up to 50 W, so it only grows.
   - **Heart rate — how does the body respond?** The same columns over the same width in its
     zone colours, zone bands behind at 5 %, on the fixed zone scale (85 % of zone 2's lower
     bound to 110 % of the top zone's, widened by every planned heart-rate target, #836);
     without zones 60 bpm to 180 (or above the highest column). Columns below the scale
     show as a 2 pt stub.
   - **Cadence — how even is my pedalling?** One column per rpm: how often it was ridden in
     the running segment (a free ride: the last 10 minutes), 0 rpm left out. Range 10 rpm
     either side of the target, else 15 rpm either side of the median of the segment's first
     60 seconds (90 rpm before), rounded to 5; values beyond count at the edge. Inside the
     target band (`rgba(141,126,255,.14)`) columns in the text colour at 55 %, outside at 22 %,
     the column of the cadence now in the cadence colour (at the edge when beyond). Top left
     "82 % on target · this segment" ("· last 10 min" in a free ride).
   The graphs are display only (`RideCardGraph` computes them); VoiceOver hears the
   share in the card's label. Unlike the charts after a ride they have no
   finger readout.
3. **Bar:** full width, 20 pt high: track 6 pt `#262736`, band 14 pt accent at 38 % with a
   1 pt edge at 80 %, marker 4 × 20 pt (white inside, `accentAlt` outside). The heart
   rate's bar shows every zone as a section of the track in its colour at 22 % (the
   current one 60 % and 10 pt high), a planned target as an accent outline.

Cadence has no zones. Without a power profile (#462) there are neither bands nor chip.

**Zone colours:** Z1 `rgb(142,155,179)` · Z2 `rgb(92,184,217)` · Z3 `rgb(92,217,169)` ·
Z4 `rgb(242,201,76)` · Z5 `rgb(255,159,92)` · Z6 `rgb(255,95,168)`. Power Z1–Z6 from FTP,
heart rate Z1–Z5 from the LTHR (after Coggan, #849), else from max HR (`TrainingZones`). Without a
heart-rate target the card's status shows the share of that same value ("82 % LTHR", else
"73 % HRmax", #847); the power profile (Progress › Bike, #1021) lists the zones with their bpm.

**Motion** (quiet, never blinking; none under Reduce Motion, states stay visible):

| What | How |
|---|---|
| Running column, cadence spread | glide to their new height over 1 s, linear, the pace the values come in (#932); nothing else in the graph moves |
| Off target | a steady 1 pt `caution` edge at 70 % and the caution status; nothing bobs or blinks (design language §8) |
| Target change (ERG, target cadence) | the bar band slides, 0.35 s `cubic-bezier(.2,.8,.2,1)`; the graph's steps and bands change in place |
| New value | the bar's marker glides to it over 1 s (`.smooth`), the pace the values come in (#836) |
| Zone change | the chip's colour cross-fades over 0.6 s |

**Order:** navigation, interval card, power, heart rate, cadence, actions — one screen
without scrolling on the iPhone 16 Pro Max (3 × ≈ 170 pt cards).
