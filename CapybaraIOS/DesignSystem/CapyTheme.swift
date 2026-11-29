import SwiftUI
import CapybaraTraining

/// The iOS design language — "quiet gallery, loud numbers" (docs/design/design-language.md §2):
/// calm near-monochrome lilac rooms in which the athlete's numbers are the only loud thing.
/// Soft lilac surfaces, rounded cards, one purple→pink signature gradient per screen, values in
/// SF Rounded monospaced numerals. All colors are adaptive asset-catalog sets (light + dark
/// variants live in Assets.xcassets).
enum CapyTheme {

    // MARK: - Semantic colors (§2.3)

    static let background = Color("CapyBackground")
    /// Training-sheet surface tier (issue #191): in dark mode one just-perceptible step above
    /// `background` so the full-height session sheet reads as its own layer over the dimmed
    /// root; in light mode identical to `background` (the sheet tier only exists in the dark ramp).
    static let sheetBackground = Color("CapySheet")
    /// Card fill — the base container of every screen section.
    static let surface = Color("CapyCard")
    /// Chips, tiles, and other elements sitting *on* a card.
    static let surfaceRaised = Color("CapyCardSecondary")
    /// Interactive tint and selected states (the brand purple).
    static let accent = Color("CapyPurple")
    /// Value highlights only — chip accents, "Next" badges (the brand pink).
    static let accentAlt = Color("CapyPink")
    /// Quiet accent wash for fixed-accent tint sites (active-card fills, the add-set row) —
    /// named so those call sites don't repeat the `accent.opacity(0.12)` literal. Sites that
    /// take an arbitrary caller-supplied `tint` (e.g. `TintedPillButton`) keep `tint.opacity(0.12)`
    /// inline since they aren't always `accent`.
    static let accentTintQuiet = accent.opacity(0.12)
    /// Brand-tuned mint for completed/PR-positive states — the only green in the app.
    static let success = Color("CapySuccess")
    /// Caution yellow for hint bands and "stalled" chips (issue #525) — the ride's zone-4 hue,
    /// so a hint reads in the same language as the ride screens.
    static let caution = Color(red: 242 / 255, green: 201 / 255, blue: 76 / 255)
    /// Caution as a text color (hint titles): the yellow itself on dark surfaces, a deep amber in
    /// light mode, where the yellow would sit at ~1.6:1 on the light background. The amber
    /// (#8A6200) clears WCAG AA (≥ 4.5:1) on the 10 % caution band over `background`.
    static let cautionText = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 242 / 255, green: 201 / 255, blue: 76 / 255, alpha: 1)
            : UIColor(red: 138 / 255, green: 98 / 255, blue: 0, alpha: 1)
    })
    /// Deload weeks in profile strips (issue #525) — the ride's zone-2 blue, the one blue the
    /// app keeps: it marks recovery, never interaction.
    static let deload = Color(red: 92 / 255, green: 184 / 255, blue: 217 / 255)
    /// The blue end of the app icon's gradient (blue → purple → pink), used only by the launch
    /// intro's mark (issue #641): #49A8FF in dark mode, #3E8BEA in light mode.
    static let introBlue = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 73 / 255, green: 168 / 255, blue: 255 / 255, alpha: 1)
            : UIColor(red: 62 / 255, green: 139 / 255, blue: 234 / 255, alpha: 1)
    })
    /// Destructive actions keep the system red.
    static let destructive = Color.red
    /// Hairlines and row separators: primary label at 8 % (dark) / 10 % (light).
    static let separator = Color("CapySeparator")
    /// Dimming wash for muted overlays sitting above content (the minimized-session peek bar,
    /// the 1RM celebration since #212) — not asset-catalog-backed since it's a fixed black wash
    /// rather than an adaptive surface. 0.72 so light foregrounds on it clear WCAG AA over the
    /// light `CapyBackground` (#F6F4FA): white at 0.85 ≈ 7.4:1, at 0.6 ≈ 4.6:1.
    static let scrim = Color.black.opacity(0.72)

    /// The signature gradient. Budget: **one element per screen** — the single thing that
    /// matters there (Start hero, active-set outline, Finish, PR button).
    static let gradient = LinearGradient(
        colors: [accent, accentAlt],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    /// Ambient depth (§1 move 3): a barely-there radial lilac wash behind a screen's top
    /// region — dark *and* light — so the room gets air without anything shouting.
    static let backgroundWash = RadialGradient(
        colors: [accent.opacity(0.06), .clear],
        center: .top, startRadius: 0, endRadius: 480
    )

    // MARK: - Spacing & layout (§2.2) — the only allowed paddings/gaps

    static let space4: CGFloat = 4
    static let space8: CGFloat = 8
    static let space12: CGFloat = 12
    static let space16: CGFloat = 16
    static let space20: CGFloat = 20
    static let space24: CGFloat = 24
    static let space32: CGFloat = 32

    /// Horizontal screen inset.
    static let screenMargin: CGFloat = 20
    static let cardPadding: CGFloat = 16
    /// Between cards.
    static let cardGap: CGFloat = 16
    /// Between logical sections.
    static let sectionGap: CGFloat = 24
    /// Inside cards.
    static let rowGap: CGFloat = 12

    /// The classic e1 card (`CapyCardStyle.classic`, still used by the ride screens).
    static let radiusCard: CGFloat = 20
    /// The ride-style card (`CapyCardStyle.rim`, issue #525) — the radius the ride's metric
    /// cards and hero button already use.
    static let radiusCardRim: CGFloat = 22
    /// Round tinted icon badge in card headers and settings rows (`CapyIconBadge`).
    static let iconBadge: CGFloat = 28
    /// Buttons and input surfaces.
    static let radiusControl: CGFloat = 14
    static let radiusChip: CGFloat = 12

    /// Hard floor for anything tappable (44×44 pt).
    static let minTarget: CGFloat = 44

    // MARK: - Motion (§2.5)

    enum Motion {
        /// Control state changes, chips, steppers.
        static let tap = Animation.snappy(duration: 0.2)
        /// Card snap, row insert/delete, sheet content.
        static let move = Animation.spring(response: 0.35, dampingFraction: 0.85)
        /// PR overlay **only** — one gentle spring, no bounce (issue #212).
        static let celebrate = Animation.spring(response: 0.4, dampingFraction: 0.85)

        // Ambient motion (issue #525), the timings the ride view already uses. Every modifier in
        // `CapyMotion.swift` drops to its static end state under Reduce Motion.

        /// Half a breath: the current item fades out and back in over 3.2 s.
        static let breathe = Animation.easeInOut(duration: 1.6).repeatForever(autoreverses: true)
        /// The live dot's expanding ring.
        static let pulse = Animation.easeOut(duration: 2).repeatForever(autoreverses: false)
        /// A chart line drawing itself in from the leading edge.
        static let drawIn = Animation.easeOut(duration: 1.4)
        /// Bars growing to their height when they appear; `index` staggers siblings.
        static func growIn(index: Int = 0) -> Animation {
            .spring(response: 0.7, dampingFraction: 0.85).delay(Double(index) * 0.05)
        }

        // Launch intro "Line" (issue #641): the icon's line draws itself on a cold start, the bars
        // grow, the mark dissolves and Today rises. Thomas chose half the designed speed, so
        // every start and duration is twice the mockup's and the springs' response is doubled
        // (same damping, so the same shape, just slower). Starts are seconds from the first frame.

        /// The outline draws in (`trim` 0 → 1).
        static let introOutline = Animation.timingCurve(0.65, 0, 0.35, 1, duration: 0.92)
        /// Bar `index` (0…2) grows from the ground line.
        static func introBar(index: Int) -> Animation {
            .spring(response: 0.64, dampingFraction: 0.78).delay(0.40 + Double(index) * 0.12)
        }
        /// Eye and nose fade in.
        static let introFace = Animation.easeOut(duration: 0.28).delay(0.68)
        /// When the mark leaves, the surface fades and Today starts to rise.
        static let introExitStart: Double = 1.24
        /// The finished mark grows by 8 % and fades.
        static let introMarkExit = Animation.easeIn(duration: 0.36).delay(introExitStart)
        /// The intro's surface fades out over Today.
        static let introVeilDuration: Double = 0.40
        static let introVeil = Animation.easeOut(duration: introVeilDuration).delay(introExitStart)
        /// Today's section `index` (header, sessions, "This week") rises 16 pt into place,
        /// 120 ms after the one above it. Counted from `introExitStart`.
        static func introRise(index: Int) -> Animation {
            .spring(response: 0.9, dampingFraction: 0.9).delay(Double(index) * 0.12)
        }
        /// The rising section's fade-in, alongside `introRise`.
        static func introRiseFade(index: Int) -> Animation {
            .linear(duration: 0.4).delay(Double(index) * 0.12)
        }
        /// Reduce Motion: the finished mark holds this long, then the surface fades linearly.
        static let introReducedHold: Double = 0.25
        static let introReducedFade: Double = 0.25
        /// Skipped (a file opened the app): the surface just fades.
        static let introSkip = Animation.easeOut(duration: 0.2)

        /// Reduce-Motion degrade: spatial movement becomes an opacity-friendly crossfade.
        static func move(reduceMotion: Bool) -> Animation {
            reduceMotion ? .easeInOut(duration: 0.2) : move
        }

        /// Reduce-Motion degrade for the celebration.
        static func celebrate(reduceMotion: Bool) -> Animation {
            reduceMotion ? .easeInOut(duration: 0.2) : celebrate
        }
    }
}

// MARK: - Elevation (§2.4)

/// Elevation levels. Dark mode has no visible shadows on the near-black background, so raised
/// surfaces elevate via a white tint mixed into the fill; light mode keeps soft shadows.
enum CapyElevation {
    /// e1 — cards.
    case card
    /// e2 — overlays: menus, celebration, dialogs.
    case overlay

    /// The elevated fill for `surface` in the given scheme (identity in light mode).
    func fill(for colorScheme: ColorScheme) -> Color {
        guard colorScheme == .dark else { return CapyTheme.surface }
        switch self {
        case .card: return CapyTheme.surface.mix(with: .white, by: 0.04)
        case .overlay: return CapyTheme.surface.mix(with: .white, by: 0.08)
        }
    }
}

private struct CapyElevatedBackground: ViewModifier {
    let level: CapyElevation
    var radius: CGFloat = CapyTheme.radiusCard

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(level.fill(for: colorScheme))
                .shadow(color: shadowColor, radius: shadowRadius, y: shadowY)
        )
    }

    private var shadowColor: Color {
        switch (level, colorScheme) {
        case (.card, .dark): .clear
        case (.card, _): .black.opacity(0.06)
        case (.overlay, .dark): .black.opacity(0.40)
        case (.overlay, _): .black.opacity(0.18)
        }
    }

    private var shadowRadius: CGFloat { level == .card ? 12 : 24 }
    private var shadowY: CGFloat { level == .card ? 4 : 8 }
}

/// Dynamic extension of §2.4 elevation: where `CapyElevation` is a fixed per-surface level,
/// "lift" is an animatable 0…1 `intensity` — a card can crossfade smoothly into and out of
/// depth (e.g. focus gain/loss in `SnapCardStack`) rather than snapping between two fixed
/// elevation states. `variant` layers a state on top of `intensity`: `.pressed` is the
/// press-down look for follow-up interactive surfaces, `.floating` is the picked-up look
/// driving the hold-and-drag reorder's lifted card (issue #289) — see `CardLift.Variant`. Dark
/// recipe (issue #191, extending #184): rim light + tight white bloom + tint, no black shadow —
/// on the black-anchored dark ramp a shadow reads as mud, not depth.
private struct CapyLift: ViewModifier {
    let intensity: Double
    var variant: CardLift.Variant = .none
    var radius: CGFloat = CapyTheme.radiusCard

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let style = CardLift.style(intensity: intensity, variant: variant, isDark: colorScheme == .dark)
        content
            .background(
                // Shadow (light) and bloom (dark) both live on a background rect, never on
                // `.shadow` directly on content — a semi-transparent dimmed card mid-animation
                // must not cast per-glyph shadows. The fill fades in with intensity so it stays
                // invisible at the neutral rest state.
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(CapyElevation.card.fill(for: colorScheme).opacity(intensity))
                    .shadow(
                        color: .black.opacity(style.shadowOpacity),
                        radius: style.shadowRadius,
                        y: style.shadowYOffset
                    )
                    .shadow(
                        color: .white.opacity(style.bloomOpacity),
                        radius: style.bloomRadius,
                        y: 0
                    )
            )
            .overlay(
                // Dark-mode bloom wash: a faint white tint instead of a shadow, matching §2.4's
                // "no visible shadows on near-black" rule.
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.white.opacity(style.tintOpacity))
                    .allowsHitTesting(false)
            )
            .overlay(
                // Dark-mode rim: a top-weighted light edge — "light edge on a physical object" —
                // so the focused card separates from the near-black stack without a shadow.
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(style.rimOpacity),
                                     Color.white.opacity(style.rimOpacity * 0.35)],
                            startPoint: .top, endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            )
            .scaleEffect(style.scale)
    }
}

// MARK: - Type roles (§2.1) — Dynamic Type text styles, never fixed sizes

extension Font {
    /// Tab-root titles (Start greeting, Planning, History, Settings).
    static let capyDisplay = system(.largeTitle, weight: .bold)
    /// Pushed/sheet screen titles (inline nav).
    static let capyScreenTitle = system(.title3, weight: .semibold)
    /// Exercise/card headers.
    static let capyCardTitle = system(.headline, weight: .semibold)
    /// Prose, row labels.
    static let capyBody = system(.body)
    /// Secondary row text, chips.
    static let capyLabel = system(.subheadline, weight: .medium)
    /// Footnotes, tile captions.
    static let capyCaption = system(.caption, weight: .medium)
    /// Column headers, section eyebrows — apply via `capyOverline()` (adds case + tracking).
    static let capyOverline = system(.caption2, weight: .semibold)

    // Numbers are the loud thing — but "loud, not too loud": they stand out through the
    // rounded design, weight and monospacing, not through maximal size.

    /// 1RM celebration and a *single* hero KPI per screen — nowhere else.
    static let capyNumXL = system(.largeTitle, design: .rounded, weight: .bold).monospacedDigit()
    /// Active set value, KPI tiles, 1RM entries.
    static let capyNumL = system(.title2, design: .rounded, weight: .bold).monospacedDigit()
    /// Set-row values, list values.
    static let capyNum = system(.body, design: .rounded, weight: .semibold).monospacedDigit()

    // Ride-style roles (issue #525): SF Rounded, heavy. The roles above stay as they are because
    // the ride screens use them; screens adopting the new look use these plus
    // `capyRoundedType()` for everything else.

    /// In-content tab titles ("Heute", "Plan", "Fortschritt"), 34 pt heavy.
    static let capyTabTitle = system(.largeTitle, design: .rounded, weight: .heavy)
    /// Section titles inside a screen, 22 pt heavy.
    static let capySectionTitle = system(.title2, design: .rounded, weight: .heavy)
    /// Card headers, 17 pt heavy.
    static let capyCardHeading = system(.headline, design: .rounded, weight: .heavy)
    /// Status and value tags (`CapyTag`), 12 pt heavy.
    static let capyTag = system(.caption, design: .rounded, weight: .heavy).monospacedDigit()
}

extension View {

    /// The `overline` type role: uppercase caption2 semibold with a touch of tracking, for
    /// column headers (Weight/Reps/RPE) and section eyebrows.
    func capyOverline() -> some View {
        font(.capyOverline)
            .textCase(.uppercase)
            .tracking(0.6)
    }

    /// Ride-style typography for a whole screen (issue #525): every system font below that
    /// doesn't name its own design renders in SF Rounded, digits stay tabular.
    func capyRoundedType() -> some View {
        fontDesign(.rounded)
            .monospacedDigit()
    }

    /// The ride-style card surface (`CapyCardStyle.rim`, issue #525): flat `surface` at
    /// `radiusCardRim`. Dark mode draws a top-weighted 1 pt rim light (white 10 % fading out)
    /// instead of a shadow; light mode keeps the soft e1 shadow.
    func capyRimSurface(radius: CGFloat = CapyTheme.radiusCardRim) -> some View {
        modifier(CapyRimSurface(radius: radius))
    }

    /// Elevated rounded-rect surface per §2.4 — card fill plus scheme-appropriate depth
    /// (soft shadow in light, white surface tint in dark).
    func capyElevatedBackground(
        _ level: CapyElevation = .card,
        radius: CGFloat = CapyTheme.radiusCard
    ) -> some View {
        modifier(CapyElevatedBackground(level: level, radius: radius))
    }

    /// The animatable "lift" token (dynamic extension of §2.4, issue #184): shadow (light) or
    /// rim light + tight white bloom + tint (dark, issue #191) plus scale, driven by `intensity`
    /// (0…1, clamped) so depth can crossfade smoothly rather than snap between fixed elevation
    /// levels. `variant` is `.pressed`, the press-down look reserved for follow-up interactive
    /// surfaces, or `.floating`, the picked-up look for the hold-and-drag reorder's lifted card
    /// (issue #289) — see `CardLift.Variant`.
    func capyLift(
        intensity: Double,
        variant: CardLift.Variant = .none,
        radius: CGFloat = CapyTheme.radiusCard
    ) -> some View {
        modifier(CapyLift(intensity: intensity, variant: variant, radius: radius))
    }

    /// Themed `List` surface: swaps the system grouped background for the lilac
    /// `CapyTheme.background` so list-based screens match Start and training mode.
    func capyListBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(CapyTheme.background)
    }

    /// Themed list row: card-colored background instead of the system row color.
    func capyListRow() -> some View {
        listRowBackground(CapyTheme.surface)
    }

    /// The raised-chip background shared by the Statistics screen's muscle-group rows
    /// (`MuscleGroupListView`), per-muscle contribution rows (`MuscleGroupDetailSheet`) and the
    /// total-tonnage chip (`BlockStatisticsScreen`) — issue #337: a `radiusChip` rounded
    /// rectangle filled with `surfaceRaised`, at 14pt horizontal / `space12` vertical padding.
    /// Unifies three hand-copied recipes whose vertical padding had drifted to 12/12/10pt: 12
    /// was picked as the one true value since it's both the majority of the three AND already a
    /// named spacing token, so the total-tonnage chip is the one that moves (10 → 12).
    func capyRaisedChipBackground() -> some View {
        modifier(CapyRaisedChipBackground())
    }
}

private struct CapyRimSurface: ViewModifier {
    let radius: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let isDark = colorScheme == .dark
        content
            .background(
                shape
                    .fill(CapyTheme.surface)
                    .shadow(color: isDark ? .clear : .black.opacity(0.06), radius: 12, y: 4)
            )
            .overlay {
                // Dark mode only (issue #563): in light mode this stroke ran from fully
                // transparent white to clear, invisible, yet every card rasterised its gradient
                // again on each frame of the next-set breathing animation, measured as more than
                // half of the training screen's main-thread time in the simulator.
                if isDark {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.10), .clear],
                                startPoint: .top, endPoint: .center
                            ),
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct CapyRaisedChipBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, CapyTheme.space12)
            .background(
                RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                    .fill(CapyTheme.surfaceRaised)
            )
    }
}
