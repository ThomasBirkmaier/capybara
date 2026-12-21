# Capybara design language

Status: **binding** (issue #953, umbrella #952). Every screen, component and new feature follows
this document. It replaces the 2026 "quiet gallery, loud numbers" spec of issue #172 (SF Rounded,
the purple→pink gradient, uppercase eyebrows), which is withdrawn. The visual source of truth is
the approved mockup "Capybara: neue Designsprache" (2026-12-17); where this document and the
mockup disagree, this document wins and gets fixed. [`ride-view.md`](ride-view.md) still governs
the live ride's layout; its colors, type and gradient follow this document.

The redesign changes only colors, type, shapes and proportions. Controls, gestures, flows,
texts, numbers and stored data stay exactly as they are.

## 1. Principles

1. **Flat.** Surfaces are flat fills. No gradient as a fill or as text, anywhere. Depth comes
   from a 0.5 pt hairline, not from shadows; no card shadow and no glow (decision #803).
2. **One accent fill per screen.** At most one element per screen is filled with `accent` (or
   its tint): the one action that matters there. Everything else is ink on surface.
3. **Color on data means strength or ride.** In week strips, charts and block cards, color says
   only "strength" (`strength`) or "ride" (`ride`). Heart-rate and power zones are the one
   exception, and they look the same in every scheme. A missed session is the other: it is
   marked in `caution` (zone 4), on Today's week strip and in an earlier block's ring. Anything
   else that needs color for data uses grey (`muted`, `faint`).
4. **Symbols are grey, without a plaque.** List and row icons are plain SF Symbols in `muted`,
   never on a colored circle or square.
5. **No uppercase labels.** Section titles and column heads are sentence case ("Running block",
   not "RUNNING BLOCK"); no `textCase(.uppercase)`, no tracking for emphasis.
6. **Numbers read like an instrument.** SF Pro with tabular digits; the value is loud, its unit
   small and grey, a target quiet, what was done strong.
7. **Dark is black.** The dark ground is pure black (OLED); surfaces are only slightly tinted
   toward the scheme. Light mode: a near-white ground with white cards.
8. **Liquid Glass only for system chrome.** The tab bar, toolbars and navigation buttons use the
   system's glass; content is never glass.
9. **Calm lists.** Related rows share one card with hairlines between them; card lists scroll
   freely without snapping (decision #806).
10. **Contrast is checked, not hoped for.** Every text role reaches 4.5:1 in all ten
    scheme × mode variants (§2.4), proven by tests in the package.

## 2. Color

### 2.1 Roles

Views never name a color value. They name a **role**; the role resolves per color scheme and
per light/dark mode. Light/dark always follows the system; the app has no switch of its own.

| Role | `CapyTheme` | Use |
|---|---|---|
| Ground | `background` | Behind everything; screens and sheets alike. |
| Surface | `surface` | Cards and grouped rows. |
| Raised | `surfaceRaised` | Tiles, chips, tags, tracks and the readout box *on* a card. |
| Ink | `ink` | Primary text and symbols. |
| Muted | `muted` | Secondary text, units, captions, row symbols. |
| Faint | `faint` | Chevrons, placeholders, empty markers, single-set dots. Never text that must be read. |
| Separator | `separator` | Hairlines between rows inside a card. |
| Hairline | `hairline` | The 0.5 pt edge of cards and round buttons. |
| Accent | `accent` | The one accent fill per screen. |
| On accent | `onAccent` | Text and symbols on an `accent` fill. |
| Accent text | `accentText` | Links, checkmarks, the primary button's label, text in the accent hue on a card or the ground. Also the system `.tint`, except where noted below. |
| Tint | `tint` | The quiet wash behind the primary button and selected chips. |
| Strength | `strength` | Data color of strength training. |
| Ride | `ride` | Data color of rides. Light / medium / hard = `ride` at 38 / 68 / 100 %. |

`strength` and `ride` mark and fill data (dots, bars, lines, week marks). They are not text
colors: some of them stay below 4.5:1 on a card. A label next to a strength mark is `ink` or
`muted`. Muscle groups are strength data too: every group's share is drawn in `strength`, and
where neighbours must stay apart (the sankey's ribbons, 50 / 30 %) only the opacity changes,
never the hue.

`accent` is a fill. Text in the accent hue on a card or the ground is always `accentText`, never
`accent`: Graphite dark's accent is white and several accents stay below 4.5:1 as text.

The system tint (`CapyTheme.systemTint(for:)`, set once at the root; `controlTint` for a
popover outside it) is `accentText`, except in a scheme whose accent carries dark text
(`onAccent` not white, i.e. Graphite dark): system controls draw white on their tint (a
toggle's knob, a date picker's chosen day), so there it is that scheme's `strength`. Each
scheme's tint is built once, not on every body run.

### 2.2 The five schemes

| Scheme | Character | Strength | Ride |
|---|---|---|---|
| **Lavender** (default) | Capybara's violet, without the gradient | violet | rose |
| **Graphite** | Black and white, color only for data | blue | orange |
| **Fjord** | Cool petrol blue | petrol | amber |
| **Moss** | Calm forest green | green | rust |
| **Ember** | Warm signal orange | orange | blue |

The athlete picks one in Settings › Appearance. The choice is a device setting
(`UserDefaults`, key `appearanceTheme`): not training data, not in the backup, so a new install
starts in Lavender. Values are sRGB; a value with a percentage is that color at that opacity.

#### Light mode

| Role | Lavender | Graphite | Fjord | Moss | Ember |
|---|---|---|---|---|---|
| Background (`background`) | `#F0EEF5` | `#EEEEEE` | `#EAEFF0` | `#ECEEE8` | `#F2EDEA` |
| Surface (`surface`) | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| Raised (`surfaceRaised`) | `#ECEAF2` | `#EAEAEA` | `#E5EBED` | `#E8EAE3` | `#EEE8E4` |
| Ink (`ink`) | `#16141E` | `#141414` | `#0F1A1D` | `#141A13` | `#1D1512` |
| Muted (`muted`) | `#6A6676` | `#6A6A6A` | `#5C6C72` | `#636B5F` | `#73655D` |
| Faint (`faint`) | `#A9A6B4` | `#A8A8A8` | `#9EACB1` | `#A3AA9F` | `#B0A39B` |
| Separator (`separator`) | `#16141E 9 %` | `#000000 9 %` | `#0F1A1D 9 %` | `#141A13 9 %` | `#1D1512 9 %` |
| Accent (`accent`) | `#5B47E0` | `#141414` | `#0A6A7B` | `#2C6A43` | `#C2410C` |
| On accent (`onAccent`) | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| Accent text (`accentText`) | `#5240D6` | `#141414` | `#0A6475` | `#28623D` | `#B03A0A` |
| Tint (`tint`) | `#5B47E0 10 %` | `#000000 6 %` | `#0A6A7B 10 %` | `#2C6A43 10 %` | `#C2410C 9 %` |
| Strength (`strength`) | `#5B47E0` | `#2F5BEA` | `#0A7C90` | `#2F7A4C` | `#D0480F` |
| Ride (`ride`) | `#D2436E` | `#EB6A1E` | `#D98324` | `#B9582F` | `#2E63D6` |
| Hairline (`hairline`) | ink at 13 % | ink at 13 % | ink at 13 % | ink at 13 % | ink at 13 % |

#### Dark mode

| Role | Lavender | Graphite | Fjord | Moss | Ember |
|---|---|---|---|---|---|
| Background (`background`) | `#000000` | `#000000` | `#000000` | `#000000` | `#000000` |
| Surface (`surface`) | `#17161D` | `#171717` | `#121A1C` | `#151915` | `#1A1513` |
| Raised (`surfaceRaised`) | `#24232B` | `#252525` | `#1C2629` | `#20261F` | `#27201C` |
| Ink (`ink`) | `#F3F2F7` | `#F4F4F4` | `#EDF4F5` | `#F0F4EE` | `#F7F1EE` |
| Muted (`muted`) | `#9C99A8` | `#9B9B9B` | `#8FA1A6` | `#97A193` | `#A8998F` |
| Faint (`faint`) | `#5F5C69` | `#5E5E5E` | `#566569` | `#5A6357` | `#64574F` |
| Separator (`separator`) | `#FFFFFF 8 %` | `#FFFFFF 9 %` | `#FFFFFF 8 %` | `#FFFFFF 8 %` | `#FFFFFF 8 %` |
| Accent (`accent`) | `#6F5CF2` | `#F4F4F4` | `#0E7E92` | `#2F7A4C` | `#C9470F` |
| On accent (`onAccent`) | `#FFFFFF` | `#000000` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| Accent text (`accentText`) | `#AA9DFF` | `#F4F4F4` | `#5CCBDD` | `#7BD09A` | `#FF8C57` |
| Tint (`tint`) | `#8F7DFF 16 %` | `#FFFFFF 10 %` | `#4CC3D6 15 %` | `#7BD09A 14 %` | `#FF8C57 14 %` |
| Strength (`strength`) | `#8F7DFF` | `#6A8DFF` | `#45BCD0` | `#62C285` | `#FF7A3D` |
| Ride (`ride`) | `#FF6B93` | `#FF8C42` | `#F2A447` | `#E8865A` | `#6B97FF` |
| Hairline (`hairline`) | `#FFFFFF 10 %` | `#FFFFFF 10 %` | `#FFFFFF 10 %` | `#FFFFFF 10 %` | `#FFFFFF 10 %` |


The light ground is the mockup's hairline-depth ground: its base ground (Lavender `#F4F3F8`,
Graphite `#F2F2F2`, Fjord `#F0F3F4`, Moss `#F2F3EF`, Ember `#F6F3F1`) with 55 % of `raised`
mixed in, so white cards stand off it by a hair. The light hairline is the scheme's `ink` at 13 %.

### 2.3 Fixed colors

The same in every scheme; only light/dark changes them, so Z4 always looks like Z4.

| Role | `CapyTheme` | Light | Dark |
|---|---|---|---|
| Zone 1 | `zone(1)` | `#9097A0` | `#8A9099` |
| Zone 2 | `zone(2)` | `#3B82F6` | `#5B9BFF` |
| Zone 3 | `zone(3)` | `#1E9E66` | `#3CC287` |
| Zone 4 | `zone(4)` | `#E0A800` | `#F2C230` |
| Zone 5 | `zone(5)` | `#EF7520` | `#FF8A3D` |
| Zone 6 | `zone(6)` | `#E5484D` | `#FF6369` |
| Zone 7 | `zone(7)` | `#8B5CF6` | `#A684FF` |
| Heart rate | `heartRate` | `#E5484D` | `#FF6369` |
| Success | `success` | `#16865A` | `#45C486` |
| Success tint | `successTint` | `#16865A 11 %` | `#45C486 14 %` |
| Success (tag text) | `successText` | `#0E6E49` | `#45C486` |
| Caution (text) | `cautionText` | `#8F5E00` | `#F2C230` |
| Caution (fill, bands) | `caution` | zone 4 | zone 4 |
| Destructive | `destructive` | system red | system red |

Power uses Z1–Z7 where shown, heart rate Z1–Z5, in these colors. On the live ride the power,
heart-rate and cadence symbols are zone 4, heart rate and zone 2. Deload weeks are zone 2.

`heartRate` is for the heart glyph only (the ♥ or the heart symbol): as text it reaches only
3.9:1 on a white card, so the words and numbers beside it stay `ink` or `muted`. Likewise
`caution` is a fill; caution as text is `cautionText`. A success tag's label is `successText`,
because `success` reaches only 4.0:1 on its own wash over a white card.

### 2.4 Contrast

WCAG 2.x contrast, at least **4.5:1**, in all ten variants (`ThemePaletteTests`, requirement
"Choose one of five color schemes"):

- `accentText`, `muted` and `ink` on `surface`;
- `muted` on `background`;
- `onAccent` on `accent`;
- `accentText` on `tint` laid over `surface` (the primary button);
- `success` and `cautionText` on `surface`;
- `successText` on `surface`, and on `successTint` laid over `surface` and over `background`
  (a success tag);
- `cautionText` on `caution` at 14 % laid over `surface` (a caution tag).

A new role or value is added to that test before it ships.

### 2.5 Where the values live

- `Packages/CapybaraTraining/Sources/CapybaraDesignTokens`: a Foundation-only library
  (no SwiftUI, no SwiftData) with `AppearanceTheme`, `ThemePalette`, `FixedPalette`,
  `ThemeColor`, `ContrastRatio`, `ThemePreference` and `ThemeSwitchGate`, plus the widget's
  `WeekSnapshot` and the ride Live Activity's `RideActivityStatus`. The app and the widget
  extension (`CapybaraLiveActivity`) link it. The extension has no `ThemeRuntime`: the scheme
  travels in the week snapshot and in the Live Activities' attributes, and each view resolves
  the palette from it and its own light/dark mode (the Dynamic Island always as dark).
- `CapybaraIOS/DesignSystem/CapyTheme.swift`: the roles as dynamic SwiftUI colors. Each resolves
  through a `UIColor` provider that reads `ThemeRuntime`, a lock-protected copy of the applied
  scheme, never the main-actor `ThemeStore`.
- `ThemeStore` (`@Observable`) holds the picked and the applied scheme. A picked scheme is
  stored at once and applied when Settings closes; applying builds only the tab view anew
  (`RootTabView`, together with the rebuild after a restore). While a strength session or a ride
  is open, a session screen is pushed or a screen holds the ride's devices, the schemes can't be
  picked, because a rebuild would close the session's screen and let go of the trainer.
- DEBUG: the launch argument `-appearanceTheme <lavender|graphite|fjord|moss|ember>` starts in
  that scheme without storing it, for screenshot tours.
- The asset catalog keeps only `AccentColor` (Lavender's `accentText`, the fallback tint of
  system parts) and `CapyBackground` (Lavender's ground, for the launch screen).
- SwiftLint's `no_hardcoded_colors` rejects `Color(red:…)`, `Color(white:…)`, `UIColor(red:…)`
  and hex colors in the app. Exempt: `ThemeRuntime.swift` (the token bridge) and the PDF's fixed
  print colors in `Export/WeekSheetRows.swift`.

The old names are gone: `accentAlt`, `accentTintQuiet`, `sheetBackground`, `deload`,
`introBlue`, `gradient`, `backgroundWash`, `radiusCardRim` and `iconBadge`, and the type aliases
`capyDisplay`, `capyCardHeading`, `capyBody`, `capyNumXL` and `capyOverline()`. Use the roles
above and in §3.

## 3. Type

SF Pro (`.default` design) everywhere. No SF Rounded. Tabular digits for every number that
changes or lines up (`monospacedDigit()`); live values always.

**Three weights only:** regular for names and secondary information, semibold for numbers and
card titles, bold only for the tab title. Medium is reserved for the small labels that sit next to
those (units, subheads, tags).

| Role | Code | Size (default Dynamic Type) | Weight | Color |
|---|---|---|---|---|
| Tab title | `Font.capyTabTitle` | 34 pt (`.largeTitle`) | bold | `ink` |
| Date above a tab title | `Font.capyTabDate` | 15 pt (`.subheadline`) | regular | `muted` |
| Title drawn in a page's content (a sheet's or a page's own heading) | `Font.capyScreenTitle` | 20 pt (`.title3`) | semibold | `ink` |
| Section title | `capySectionTitle()` | 18 pt, scaled like `.title3` | semibold | `ink` |
| Card title | `Font.capyCardTitle` | 17 pt (`.headline`) | semibold | `ink` |
| Row title | `Font.capyRowTitle` | 17 pt (`.body`) | regular (semibold only where it is the row's value) | `ink` |
| Row subtitle | `Font.capyRowSubtitle` | 15 pt (`.subheadline`) | regular | `muted` |
| Label, chip, small button | `Font.capyLabel` | 15 pt (`.subheadline`) | regular | `ink` or `muted` |
| Row value (trailing) | `Font.capyRowValue` | 16 pt (`.callout`) | regular | `muted` |
| Footnote, caption | `Font.capyCaption` | 13 pt (`.footnote`) | regular | `muted` |
| Subhead over a group or column | `capySubhead()` | 13 pt (`.footnote`), sentence case | medium | `muted` |
| Labels inside graphics (axes, scales, value marks) | `Font.capyMicro` | 11 pt (`.caption2`) | medium | `muted` |
| Legend below a chart, a radar's values | `Font.capyLegend` | 12 pt (`.caption`) | regular | `muted` |
| Value | `ValueUnitText`, `Font.capyNum` / `capyNumL` | as its context (17 / 22 / 26 / 34 pt) | semibold | `ink` |
| Unit after a value | `ValueUnitText` | 0.85 em of the value in rows and lists, 0.68 em after a KPI or hero number | medium | `muted` |
| Hero number | `Font.capyHero(size:)`, `ValueUnitText` `.hero()` | 52–56 pt, SF Pro **Expanded** | semibold | `ink` |
| Tag | `Font.capyTag` | 13 pt (`.footnote`) | medium | per tag |

- Units are small and grey: `126,2` loud, `kg` quiet. `ValueUnitText` draws a value with its
  unit as one text; `ValueUnitText(formatted:)` takes a formatted string ("1 h 05 min") and
  draws its unit words small. Targets ("3 × 8 @ 8", "Suggestion 120–125 kg") are quiet
  (`muted`, regular: `CapyValueEmphasis.planned`); what was done is strong (`.done`).
- Section titles stay at 18 pt so the tab title and a screen's main number stay the loudest.
- SF Pro Expanded is for hero numbers only: the live ride's values, the set in focus, the
  rest timer, a lift's headline e1RM. Nowhere else.
- No all-caps labels: no `.textCase(.uppercase)`, no upper-cased strings for labels.
- Every text style follows Dynamic Type; fixed sizes only inside fixed-size graphics. Sizes
  between text styles scale with `@ScaledMetric` relative to a text style.
- Views name a role, never a raw text style: SwiftLint's `type_role` rejects `.font(.caption`,
  `.footnote`, `.subheadline`, `.body` and `.headline` outside `DesignSystem/`, and
  `fixed_font_size` rejects `.font(.system(size:` outside the design system, the PDF and the two
  share images; a symbol sized to a fixed circle or frame says so with
  `swiftlint:disable:next fixed_font_size`.

The font roles live in `CapybaraIOS/DesignSystem/CapyType.swift`.

## 4. Shapes and depth

Radii have a rank, and inner radii are concentric with their container (as in iOS 26):

| Element | Radius |
|---|---|
| Sheet | 38 |
| Card | 18 |
| Button | 14; the filigree primary button 12; a button inside a card 10 |
| Tile, chip, segmented control inside a card | 10 (its segments 8) |
| Tag | 7 |
| Round symbol button, tab bar | circle / capsule |

- **Hairline instead of shadow.** Every card and round button has a 0.5 pt `hairline` edge
  inside its shape (`strokeBorder`). Shadows only for things that float: the tab bar, sheets and
  the chart readout box. No glow, ever.
- Circles only for round symbol buttons (44 pt) and the system tab bar.
- Continuous corners (`style: .continuous`) everywhere.

The values live in `CapyTheme` (`CapybaraIOS/DesignSystem/CapyTheme.swift`): `radiusSheet`,
`radiusCard`, `radiusControl`, `radiusControlFiligree`, `radiusControlInCard`, `radiusChip`,
`radiusSegment`, `radiusTag`, `hairlineWidth`, and `concentric(_:inset:)` for a nested shape.
A card sets the environment value `capyInsideCard`, so a button inside it takes the in-card
radius by itself. The pieces that draw them:

| Piece | Use |
|---|---|
| `CapyCard`, `capyRimSurface()` | A card: `surface`, radius 18, hairline. |
| `capyCardBackground(_:)` | A card's shape with another fill (a hint band's caution wash). |
| `CapyRowGroup`, `CapyRowDivider`, `capyGroupRow()` | The one list card and its separators. |
| `PrimaryTintButton`, `PrimaryTintButtonStyle` | The primary button; `role: .destructive`, disabled greys out. The style takes `expands` (full width) and an optional `radius`; `CapyEmptyState`'s button is drawn by it. |
| `TintedPillButton` | A secondary button in the primary's shape and size (46 pt, 16 pt semibold), on `surfaceRaised`. |
| `CapyDashedButton` | An "add" row inside a screen, 48 pt, 16 pt semibold. |
| `CapySectionHeader` | A section title with an optional "All ›" link or adding plus on the right; `tabHint` for a link to another tab. |
| `CapyLinkMark` | A link's trailing mark: the chevron, or the arrow of a link that switches the tab. |
| `CapyRowChevron` | A row's chevron: `CapyLinkMark` at 13 pt semibold in `faint`. SwiftLint's `hand_built_chevron` rejects a chevron drawn by hand outside `DesignSystem/`. |
| `CapyChip`, `CapyFilterChip`, `capyChipBackground(isSelected:)` | Chips. |
| `CapyFigure` | A figure with its caption, free on a card; several in a `CapyTileRow`. |
| `CapyTag`, `capyTagBackground(_:)` | Tags; `CapyTag` without a tint is neutral, with `success` it is `successText` on `successTint`, with `caution` `cautionText` on `caution` at 14 %. |
| `CapyDatePicker` | A date field: `.chip` (forms, a plan or ride day), `.capsule` (the session header's neutral date tag). |
| `CapySegmented` | The shapes of a segmented control on the ground: the track at radius 14, its segments concentric inside a 2 pt inset. The screens' pickers still use the system's segmented style. |
| `CapyIconBadge` | A grey row symbol in a 22 pt box (`rowSymbol`), no plaque. |
| `CapyWeekMark`, `CapyWeekStrip`, `CapyWeekDayHeader`, `capyWeekDayLabel(isToday:)` | The week strips on Today and in Plan. |
| `CapySessionRowMark`, `CapyRowDivider(afterMark:)` | A session's week-strip mark at the head of a row on a block's page. |
| `BlockOutcomeRing` | The ring in a row of the earlier blocks. |

## 5. Grid and spacing

- **One left edge.** Titles, section titles, cards and footnotes all start 20 pt from the screen
  edge. Text inside a card starts 16 pt further in.
- An 8 pt grid (4 pt for fine steps): 4, 8, 12, 16, 20, 24, 32.
- Sections are 32 pt apart (`sectionGap`); a section title sits 10 pt above its card
  (`sectionTitleGap`).
- Rows are at least 44 pt tall (`rowHeight`; list rows 52 pt with a subtitle,
  `rowHeightWithSubtitle`); every tap target at least 44 × 44 pt (`minTarget`).
- Cards span the width between the two 20 pt edges.

## 6. Patterns

**Lists.** Related rows share one card (`CapyRowGroup`), separated by `separator` hairlines that
start at the text, as in the Plan tab (variant B). A row is: grey symbol (22 pt, `muted`), title
and optional subtitle, trailing value in `muted`, chevron in `faint`. No stack of one-row cards.
A list that is only there to find an item (the Ride tab's library and recent rides, all rides)
has no subtitle: one line with the title and a small graphic (the structure strip) or a short
trailing value (the day, "15 Dec"); the figures are on the item's page and in what VoiceOver
reads.

**Section titles.** A list gets its title above the card (`CapySectionHeader` on a tab root,
`BlockPageSection` on a block's pages), with "All ›" or the adding plus beside it: "Blocks",
"Library", "Recent rides", "Main lifts & variations", "Skipped", "Other versions". A card that is
one thing (a chart, a row of figures, a session, a prompt such as "Block complete") carries its
title inside, in the card title role (`StatsCardTitle`), with "Details ›" inside too: "Load",
"Training time", "Plan vs. actual", "Bike". A list's rows never repeat its title inside the card.

**Figures.** A number with its caption stands free on its card (`CapyFigure`): the figure 22 pt
semibold with its unit small (`ValueUnitText`, `.prominent`), the caption 13 pt in `muted` under
it, no box and no symbol. Several figures share one row (`CapyTileRow`, two a row at the
accessibility sizes): a ride's or a trained day's figures, the "Plan vs. actual" of a block's
"Done" page. Only a figure that deviates takes a color (`cautionText`). The tile grid and the
compare tiles below are patterns of their own and keep their tiles.

**Set table.** A strength exercise's sets read the same on a planned and a trained day
(`SetTableCard`, issue #1030): the exercise's strength mark (filled dot for a main lift, ring for a
variation, as in the live training view), the name as card title and the sets' short form
("4 × 6 @ 72.5 kg") in `muted` on the right; column subheads, then one row per set separated by
`separator` hairlines that start at the values. A planned set shows its number in `muted` and its
targets quiet (`.planned`); a done set a checkmark in `accentText` and its values strong (`.done`),
never green, which is for bests. Where a done set departed from its plan, the plan stands under
it in one `muted` caption. A main lift's e1RM and RPE go in one caption line at the card's foot.
No set bars and no raised row capsules: the bars belong to the live training view.

**Day head.** Every page of a day opens the same way (`DayPageHeader`, issue #1032): "Mon 21 Dec ·
Ride" (or Strength, or an imported activity's sport, with the block's week between) in `muted`, the
day's name in the tab title's size (a ride's name; a strength day's main lifts, else "Strength"; an
activity's name), then chips with its key figures. A control that acts on the day itself (the date
picker, Reopen) sits at the end of the date line. The step that begins a day is called "Start
training" or "Start ride" everywhere, one wide primary button under the plan; only Today's cards
say "Start". Edit mode on a planned day opens from a visible "Edit" in the toolbar, not from the ⋯
menu.

**Explanations.** No standing sentence that says what the screen already shows, where to tap or
where something else lives. A rule worth reading once (how a figure is made, what a band means)
sits behind a small ⓘ (`CapyInfoButton`, `muted`, 44 pt target) beside the title it explains,
or in the toolbar for a whole page, and opens as a popover; VoiceOver reads it as the button's
hint. A comparison row that has its own page shows one line (name, bar, change); its start and
end figures are on that page and in what VoiceOver reads. Confirmations and import previews keep
their sentences.

**Primary button.** The filigree button (`PrimaryTintButton`): 46 pt tall, radius 12 (10
inside a card), `tint` fill, label 16 pt semibold in `accentText`, optional leading symbol. One
per screen. Destructive: `destructive` on a 12 % red wash; disabled: `muted` on `surfaceRaised`.
Finish in a session's header is a 44 pt `tint` circle with the checkmark in `accentText`;
"Ride free" is a card with the bike in `ride` and a 36 pt `tint` circle with a play symbol. A
full `accent` fill with `onAccent` is kept for the rare spot that needs more weight than that.

**Secondary actions.** Text buttons in `accentText`; destructive ones in `destructive`. A
secondary button (`TintedPillButton`) has the primary's shape and size, 46 pt tall with its
label 16 pt semibold in `accentText`, on `surfaceRaised`. A dashed outline (1.5 pt, `ink` at
18 %, 48 pt tall, label 16 pt semibold in `accentText`) marks "add" rows inside a screen
(`CapyDashedButton`, "Add exercise"). A section on a tab root adds with a plus at the
right of its title instead, where "All ›" sits elsewhere (`CapySectionHeader`'s `addLabel`, in the link's
caption semibold `accentText`, a 44 pt target): "New block" and "Add athlete" in Plan.

**Links to another tab.** A link that switches to another tab, where Back doesn't lead back,
ends in `arrow.up.right` instead of the chevron (`CapyLinkMark`), in the chevron's size, weight
and color at that spot: "Block" on Today, "Progress" on an athlete's page. Its VoiceOver hint
names the tab ("Shows the sessions in Plan"). A card or button without a chevron, such as
Today's block card or "Block review", only gets the hint. A link that switches the tab only from
some tabs, like the weeks on a block's "Done" page, keeps the chevron where it stays.

**Pagers.** A card that pages sideways (the Plan tab's weeks) shows one 7 pt dot per page below
it, the shown page `ink`, the others `faint`, instead of a line of instructions.

**Chips.** 34 pt tall, radius 10, `surface` with a hairline; selected: `tint` fill, `accentText`
label, semibold, no hairline. A date that can be changed (`CapyDatePicker`, `.chip`) is
`accentText` on `tint` at radius 10; a fixed one `ink` on `surfaceRaised`. The session header's
date (`.capsule`) is a neutral tag: `muted` on `surface` with a hairline, radius 10.
Chips filter (muscles, categories, the measures in a chart); a range or a view (6 weeks · 6
months · 1 year · All, Trained · All) is picked with the segmented control.

**Tags.** 13 pt, padding 4 × 8, radius 7: success = `successText` on `successTint`; caution =
`cautionText` on `caution` at 14 %, only on a card; neutral = `muted` on `surfaceRaised`; a zone
= `ink` on the zone color at 22 %. A list row carries a tag only where something stands out
(an earlier block's session: a best, or a departure from the plan), so a row without one reads
as "as planned".

**Week strip.** Fine circles of 30 pt per session, in the session's data color: done = 15 %
fill with the symbol in the full color; planned = only a 1.25 pt ring at 55 %; an empty day = a
3 pt `faint` dot. Today = its date in a small `ink` circle with the ground's color as text. Both
strips, Today's and Plan's, head each day with the weekday letter over the date
(`CapyWeekDayHeader`) and show the marks without a name under them, so nothing is cut off in
seven columns. A block's page uses the same mark at the head of each session's row
(`CapySessionRowMark`, issue #1034), with missed in the caution yellow: one sign for done and
planned everywhere.

**Block ring.** A row of the earlier blocks is only the block's name, a ring and the chevron
(`BlockOutcomeRing`, issue #997): 24 pt across with a 3.5 pt line (both scale with the text) on
a `surfaceRaised` track, from twelve o'clock clockwise strength trained (`strength`), rides
trained (`ride`), missed (`caution`, dashed with "Differentiate Without Color") and skipped
(`faint`), each share as long as its count with a fine gap between neighbours; sessions still to
come leave the track empty. The row reads the figures to VoiceOver.

**Tile grid.** A screen that sums something up, like a block's page (`BlockOverviewScreen`),
shows tiles two a row (one at the accessibility type sizes), rows of equal height, each a
`surface` card with a hairline at radius 18 and one button. A tile answers one question: the
question 13 pt medium in `muted` with a `faint` chevron, a small graphic (36 pt tall, hidden from
VoiceOver), and at the bottom one figure (or two rows of figure and caption where two groups
never mix, such as main lifts with variations against accessories). The figure must be defined
for any amount of data (counts out of all, means), never a sentence that reads something into it;
the breakdown sits in a list a tap away. Direction is always in the sign, not in color alone;
`cautionText` only marks a figure that deviates.

**Compare tiles.** Where a card compares a few things side by side, like the last blocks on the
Load page (`LoadBlocksCard`), it holds small tiles two a row on `surfaceRaised` at radius 10,
without a chevron: each shows one measure, the chosen item's figure with its change in sign, a
small chart of all items (bars from zero for amounts, points on a line for values whose axis
can't start at zero) with a short label under each, and the chosen item's name. A tap on an item's
column, or swiping up and down with VoiceOver, picks it in every tile; the newest is chosen first.

**Widget and Live Activities.** Flat on the scheme's `surface`, no gradient. "This week" is the
app's week strip in small and draws its marks the same way (`CapyWeekMark`): done a 15 % fill
with the symbol in the data color, still to do a 1.25 pt ring at 55 % with the symbol in the full
data color, missed a `caution` wash and ring with the symbol in `cautionText`, skipped a `faint`
ring with a `muted` cross, a free day a 3 pt `faint` dot; the small size draws the circles
without symbols. Today's weekday letter sits in a small `ink` circle, the next session below in
`ink` with its day and time in `muted`. The rest and the ride Live Activities show their time
left as the hero number (SF Pro Expanded, 40 pt on the Lock Screen for its 160 pt height), their
label in `accentText` and what comes next or the target small in `muted`; the ride's interval
progress is a flat bar in `ride`. No heart rate on the Lock Screen. A running ride's Live
Activity carries a stale date (10 s after the interval's end, or 2:10 after the update on a free
ride, renewed at least every minute while the app runs); past it, it shows only the bike in
`muted` and "Open Capybara" in `ink` instead of a time that stood still.

**Charts.**

- The unit stands at the axis (top right of the chart), not in the title.
- Grid lines are solid `separator` hairlines; axis labels 10.5 pt `muted`.
- The trend is a 2.2 pt line in `strength` with a band of `strength` at 12 %; single sets are
  `faint` dots; a tracked reference (the 1RM) is a dashed `muted` line.
- Ride light / medium / hard are `ride` at 38 / 68 / 100 %; zones use the zone colors.
- Reading values: a finger shows a 1 pt `ink` line, a 4.5 pt dot with a `surface` ring, and a
  readout box (`surfaceRaised`, radius 8) with the value semibold and its date `muted`.
- A ride's planned segments are a profile chart, not a table (issue #989): a band above the bars
  holds the readout box, centred over the bar it names with the line down through it; the other
  bars step back to 30 %. Hold and move reads like every chart, a tap keeps a segment shown.
- A small legend below in 12 pt `muted` (`capyLegend`).

**Empty states.** Every empty area says in one sentence what appears there and offers exactly
one way to get it. Inside a card: a calm row with a grey symbol. A card with nothing yet: title,
one sentence, one primary button. A whole empty page: the fine Capybara line from the icon in
`faint`, title, sentence, button — instead of the system's empty view with an SF Symbol.

- One component, `CapyEmptyState` (`CapybaraIOS/DesignSystem/CapyEmptyState.swift`), with three
  styles: `.card(title, message:, action:)` (small 56 pt mark top right, full-width primary
  button), `.row(message, systemImage:, framed:)` (22 pt grey symbol, `muted` sentence, no
  button; `framed` gives it a one-row card in a plain scroll view) and `.page(title, message:,
  action:)` (96 pt mark in `faint` in the upper third, centred title and sentence, a hugging
  primary button).
- Copy: English, sentence case, never apologizing; it says what will appear ("Your rides appear
  here.") or how to get it.
- The button is optional. A state whose way forward already stands on the screen (an "Add" row,
  a toolbar button) or that has none ("Ride not found") shows none rather than a second copy.
- The mark is decoration and hidden from VoiceOver; the title is a header.
- Search without results keeps the system's `ContentUnavailableView.search`: it is the iOS
  pattern under a search field, names the query and offers no action that would compete with
  the field. `ContentUnavailableView` is used nowhere else.

**Settings rows** use the list pattern with grey symbols in two cards: Training, Devices and
Appearance; then Claude exchange, Backup and About. No sentence stands under them; a sub-screen
keeps at most one sentence under a group and puts the rest behind an ⓘ in its header.

## 7. Haptics

Every haptic confirms an action or reports something the athlete must know without looking. It
always comes with the motion it belongs to. Never continuous feedback: no tick per second, no
vibration while out of the target — one report, then quiet until something changes. If the
system's haptics are off, they are off here too; Reduce Motion keeps the haptics and turns the
motion into a crossfade.

| Moment | Where | Feel and motion | iOS haptic |
|---|---|---|---|
| Wheel clicks into place | Log set, day plan | a fine click per step | selection |
| Set saved | Save set | a short firm tap; the card settles, the set bar fills | impact medium |
| Last set of an exercise | Save set | a soft double pulse; the exercise folds into its "Done" row | success |
| Rest: 10 s left | Rest card | one light tap, once per rest (none when ±15 s or a start lands inside the last 10 s); the time turns `cautionText` | impact light |
| Rest over | Rest card, Live Activity | a double pulse; the bar runs full | success |
| Session finished | Finish button | success; a checkmark draws into the button | success |
| New record | Record card | success | success |
| Interval: 3, 2, 1 | Live ride | three light ticks, one per second | impact light |
| Interval change to hard | Live ride | a firm knock; the time switches softly | impact heavy |
| Interval change to easy | Live ride | a soft knock | impact soft |
| 10 s outside the target | Power, heart-rate, cadence card | one warning, again only after returning to the target | warning |
| Pick up and drop a session | Week strip in Plan | pick up light, a click over each day, drop medium, a day not allowed error | impact light / selection / impact medium / error |
| Toggle | ERG/Free, filter chips, periods | a click | selection |
| Form today ± | Planned ride | a click per step | selection |
| Delete confirmed | Confirmation dialogs | one warning | warning |

## 8. Motion

- **One spring for everything:** 0.35 s, little overshoot (`CapyTheme.Motion.move`). Numbers
  count over softly, cards settle, nothing bounces.
- Control state changes may use the short `Motion.tap`.
- **Reduce Motion:** every movement becomes a crossfade (`.opacity`); haptics stay.
- Transitions connect where things come from (issue #961). They only answer an action: none
  plays because a screen opens, none repeats, and none delays input (a control is live while it
  moves). Nothing breathes, pulses, draws itself in or grows in on appear: charts, bars and the
  current set stand still in their end state. These are the moments:

| Moment | Where | Motion | Reduce Motion |
|---|---|---|---|
| Set saved | The set strip on the current exercise's card | the strength fill grows up from the bar's foot; the next bar rises in `ink` | the fill fades in |
| Rest starts and ends | The rest card at the bottom of the session | it slides up from the bottom edge over the button and back down | a crossfade |
| Week, month, year | Training time and power curve in Progress | the picked segment slides over; bars and lines morph to the new period | in place |
| Interval change | The live ride's interval card | the segment name and the next line push up, "Interval x of n" and the time roll over | a crossfade |

**The one ambient exception** is the live session's recording dot in the session header
(`SessionHeaderView`): while the stopwatch runs, a 1 pt ring in `accentText` expands from the
7 pt dot every 2 s, like a recording light, so a glance tells a running clock from a stopped one.
It stops with the stopwatch and is absent under Reduce Motion. No other view repeats a motion.

Sessions open with a plain push, not the zoom navigation transition: the zoom brings its own
dismiss gestures, which bypass a ride's Back guard and would let a pull-down minimize a running
strength session (pausing its stopwatch), and iOS 26 still shows glitches on interactive back.
Revisit once that is solved.

## 9. System chrome

- The tab bar, toolbars, navigation and round symbol buttons in the header use the system's
  Liquid Glass. Content (cards, lists, charts, buttons in content) is flat.
- The system tint (`.tint`) is the applied scheme's `accentText`.
- Sheets use the system sheet with radius 38 and the screen's `background`.

## 10. Accepted exceptions

These deviate from the rules above on purpose; each is the only one of its kind.

- **Claude rows keep a colored symbol.** The Plan tab's rows that work with Claude ("Plan this
  week with Claude" and "Coach notes") show their symbol in `accentText`, as in the approved
  mockup, against principle 4's grey symbols: the color marks them as the way to Claude among
  the plain rows.
- **System List and Form sub-screens.** Settings, editors and pickers built on the system
  `List`/`Form` (e.g. Training settings, the exercise editor, the block form) keep the system's
  inset-grouped sections with its larger section radius instead of `CapyRowGroup` cards for now.
  They use `CapyTheme.background` as their ground (no system grouped grey) and `.textCase(nil)`,
  so no section header comes out in capitals. Moving them to row cards is a later step. A page
  that shows content (a block, an exercise list, a history) is never one of them: it is
  `ScrollView` + `CapyRowGroup` like Ride › All rides (issue #1034). Without a system list there
  is no swipe on a row; a row's delete or remove sits in its long-press menu.
