# Ride view — design spec (issue #447)

Status: **draft for approval**. Amends the binding design language in
[`design-language.md`](design-language.md) for one screen: the live
cycling session. Everything not named here follows that spec unchanged.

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
- Same "quiet room, loud numbers" language as the rest of the app: near-black lilac
  surfaces, rounded numerals, one gradient.

## 2. Layout (top to bottom)

| # | Block | Content |
|---|---|---|
| 1 | Navigation row | Back chevron (minimises like the strength session), session stopwatch centred (`num`, semibold), device chips right: **KICKR**, **Pedale**, **Gurt** |
| 2 | Interval card | Eyebrow (`overline`): segment name left, "Intervall n von m" right · remaining time (`numRide`, §3) · **ERG \| Frei** segmented control right of it · interval progress bar (the screen's one gradient) · "Danach: <name> <duration> · <target>" (`label`) · whole-ride profile strip (bars = segments, width ∝ duration, height ∝ target power; done = accent 55 %, current = white fill to progress, upcoming = `surfaceRaised`) |
| 3 | Power card | Target corridor (§4), source "Pedale" (or "Trainer" on fallback), target text "Ziel 250–270 W · ERG 260" |
| 4 | Heart-rate card | Target corridor, "Ziel 150–165 bpm" |
| 5 | Cadence card | Target corridor, source "Pedale", "Ziel 88–95 rpm" |
| 6 | Action row (pinned to the bottom) | Two secondary capsules: **Pause** · **Intervall überspringen** |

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

**Motion.** Superseded by §11 (issue #466): the cards breathe and glow quietly; under
Reduce Motion nothing moves.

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
is the first element to go (hidden below 760 pt available), then the "Danach" line.

## 7. Controls

- **ERG | Frei**: segmented control, 44 pt high, `surfaceRaised` track, selected segment
  `accent` 24 % with `accent` label. Defaults to the segment's planned mode; a tap
  overrides until the next segment starts (#450). In a `free` segment, choosing ERG uses
  the middle of the power range; with no power range ERG is disabled.
- **Pause / Intervall überspringen**: secondary capsules (`accent` 12 % fill), 52 pt.
  Skip always asks first (then "Undo" still shows for 5 s) and ignores a tap in the first
  1.5 s after the app comes back to the screen (#828). The summary lists each skipped segment.
- Device chips are status only on this screen; pairing lives in Settings (#449).
- **Heart-rate brake** (#852): in an ERG segment of at least 20 min below 75 % FTP the app
  lowers the target by 5 W when the 60 s mean heart rate stays at or above the zone 2 limit
  (planned heart-rate target, else the start of Z3) for 2 min, from 5 min into the segment and
  2 min after the last step, and gives 5 W back after 3 min at least 5 bpm below it; never above
  the plan, at most 15 % below it (then once "Heart rate stays high …"). It shows only once it
  has cut: a quiet bar above the actions like the form hint, with the cut and "Off" (back to the
  plan for the rest of the ride). The form hint (#468) stays away from those segments.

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
   (`label`, secondary), target text right ("Target 250–270 W · ERG 260"; cadence in a
   planned ride "Target 88–95 rpm · from plan", not adjustable).
2. **Middle:** left column 136 pt: value 40 pt heavy rounded, unit 15 pt; zone chip 12 pt
   ("Z4 · Threshold", zone colour text on the zone colour at 16 %); status 14 pt ("On
   target", "Holding" while ERG holds, "↑ Spin faster", "76 % HRmax" without a target).
   Right: the last 5 minutes at 5-second steps (`RideMetricHistory`), 86 pt high, no
   background, line in the text colour at 55 %, 2 pt, drawn as a soft curve through a
   five-point mean (#836), live dot 7 pt in the same colour at the right end.
   - Zone bands behind it at 6 % of the zone colour, the current zone at 13 %.
   - Target corridor over the bands: fill `rgba(141,126,255,.20)`, hairlines 0.5 pt
     `rgba(190,182,255,.95)` top and bottom.
   - Heart rate with zones (#836): graph and bar share a fixed scale from 85 % of zone 2's
     lower bound to 110 % of the top zone's (widened for a planned target), the same in
     every segment, so only the line and the marker move.
3. **Bar:** full width, 20 pt high: track 6 pt `#262736`, band 14 pt accent at 38 % with a
   1 pt edge at 80 %, marker 4 × 20 pt (white inside, `accentAlt` outside). The heart
   rate's bar shows every zone as a section of the track in its colour at 22 % (the
   current one 60 % and 10 pt high), a planned target as an accent outline.

Cadence has no zones. Without a power profile (#462) there are neither bands nor chip.

**Zone colours:** Z1 `rgb(142,155,179)` · Z2 `rgb(92,184,217)` · Z3 `rgb(92,217,169)` ·
Z4 `rgb(242,201,76)` · Z5 `rgb(255,159,92)` · Z6 `rgb(255,95,168)`. Power Z1–Z6 from FTP,
heart rate Z1–Z5 from the LTHR (after Coggan, #849), else from max HR (`TrainingZones`). Without a
heart-rate target the card's status shows the share of that same value ("82 % LTHR", else
"73 % HRmax", #847); Settings › Power profile lists the zones with their bpm.

**Motion** (quiet, never blinking; none under Reduce Motion, states stay visible):

| What | How |
|---|---|
| Current zone band | breathes, opacity 0.55 ↔ 1, 3.2 s per breath, ease-in-out |
| Live dot | a 9 pt ring pulses outwards over 2 s |
| Off target | inner border pink 1 ↔ 1.5 pt, alpha 0.12 ↔ 0.55, 2.4 s; the status arrow bobs 3 pt, 1.2 s. Under Reduce Motion the border stays at 0.55 |
| Target change (ERG, target cadence) | corridor and bar band slide, 0.35 s `cubic-bezier(.2,.8,.2,1)` |
| New value | the bar's marker glides to it over 1 s (`.smooth`), the pace the values come in (#836) |
| Zone change | chip and band colour cross-fade over 0.6 s |
| Opening | the line draws in over 1.4 s |

**Order:** navigation, interval card, power, heart rate, cadence, actions — one screen
without scrolling on the iPhone 16 Pro Max (3 × ≈ 170 pt cards).
