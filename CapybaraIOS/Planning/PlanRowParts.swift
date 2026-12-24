import SwiftUI
import CapybaraTraining

/// The running block's thin progress line under its caption (issue #957): the share of trained
/// days in the strength color on a raised track. The caption next to it says the same in words,
/// so the line is hidden from VoiceOver.
struct PlanBlockProgressLine: View {
    /// 0…1.
    let fraction: Double

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        shape
            .fill(CapyTheme.surfaceRaised)
            .frame(height: 4)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    shape
                        .fill(CapyTheme.strength)
                        .frame(width: proxy.size.width * CGFloat(min(max(fraction, 0), 1)))
                }
            }
            .clipShape(shape)
            .accessibilityHidden(true)
    }
}

extension TrainingBlock {
    /// The share of the block's days trained, as its caption counts them (`progressCaption`),
    /// 0…1: the length of `PlanBlockProgressLine` on the Plan and Today tabs.
    var trainedFraction: Double {
        let days = allDays.map {
            BlockProgress.DayCandidate(id: $0.id, date: $0.date, status: $0.status)
        }
        guard !days.isEmpty else { return 0 }
        return Double(BlockProgress.completedCount(days: days)) / Double(days.count)
    }
}

extension TrainingDay {
    /// A strength day's row title in a block's list: "Fri · Squat · Bench Press", like a ride's
    /// "Fri · Threshold 3 × 8"; the weekday alone for a day without exercises (issue #903).
    var strengthRowTitle: String {
        let weekday = date.formatted(.dateTime.weekday(.abbreviated))
        let summary = strengthSummary
        return summary.isEmpty ? weekday : "\(weekday) · \(summary)"
    }

    /// A ride's name, "Ride" when it has none.
    var rideTitle: String {
        rideName.isEmpty ? String(localized: "Ride") : rideName
    }

    /// A ride's row title in a block's list: "Fri · Threshold 3 × 8".
    var rideRowTitle: String {
        "\(date.formatted(.dateTime.weekday(.abbreviated))) · \(rideTitle)"
    }
}
