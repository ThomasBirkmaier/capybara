import SwiftUI
import CapybaraTraining

/// The per-day plan-vs-actual grid over `PlanAdherence.Summary`'s resolved days, shown below the
/// KPI tiles in the Statistics screen's **Plan vs. actual** segment (issue #505 merged the former
/// Daily and Plan segments, which asked the same question twice). Reps read "sets with full reps
/// of sets compared", RPE the deviation in RPE points.
struct PlanAdherenceDayGrid: View {
    let summary: PlanAdherence.Summary
    /// Issue #296: groups the day rows by cycle (divider + eyebrow before each cycle's run) when
    /// true. Defaults false so any other call site keeps compiling flat.
    var showsCycleHeaders = false

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: CapyTheme.space12, verticalSpacing: 8) {
            GridRow {
                Text("Day")
                Text("Plan")
                Text("Extra")
                Text("Reps")
                Text("RPE")
            }
            .capySubhead()
            .foregroundStyle(CapyTheme.muted)
            GridRow {
                hairline
            }
            if showsCycleHeaders, let firstDay = summary.days.first {
                cycleHeaderRow(for: firstDay)
            }
            ForEach(Array(summary.days.enumerated()), id: \.element.dayID) { index, day in
                if showsCycleHeaders, index > 0, day.cycleID != summary.days[index - 1].cycleID {
                    GridRow {
                        hairline
                    }
                    cycleHeaderRow(for: day)
                }
                GridRow {
                    dayLabel(day)
                    Text(dayCompletionText(day))
                    Text(dayExtraText(day))
                    Text(dayRepsText(day))
                    Text(dayRPEText(day))
                }
                .font(.capyRowSubtitle.monospacedDigit())
                .foregroundStyle(CapyTheme.muted)
            }
        }
    }

    /// A hairline across all five columns, between the header and the days and between cycles.
    private var hairline: some View {
        Rectangle()
            .fill(CapyTheme.hairline)
            .frame(height: CapyTheme.hairlineWidth)
            .gridCellColumns(5)
    }

    /// One cycle-eyebrow row (issue #296) — the app-wide `name.isEmpty ? "Week" : name` fallback,
    /// same idiom as `CycleHeaderRow`/`BlockDaysList`/the stats screen's own scope menu/the PDF
    /// export. Reused for `cycleID == nil`'s defensive trailing bucket too (falls back to "Week").
    private func cycleHeaderRow(for day: PlanAdherence.DayBreakdown) -> some View {
        GridRow {
            Text(cycleHeaderLabel(for: day))
                .capySubhead()
                .fontWeight(.semibold)
                .foregroundStyle(CapyTheme.ink)
                .padding(.top, CapyTheme.space4)
                .gridCellColumns(5)
        }
    }

    private func cycleHeaderLabel(for day: PlanAdherence.DayBreakdown) -> String {
        let name = day.cycleName ?? ""
        return name.isEmpty ? String(localized: "Week") : name
    }

    private func dayLabel(_ day: PlanAdherence.DayBreakdown) -> some View {
        HStack(spacing: 6) {
            Image(systemName: day.status.symbolName)
                .foregroundStyle(day.status == .skipped ? CapyTheme.faint : CapyTheme.strength)
            Text(day.date.formatted(.dateTime.day().month(.abbreviated)))
                .foregroundStyle(CapyTheme.ink)
        }
    }

    private func dayCompletionText(_ day: PlanAdherence.DayBreakdown) -> String {
        day.planCompletion.map(IOSFormat.wholePercent) ?? "—"
    }

    private func dayExtraText(_ day: PlanAdherence.DayBreakdown) -> String {
        "\(IOSFormat.countBadge(day.extraExercises))·\(IOSFormat.countBadge(day.extraSets))"
    }

    /// "4/5" sets with full reps (issue #505).
    private func dayRepsText(_ day: PlanAdherence.DayBreakdown) -> String {
        IOSFormat.fullRepsRatio(day.fullRepsSets, of: day.repsComparedSets)
    }

    /// "+0.5" RPE points against the plan (issue #505).
    private func dayRPEText(_ day: PlanAdherence.DayBreakdown) -> String {
        day.rpeDeviation.map { IOSFormat.signedRPEPoints($0) } ?? "—"
    }
}
