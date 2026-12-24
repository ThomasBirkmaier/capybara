import SwiftUI
import Charts
import CapybaraTraining

// Issue #594: the training load on the Progress tab — the "Load" card (replacing the tonnage
// card) and the wording both it and the detail page (`ProgressLoadScreen.swift`, issue #1003)
// share. Every figure comes from `TrainingLoad` in the package; the views only draw it.

// MARK: - Card

/// Today's fitness, fatigue and form, and the last 12 weeks as bars stacked by strength and ride.
struct ProgressLoadCard: View {
    let overview: TrainingLoad.Overview
    let openDetails: () -> Void

    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 110

    private var weeks: [TrainingLoad.Week] { Array(overview.weeks.suffix(12)) }

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack {
                    StatsCardTitle("Load")
                    Spacer()
                    // Without any training the page behind it would be empty too.
                    if overview.today != nil { detailsLink }
                }
                if let today = overview.today {
                    LoadCurveFigures(day: today)
                    LoadWeekBars(weeks: weeks)
                        .frame(height: chartHeight)
                    HStack(spacing: CapyTheme.space12) {
                        StatsLegendEntry(color: LoadText.strengthColor, label: String(localized: "Strength"))
                        StatsLegendEntry(color: LoadText.rideColor, label: String(localized: "Ride"))
                        Spacer()
                        Text(verbatim: CountText.weeks(weeks.count))
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                    }
                } else {
                    Text("Log a session or import a ride to see your load.")
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
    }

    private var detailsLink: some View {
        Button(action: openDetails) {
            HStack(spacing: 2) {
                Text("Details")
                CapyLinkMark()
                    .accessibilityHidden(true)
            }
            .font(.capyCaption.weight(.semibold))
            .foregroundStyle(CapyTheme.accentText)
            // A full target without making the title row taller.
            .padding(.vertical, CapyTheme.space12)
            .padding(.leading, CapyTheme.space16)
            .contentShape(Rectangle())
            .padding(.vertical, -CapyTheme.space12)
        }
        .buttonStyle(.capyPress)
    }
}

/// Fitness, fatigue and form of one day as three numbers.
private struct LoadCurveFigures: View {
    let day: TrainingLoad.Day

    var body: some View {
        HStack(alignment: .top, spacing: CapyTheme.space24) {
            figure(LoadText.whole(day.fitness), title: String(localized: "Fitness"), tint: nil)
            figure(LoadText.whole(day.fatigue), title: String(localized: "Fatigue"), tint: nil)
            // Issue #1101: below zero is normal in training; only an unusually low form is marked.
            figure(
                LoadText.signed(day.form), title: String(localized: "Form"),
                tint: day.isFormLow ? CapyTheme.cautionText : nil
            )
            Spacer(minLength: 0)
        }
    }

    /// A KPI figure (§3): the number strong, `tint` only for an unusually low form; its name `muted`.
    private func figure(_ value: String, title: String, tint: Color?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ValueUnitText(value, size: .kpi, tint: tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Weekly load as bars stacked by strength and ride; the running week paler.
private struct LoadWeekBars: View {
    let weeks: [TrainingLoad.Week]

    var body: some View {
        let current = weeks.last?.start
        Chart {
            ForEach(weeks) { week in
                let opacity = week.start == current ? 0.6 : 1
                BarMark(
                    x: .value("Week", week.start, unit: .weekOfYear),
                    y: .value("Load", week.strength)
                )
                .foregroundStyle(LoadText.strengthColor.opacity(opacity))
                .cornerRadius(3)
                BarMark(
                    x: .value("Week", week.start, unit: .weekOfYear),
                    y: .value("Load", week.ride)
                )
                .foregroundStyle(LoadText.rideColor.opacity(opacity))
                .cornerRadius(3)
            }
            // The ground line under the bars, a hairline.
            RuleMark(y: .value("Zero", 0))
                .foregroundStyle(CapyTheme.separator)
                .lineStyle(StrokeStyle(lineWidth: CapyTheme.hairlineWidth))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartReadout(Date.self) { date in readout(at: date) }
        // Review L39: the bars and points stay readable one by one, with Swift Charts' Audio Graph.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Load per week"))
        .accessibilityValue(Text(verbatim: weeks.suffix(4).map { LoadText.whole($0.total) }.joined(separator: ", ")))
    }
}

extension LoadWeekBars {
    /// The week under the finger (issue #865): its strength and ride load, the rule in the
    /// middle of its bar.
    func readout(at date: Date) -> ChartReadoutContent<Date>? {
        let halfWeek = 3.5 * 86_400
        let middles = weeks.map { $0.start.timeIntervalSinceReferenceDate + halfWeek }
        guard let index = ChartReadout.nearestIndex(to: date.timeIntervalSinceReferenceDate, in: middles) else {
            return nil
        }
        let week = weeks[index]
        return ChartReadoutContent(
            x: week.start.addingTimeInterval(halfWeek),
            title: String(localized: "Week of \(ReadoutText.day(week.start))"),
            rows: [
                ChartReadoutRow(
                    String(localized: "Strength"), LoadText.whole(week.strength), color: LoadText.strengthColor
                ),
                ChartReadoutRow(String(localized: "Ride"), LoadText.whole(week.ride), color: LoadText.rideColor)
            ]
        )
    }
}

// MARK: - Text

/// The load's wording and colors. Color on data means strength or ride (#957); fitness and
/// fatigue mix both, so they are `ink` and `muted`, form the caution yellow, deloads zone 2.
enum LoadText {
    static let strengthColor = CapyTheme.strength
    static let rideColor = CapyTheme.ride
    static let fitnessColor = CapyTheme.ink
    static let fatigueColor = CapyTheme.muted
    static let formColor = CapyTheme.caution
    static let deloadColor = CapyTheme.zone(2)

    static func whole(_ value: Double) -> String {
        Int(value.rounded()).formatted()
    }

    /// "+5", "−15", "0".
    static func signed(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        if rounded > 0 { return "+\(rounded.formatted())" }
        if rounded < 0 { return "\u{2212}\(abs(rounded).formatted())" }
        return "0"
    }

    static func percent(_ share: Double) -> String {
        "\(Int((share * 100).rounded())) %"
    }

    static func hours(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }

    static func watts(_ value: Int?) -> String {
        value.map { "\($0) W" } ?? "–"
    }

    static func name(_ window: TrainingLoad.BlockWindow) -> String {
        window.name.isEmpty ? String(localized: "Block") : window.name
    }

    /// "23 Nov – 29 Nov", also for a week over a month's end ("26 Jan – 1 Feb", review L2: it
    /// read "Jan – Feb").
    static func span(_ interval: DateInterval) -> String {
        let end = interval.end.addingTimeInterval(-1)
        let style: Date.FormatStyle = .dateTime.day().month(.abbreviated)
        return "\(interval.start.formatted(style)) – \(end.formatted(style))"
    }

    /// For VoiceOver: "Fitness 64, fatigue 79, form −15".
    static func figures(_ day: TrainingLoad.Day) -> String {
        String(localized: "Fitness \(whole(day.fitness)), fatigue \(whole(day.fatigue)), form \(signed(day.form))")
    }

    /// For VoiceOver: "Strength 20, ride 10, fitness 38, form +5" — the newest bar.
    static func figures(_ bar: TrainingLoad.Bar) -> String {
        String(localized: """
            Strength \(whole(bar.strength)), ride \(whole(bar.ride)), fitness \(whole(bar.fitness)), \
            form \(signed(bar.form))
            """)
    }

    /// The range segments: "6 weeks", "6 months", "1 year", "All".
    static func title(_ range: TrainingLoad.ChartRange) -> String {
        switch range {
        case .sixWeeks: String(localized: "6 weeks")
        case .sixMonths: String(localized: "6 months")
        case .year: String(localized: "1 year")
        case .all: String(localized: "All")
        }
    }

    /// A bar's title in the readout: "12 Dec 2026", "Week of 7 Dec 2026" or "December 2026".
    static func period(_ bar: TrainingLoad.Bar, grain: TrainingLoad.Grain) -> String {
        switch grain {
        case .day: ReadoutText.day(bar.start)
        case .week: String(localized: "Week of \(ReadoutText.day(bar.start))")
        case .month: bar.start.formatted(.dateTime.month(.wide).year())
        }
    }
}
