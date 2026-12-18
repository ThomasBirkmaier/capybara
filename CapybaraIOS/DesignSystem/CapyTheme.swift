import SwiftUI
import CapybaraTraining
import CapybaraDesignTokens

/// The iOS design language (docs/design/design-language.md): calm, flat surfaces, one accent fill
/// per screen, and color on data only for strength and ride. Every color here is a role that
/// resolves per color scheme (`AppearanceTheme`, Settings › Appearance) and per light/dark mode
/// (issue #954); the values live in the `CapybaraDesignTokens` package library.
enum CapyTheme {

    // MARK: - Color roles (issue #954)

    /// The screen's ground: pure black in dark mode.
    static let background = ThemeColorResolver.role { $0.background }
    /// Card fill — the base container of every screen section.
    static let surface = ThemeColorResolver.role { $0.surface }
    /// Chips, tiles, tracks and other elements sitting *on* a card.
    static let surfaceRaised = ThemeColorResolver.role { $0.raised }
    /// Primary text and symbols.
    static let ink = ThemeColorResolver.role { $0.ink }
    /// Secondary text, units and captions.
    static let muted = ThemeColorResolver.role { $0.muted }
    /// Chevrons, placeholders and empty markers — never text that must be read.
    static let faint = ThemeColorResolver.role { $0.faint }
    /// Hairlines and row separators inside a card.
    static let separator = ThemeColorResolver.role { $0.separator }
    /// The 0.5 pt edge of cards and round buttons.
    static let hairline = ThemeColorResolver.role { $0.hairline }
    /// The accent fill: one per screen (the primary action, a selected state).
    static let accent = ThemeColorResolver.role { $0.accent }
    /// Text and symbols on an `accent` fill.
    static let onAccent = ThemeColorResolver.role { $0.onAccent }
    /// Links, checkmarks and text in the accent hue on cards and the ground.
    static let accentText = ThemeColorResolver.role { $0.accentText }
    /// The quiet accent wash behind the primary button and selected chips.
    static let tint = ThemeColorResolver.role { $0.tint }
    /// Data color of strength training (week marks, charts, block card).
    static let strength = ThemeColorResolver.role { $0.strength }
    /// Data color of rides; light/medium/hard are this color at 38/68/100 %.
    static let ride = ThemeColorResolver.role { $0.ride }

    // MARK: - Fixed colors (the same in every scheme)

    /// Zone `number` (1 … 7) of power and heart rate; the same color in every scheme. A number
    /// outside clamps to the nearest zone.
    static func zone(_ number: Int) -> Color {
        zones[min(max(number, 1), zones.count) - 1]
    }
    /// Z1 … Z7, built once: charts ask for a zone per bar and per frame, and each dynamic color
    /// would otherwise be a new `UIColor`.
    private static let zones: [Color] = (1...FixedPalette.zoneCount).map { number in
        ThemeColorResolver.fixed { $0.zone(number) }
    }
    /// The small heart beside a heart rate.
    static let heartRate = ThemeColorResolver.fixed { $0.heartRate }
    /// Done, gained, a record — the only green in the app.
    static let success = ThemeColorResolver.fixed { $0.success }
    /// The wash behind a success tag.
    static let successTint = ThemeColorResolver.fixed { $0.successTint }
    /// Success as text on `successTint` (a success tag's label): a deeper green in light mode,
    /// so it reaches 4.5:1 on the wash.
    static let successText = ThemeColorResolver.fixed { $0.successText }
    /// Caution as a fill and in hint bands (issue #525): the zone-4 yellow, so a hint reads in
    /// the same language as the ride screens.
    static let caution = zone(4)
    /// Caution as a text color (hint titles): a deep amber in light mode, the yellow in dark mode.
    static let cautionText = ThemeColorResolver.fixed { $0.caution }
    /// Destructive actions keep the system red.
    static let destructive = Color.red
    /// Dimming wash for muted overlays sitting above content (the minimized-session peek bar,
    /// the 1RM celebration since #212) — a fixed black wash, not a themed surface. 0.72 so light
    /// foregrounds on it clear WCAG AA over a light ground: white at 0.85 ≈ 7.4:1.
    static let scrim = Color.black.opacity(0.72)

    // MARK: - Fixed-scheme colors

    /// `role` of `theme`, still following light/dark — for the Appearance previews, which show
    /// each scheme before it applies.
    static func color(
        of theme: AppearanceTheme, _ role: @escaping @Sendable (ThemePalette) -> ThemeColor
    ) -> Color {
        ThemeColorResolver.role(of: theme, role)
    }

    /// The system tint (`.tint`) of `theme`: its accent text, so toolbar buttons, links and
    /// checkmarks read on every ground. System controls draw white on their tint (a toggle's
    /// knob, a date picker's chosen day), so a scheme whose accent needs dark text on it
    /// (Graphite dark, a white accent) tints them in its `strength` color instead. Built once per
    /// scheme, so the root's `.tint` gets the same color on every body run.
    static func systemTint(for theme: AppearanceTheme) -> Color {
        systemTints[theme] ?? accentText
    }

    /// The applied scheme's `systemTint`, for a control drawn outside the root's `.tint` (a
    /// popover's graphical date picker).
    static var controlTint: Color {
        systemTint(for: ThemeRuntime.theme)
    }

    private static let systemTints: [AppearanceTheme: Color] = Dictionary(
        uniqueKeysWithValues: AppearanceTheme.allCases.map { theme in
            (theme, ThemeColorResolver.role(of: theme) { palette in
                palette.onAccent == ThemeColor(0xFFFFFF) ? palette.accentText : palette.strength
            })
        }
    )

    // MARK: - Spacing & layout (§2.2) — the only allowed paddings/gaps

    static let space4: CGFloat = 4
    static let space8: CGFloat = 8
    static let space12: CGFloat = 12
    static let space16: CGFloat = 16
    static let space20: CGFloat = 20
    static let space24: CGFloat = 24
    static let space32: CGFloat = 32

    /// Horizontal screen inset: titles, section titles, cards and footnotes all start here.
    static let screenMargin: CGFloat = 20
    /// Text inside a card starts this far in from the card's edge.
    static let cardPadding: CGFloat = 16
    /// The same 16 pt, named for where a row's text starts inside a card.
    static let textInset: CGFloat = cardPadding
    /// Between cards.
    static let cardGap: CGFloat = 16
    /// Between logical sections (design language §5).
    static let sectionGap: CGFloat = 32
    /// A section title sits this far above its card.
    static let sectionTitleGap: CGFloat = 10
    /// Inside cards.
    static let rowGap: CGFloat = 12
    /// A row's minimum height; a list row with a subtitle gets `rowHeightWithSubtitle`.
    static let rowHeight: CGFloat = 44
    static let rowHeightWithSubtitle: CGFloat = 52

    // MARK: - Shapes (design language §4, issue #956)
    // Radii have a rank, and inner radii are concentric with their container.

    /// The system sheet.
    static let radiusSheet: CGFloat = 38
    /// Cards and row groups.
    static let radiusCard: CGFloat = 18
    /// Buttons and input surfaces on the ground.
    static let radiusControl: CGFloat = 14
    /// The filigree primary button (`PrimaryTintButton`) on the ground.
    static let radiusControlFiligree: CGFloat = 12
    /// A button inside a card.
    static let radiusControlInCard: CGFloat = 10
    /// Tiles, chips and a segmented control inside a card.
    static let radiusChip: CGFloat = 10
    /// The segments of a segmented control, and a day's highlight in a week strip.
    static let radiusSegment: CGFloat = 8
    /// Tags (`CapyTag`).
    static let radiusTag: CGFloat = 7
    /// The edge of cards, round buttons and chips: drawn inside the shape (`strokeBorder`).
    static let hairlineWidth: CGFloat = 0.5
    /// The filigree primary button's height.
    static let primaryButtonHeight: CGFloat = 46
    /// The box of a grey row symbol (`CapyIconBadge`).
    static let rowSymbol: CGFloat = 22

    /// A button's or input's shape on the ground (`radiusControl`).
    static var controlShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radiusControl, style: .continuous)
    }

    /// The radius of a shape set `inset` points into a container with radius `outer`, so both
    /// corners share one center (concentric corners, as in iOS 26).
    static func concentric(_ outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(outer - inset, 0)
    }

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

// MARK: - Depth (design language §4, issue #956)

/// Elevation levels. Depth comes from a 0.5 pt `hairline` inside the shape, never from a shadow
/// (issue #803, #956): cards and overlays alike are flat `surface` with a hairline. Only the
/// system's floating chrome (the tab bar, sheets) casts one.
enum CapyElevation {
    /// e1 — cards.
    case card
    /// e2 — overlays: menus, celebration, dialogs. Raised a touch in dark mode so it separates
    /// from the cards below without a shadow.
    case overlay

    /// The fill for the level in the given scheme (`surface`, or `surfaceRaised` for an overlay
    /// in dark mode).
    func fill(for colorScheme: ColorScheme) -> Color {
        guard colorScheme == .dark else { return CapyTheme.surface }
        switch self {
        case .card: return CapyTheme.surface
        case .overlay: return CapyTheme.surfaceRaised
        }
    }
}

private struct CapyElevatedBackground: ViewModifier {
    let level: CapyElevation
    var radius: CGFloat = CapyTheme.radiusCard

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background(
            shape
                .fill(level.fill(for: colorScheme))
                .overlay(shape.strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
        )
    }
}

extension EnvironmentValues {
    /// Whether the view sits inside a card (`CapyCard`, `CapyRowGroup`): buttons then take the
    /// smaller in-card radius (`radiusControlInCard`) so their corners stay concentric.
    @Entry var capyInsideCard = false
}

extension View {

    /// The card surface (issue #956): flat `surface` at `radiusCard` with a 0.5 pt `hairline`
    /// inside its edge; no shadow, rim light or glow (issue #803).
    func capyRimSurface(radius: CGFloat = CapyTheme.radiusCard) -> some View {
        modifier(CapyRimSurface(radius: radius))
    }

    /// A card's shape with another fill (issue #956), like a hint band's caution wash: `fill` at
    /// `radiusCard` with the 0.5 pt `hairline` inside its edge.
    func capyCardBackground(_ fill: some ShapeStyle) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusCard, style: .continuous)
            shape
                .fill(fill)
                .overlay(shape.strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
        }
    }

    /// Elevated rounded-rect surface: the level's fill with a hairline edge; no shadow at any
    /// level (issues #803, #956).
    func capyElevatedBackground(
        _ level: CapyElevation = .card,
        radius: CGFloat = CapyTheme.radiusCard
    ) -> some View {
        modifier(CapyElevatedBackground(level: level, radius: radius))
    }

    /// Themed `List` surface: swaps the system grouped background for the scheme's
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
    /// total-tonnage chip (`BlockStatisticsScreen`) — issue #337: a `radiusChip` (10 pt, #956) rounded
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

    func body(content: Content) -> some View {
        // Flat in both appearances (issue #803): no shadow and no rim light. A 0.5 pt hairline
        // inside the edge sets the card off the ground (issue #956).
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background(
            shape
                .fill(CapyTheme.surface)
                .overlay(shape.strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
        )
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
