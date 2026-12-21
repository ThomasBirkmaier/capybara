import SwiftUI
import CapybaraTraining

// The type roles (issue #955, `docs/design/design-language.md` §3 "Type"). SF Pro in its default
// design everywhere, no SF Rounded and no all-caps labels. Three weights carry the hierarchy:
// regular for names and secondary information, semibold for numbers and card titles, bold only
// for the tab title. SF Pro Expanded is reserved for hero numbers.
//
// Every role follows Dynamic Type: roles whose size matches a text style are `Font` values built
// from that style; the few sizes between text styles (the 18 pt section title, hero numbers,
// values with their smaller unit) scale with `@ScaledMetric` relative to a text style.

// MARK: - Text roles

extension Font {
    /// Tab-root title ("Today", "Plan", "Progress"), 34 pt bold — the only bold role.
    static let capyTabTitle = system(.largeTitle, weight: .bold)
    /// The date above a tab title, 15 pt regular, in `muted`.
    static let capyTabDate = system(.subheadline)
    /// Pushed and sheet screen titles drawn in content, 20 pt semibold.
    static let capyScreenTitle = system(.title3, weight: .semibold)
    /// Card titles and exercise names on a card, 17 pt semibold.
    static let capyCardTitle = system(.headline, weight: .semibold)
    /// Row titles and prose, 17 pt regular.
    static let capyRowTitle = system(.body)
    /// A row's second line, 15 pt regular, in `muted`.
    static let capyRowSubtitle = system(.subheadline)
    /// Secondary row text, chips and small buttons, 15 pt regular.
    static let capyLabel = system(.subheadline)
    /// A row's trailing value ("3 × 8", "42 min"), 16 pt regular, in `muted`.
    static let capyRowValue = system(.callout).monospacedDigit()
    /// Footnotes, captions and tile captions, 13 pt regular, in `muted`.
    static let capyCaption = system(.footnote)
    /// A muted subhead over a group or column (Weight / Reps / RPE), 13 pt medium, sentence
    /// case. Apply through `capySubhead()`.
    static let capySubhead = system(.footnote, weight: .medium)
    /// The smallest text, inside graphics only: axis and scale labels, legends, a chart's
    /// value marks, 11 pt medium, tabular digits.
    static let capyMicro = system(.caption2, weight: .medium).monospacedDigit()
    /// A chart's legend below it and the value labels of a radar, 12 pt regular, in `muted`
    /// (design language §6 "Charts"). The one role at the `.caption` size.
    static let capyLegend = system(.caption)
    /// Status and value tags (`CapyTag`), 13 pt medium, tabular digits.
    static let capyTag = system(.footnote, weight: .medium).monospacedDigit()

    // Numbers are loud through weight and tabular digits, not through size. Their units go in
    // `ValueUnitText`, small and muted.

    /// A value in a row or list ("126,2"), 17 pt semibold.
    static let capyNum = system(.body, weight: .semibold).monospacedDigit()
    /// KPI tiles, the value in focus on a card, 1RM entries, 22 pt semibold.
    static let capyNumL = system(.title2, weight: .semibold).monospacedDigit()

    /// A hero number in SF Pro Expanded, semibold, tabular digits: the weight of the set in
    /// focus, the rest countdown, the live ride's current values and interval countdown. Pass a
    /// size from `@ScaledMetric` (relative to `.largeTitle`, base `CapyType.heroSize`) so it
    /// follows Dynamic Type. Nowhere else. For a hero with its unit, use `ValueUnitText` with
    /// `.hero()`.
    static func capyHero(size: CGFloat) -> Font {
        system(size: size, weight: .semibold).width(.expanded).monospacedDigit()
    }
}

/// Sizes of the scaled roles at the default text size.
enum CapyType {
    /// Section title inside a screen, scaled relative to `.title3`.
    static let sectionTitleSize: CGFloat = 18
    /// Hero numbers, scaled relative to `.largeTitle`.
    static let heroSize: CGFloat = 56
    /// The smaller hero (rest countdown, a hero beside other content).
    static let heroCompactSize: CGFloat = 52
    /// A unit after a value in a row or list, as a share of the value's size.
    static let unitRatioRow: CGFloat = 0.85
    /// A unit after a KPI or hero number.
    static let unitRatioLarge: CGFloat = 0.68
}

extension View {

    /// The section title role: 18 pt semibold, scaled with Dynamic Type relative to `.title3`.
    func capySectionTitle() -> some View {
        modifier(CapyScaledFont(
            size: CapyType.sectionTitleSize, relativeTo: .title3, weight: .semibold
        ))
    }

    /// The subhead role: a quiet 13 pt medium label in sentence case over a group or a column
    /// (Weight / Reps / RPE). The caller sets the color, `muted` as a rule.
    func capySubhead() -> some View {
        font(.capySubhead)
    }
}

/// A system font at a size between text styles that still follows Dynamic Type.
private struct CapyScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight

    init(size: CGFloat, relativeTo style: Font.TextStyle, weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight))
    }
}

// MARK: - Value + unit

/// How a value reads: what was done is strong, a plan or target is quiet (§3).
enum CapyValueEmphasis {
    /// Logged, measured or live: semibold in `ink` (or the given tint).
    case done
    /// A plan, target or suggestion: regular in `muted`.
    case planned
}

/// The size a `ValueUnitText` renders at, at the default text size; it scales with Dynamic Type
/// relative to `textStyle`.
struct CapyValueSize {
    let size: CGFloat
    let textStyle: Font.TextStyle
    /// The unit's size as a share of the value's.
    let unitRatio: CGFloat
    /// SF Pro Expanded (hero numbers only).
    let isExpanded: Bool

    /// A trailing value in a row, 16 pt.
    static let rowValue = CapyValueSize(size: 16, textStyle: .callout,
                                        unitRatio: CapyType.unitRatioRow, isExpanded: false)
    /// A value in a row or set row, 17 pt.
    static let row = CapyValueSize(size: 17, textStyle: .body,
                                   unitRatio: CapyType.unitRatioRow, isExpanded: false)
    /// A value standing out on a card or a small KPI tile, 22 pt.
    static let prominent = CapyValueSize(size: 22, textStyle: .title2,
                                         unitRatio: CapyType.unitRatioLarge, isExpanded: false)
    /// A KPI tile or summary figure, 26 pt.
    static let kpi = CapyValueSize(size: 26, textStyle: .title,
                                   unitRatio: CapyType.unitRatioLarge, isExpanded: false)
    /// A screen's headline number that isn't live (a lift's e1RM), 34 pt.
    static let large = CapyValueSize(size: 34, textStyle: .largeTitle,
                                     unitRatio: CapyType.unitRatioLarge, isExpanded: false)
    /// A hero number in SF Pro Expanded, 56 pt unless given another base size.
    static func hero(size: CGFloat = CapyType.heroSize) -> CapyValueSize {
        CapyValueSize(size: size, textStyle: .largeTitle,
                      unitRatio: CapyType.unitRatioLarge, isExpanded: true)
    }

    /// Any other size, e.g. a value inside a fixed-size graphic.
    static func custom(_ size: CGFloat, relativeTo textStyle: Font.TextStyle,
                       unitRatio: CGFloat = CapyType.unitRatioRow) -> CapyValueSize {
        CapyValueSize(size: size, textStyle: textStyle, unitRatio: unitRatio, isExpanded: false)
    }
}

/// A value with its unit as one text ("126,2 kg"): the value prominent with tabular digits, the
/// unit small (0.85 em in rows, 0.68 em after a KPI or hero number), medium, in `muted`.
/// Planned values read quiet, done values strong. One `Text`, so `lineLimit`,
/// `minimumScaleFactor` and `contentTransition` apply to both parts and VoiceOver reads
/// "126,2 kg". `init(formatted:)` takes a string that already carries its units ("1 h 05 min")
/// and draws its unit words small (`ValueUnitParts`).
/// The colors travel in the text itself, so an outer `foregroundStyle` doesn't reach it: pass
/// `tint` for a colored value; opacity still applies.
struct ValueUnitText: View {
    private let runs: [ValueUnitParts.Run]
    private let size: CapyValueSize
    private let emphasis: CapyValueEmphasis
    /// The value's color when done; nil = `ink`.
    private let tint: Color?

    @ScaledMetric private var pointSize: CGFloat

    init(_ value: String, unit: String? = nil, size: CapyValueSize = .row,
         emphasis: CapyValueEmphasis = .done, tint: Color? = nil) {
        var runs = [ValueUnitParts.Run(value, isUnit: false)]
        if let unit, !unit.isEmpty {
            runs.append(ValueUnitParts.Run("\u{202F}" + unit, isUnit: true))
        }
        self.init(runs: runs, size: size, emphasis: emphasis, tint: tint)
    }

    init(formatted: String, size: CapyValueSize = .row,
         emphasis: CapyValueEmphasis = .done, tint: Color? = nil) {
        self.init(runs: ValueUnitParts.runs(formatted), size: size, emphasis: emphasis, tint: tint)
    }

    private init(runs: [ValueUnitParts.Run], size: CapyValueSize,
                 emphasis: CapyValueEmphasis, tint: Color?) {
        self.runs = runs
        self.size = size
        self.emphasis = emphasis
        self.tint = tint
        _pointSize = ScaledMetric(wrappedValue: size.size, relativeTo: size.textStyle)
    }

    var body: some View {
        Text(Self.attributed(runs, pointSize: pointSize, size: size, emphasis: emphasis, tint: tint))
    }

    private static func attributed(
        _ runs: [ValueUnitParts.Run], pointSize: CGFloat, size: CapyValueSize,
        emphasis: CapyValueEmphasis, tint: Color?
    ) -> AttributedString {
        let weight: Font.Weight = emphasis == .done ? .semibold : .regular
        var valueFont = Font.system(size: pointSize, weight: weight)
        if size.isExpanded { valueFont = valueFont.width(.expanded) }
        let valueColor: Color = emphasis == .done ? (tint ?? CapyTheme.ink) : CapyTheme.muted
        let unitFont = Font.system(size: pointSize * size.unitRatio, weight: .medium)
        var result = AttributedString()
        for run in runs {
            var part = AttributedString(run.text)
            if run.isUnit {
                part.font = unitFont
                part.foregroundColor = CapyTheme.muted
            } else {
                part.font = valueFont.monospacedDigit()
                part.foregroundColor = valueColor
            }
            result.append(part)
        }
        return result
    }
}
