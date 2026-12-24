import SwiftUI
import CapybaraTraining

/// The block page's wording (issue #980), kept apart from the views like `BlockReviewText`.
struct BlockOverviewText {
    let unit: UnitSystem

    private var strength: StrengthSummaryText { StrengthSummaryText(unit: unit) }
    private var review: BlockReviewText { BlockReviewText(unit: unit) }

    /// "12 Oct – 23 Nov · 6 weeks · 3 planned sessions a week" (skipped and open ones count: it
    /// tells the block's shape, "Done" tells what was trained)
    func header(_ review: BlockReview.Review) -> String {
        var parts = [self.review.period(review)]
        if let perWeek = review.sessions.perWeek {
            let value = perWeek.formatted(.number.precision(.fractionLength(0...1)))
            parts.append(String(localized: "\(value) planned sessions a week"))
        }
        return parts.joined(separator: " · ")
    }

    /// A week's name, "Week 3" when it has none.
    func weekName(_ name: String, index: Int) -> String {
        name.isEmpty ? String(localized: "Week \(index + 1)") : name
    }

    /// "+4 %", "−3 %", "±0 %"; "—" without a start value.
    func change(_ change: BlockReview.ExerciseChange) -> String {
        change.relativeChange.map { IOSFormat.signedPercent($0) } ?? "—"
    }

    /// "122.5 → 130 kg", "100 kg × 5 → 105 kg × 5", "+5 kg × 8 → +20 kg × 5", "12 → 15 reps",
    /// "0:45 → 1:00".
    func startToEnd(_ change: BlockReview.ExerciseChange) -> String {
        "\(reading(change.start)) → \(reading(change.end))"
    }

    /// The row's VoiceOver value: the start and end figures, "Variation · " in front for a variation.
    func detail(_ change: BlockReview.ExerciseChange) -> String {
        let line = startToEnd(change)
        guard change.isVariation else { return line }
        return String(localized: "Variation · \(line)")
    }

    private func reading(_ reading: BlockReview.ProgressReading) -> String {
        switch reading {
        case .estimate(let kilograms):
            return String(localized: "e1RM \(strength.weight(strength.roundedToTenth(kilograms)))")
        case .topSet(let weight, let reps):
            return "\(strength.weight(weight)) × \(reps)"
        case .addedWeight(let weight, let reps):
            return "\(IOSFormat.addedWeight(weight, unit: unit)) \(unit.unitLabel) × \(reps)"
        case .reps(let reps):
            return CountText.reps(reps)
        case .hold(let seconds):
            return IOSFormat.hold(seconds)
        }
    }

    /// The color of a change: up in `success`, down in `cautionText`, flat nil (#957). The sign
    /// in the text carries the direction too.
    func tint(_ direction: BlockReview.Direction) -> Color? {
        switch direction {
        case .rising: CapyTheme.success
        case .falling: CapyTheme.cautionText
        case .flat: nil
        }
    }

    /// The scale every change bar of the block shares (the tile and the "Stronger" page): the
    /// largest change, at least ±5 %, so a block of small changes doesn't draw them as large.
    static func barScale(_ progress: BlockReview.StrengthProgress) -> Double {
        let changes = (progress.main + progress.accessories).compactMap(\.relativeChange).map(abs)
        return max(0.05, changes.max() ?? 0)
    }

    /// A change bar's fill: up in `strength`, down in `caution`, flat `faint`.
    static func barColor(_ direction: BlockReview.Direction) -> Color {
        switch direction {
        case .rising: CapyTheme.strength
        case .falling: CapyTheme.caution
        case .flat: CapyTheme.faint
        }
    }

    /// From this mean above the planned RPE a figure reads as a warning (issue #980).
    static let effortWarning = 0.5

    /// `cautionText` from half an RPE point above the plan, else `ink`.
    func effortColor(_ deviation: Double?) -> Color {
        guard let deviation, deviation >= Self.effortWarning else { return CapyTheme.ink }
        return CapyTheme.cautionText
    }

    /// "+0.4" or "—".
    func effort(_ deviation: Double?) -> String {
        deviation.map { IOSFormat.signedRPEPoints($0) } ?? "—"
    }

    /// "12 sets"
    func sets(_ count: Int) -> String {
        CountText.sets(count)
    }

    /// "2 of 3", with what is left: "· 1 skipped", "· 1 open" (running) or "· 1 not trained"
    /// (closed).
    func weekLine(_ week: BlockWeekStrip.Week, isClosed: Bool) -> String {
        let done = week.entries.filter { $0.mark == .done }.count
        let skipped = week.entries.filter { $0.mark == .skipped }.count
        let open = week.entries.count - done - skipped
        var parts = [String(localized: "\(done) of \(week.entries.count)")]
        if skipped > 0 { parts.append(String(localized: "\(skipped) skipped")) }
        if open > 0 {
            parts.append(isClosed ? String(localized: "\(open) not trained") : String(localized: "\(open) open"))
        }
        return parts.joined(separator: " · ")
    }

    /// "Tue 14 Oct · Squat", "Sat 18 Oct · Ride".
    func skipped(_ day: BlockReview.SkippedDay) -> String {
        let date = day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let title = day.title.isEmpty ? (day.isRide ? String(localized: "Ride") : String(localized: "Session"))
            : day.title
        return "\(date) · \(title)"
    }
}
