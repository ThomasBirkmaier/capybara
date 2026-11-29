import SwiftUI
import CapybaraTraining

// The weekly sheet's parts that differ between the blank form and the block report (issue
// #604): the report's block KPIs and day line, and the page footer of both.

/// The report's block line on its first sheet: date span and the block's plan-vs-actual KPIs
/// (issue #275), the same wording as the in-app tiles.
struct WeekSheetBlockSummary: View {
    let summary: WeekSheetDocument.BlockSummary

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            column(caption: String(localized: "Block"), value: summary.dateRange)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let kpi = summary.kpi {
                column(caption: String(localized: "Plan completion"), value: kpi.completion)
                column(caption: String(localized: "Extra work"), value: kpi.extra)
                column(caption: String(localized: "Sets with full reps"), value: kpi.reps)
                column(caption: String(localized: "RPE vs. plan"), value: kpi.rpe)
            }
        }
        .frame(height: WeekSheetRows.Metrics.blockSummary, alignment: .top)
    }

    private func column(caption: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: caption)
                .font(.system(size: 6.5, weight: .semibold))
                .textCase(.uppercase)
                .foregroundStyle(ExportStyle.secondary)
            Text(verbatim: value)
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(ExportStyle.ink)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.trailing, 10)
    }
}

/// The report's day header, right-hand side: status, then the day's KPIs and tonnage where known.
struct WeekSheetDayReportLine: View {
    let report: WeekSheetDocument.DayReport

    @Environment(\.exportAccent) private var accent

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 7) {
            Text(verbatim: report.status.displayName)
                .font(.system(size: 7, weight: .bold))
                .textCase(.uppercase)
                .foregroundStyle(report.status == .completed ? accent : ExportStyle.secondary)
            if let kpi = report.kpi {
                segment(String(localized: "Completion"), kpi.completion)
                segment(String(localized: "Extra"), kpi.extra)
                segment(String(localized: "Reps"), kpi.reps)
                segment(String(localized: "RPE"), kpi.rpe)
            }
            if let tonnage = report.tonnage {
                segment(String(localized: "Tonnage"), tonnage)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func segment(_ caption: String, _ value: String) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 2.5) {
            Text(verbatim: caption)
                .font(.system(size: 6.5))
                .foregroundStyle(ExportStyle.secondary)
            Text(verbatim: value)
                .font(.system(size: 7.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(ExportStyle.ink)
        }
    }
}

struct WeekSheetFooter: View {
    let kind: BlockExportKind
    let page: Int
    let pageCount: Int

    @Environment(\.exportAccent) private var accent

    var body: some View {
        VStack(spacing: 4) {
            Rectangle().fill(ExportStyle.hairline).frame(height: 0.4)
            HStack(spacing: 8) {
                legend(String(localized: "Plan")) {
                    RoundedRectangle(cornerRadius: 1.5).fill(ExportStyle.tint(accent))
                }
                legend(kind == .blankForm ? String(localized: "What you did") : String(localized: "Logged")) {
                    RoundedRectangle(cornerRadius: 1.5).strokeBorder(ExportStyle.hairline, lineWidth: 0.6)
                }
                Text(instruction)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                Text(verbatim: "\(page) / \(pageCount)")
            }
            .font(.system(size: 6.5))
            .foregroundStyle(ExportStyle.secondary)
        }
    }

    private var instruction: String {
        switch kind {
        case .blankForm:
            String(localized: """
                Per set, write the weight, reps and RPE you actually did. \
                RPE 10 = no rep left · 9 = 1 left · 8 = 2 left · 7 = 3 left. BW = body weight.
                """)
        case .filledOverview:
            String(localized: """
                Per set the logged weight, reps and RPE. — = planned set not done. \
                Extra = sets beyond the plan. BW = body weight.
                """)
        }
    }

    private func legend(_ text: String, @ViewBuilder swatch: () -> some View) -> some View {
        HStack(spacing: 3) {
            swatch().frame(width: 14, height: 8)
            Text(verbatim: text)
        }
    }
}
