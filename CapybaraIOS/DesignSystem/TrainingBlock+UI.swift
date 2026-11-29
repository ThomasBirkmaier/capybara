import CapybaraTraining

/// iOS presentation of `TrainingBlock`: the block-row caption of the Planning list
/// (`PlanningScreen`). Presentation only — the package stays UI-free.
extension TrainingBlock {

    /// "12 Mar · 3/12 days trained" — start date, then completed/total days trained.
    var progressCaption: String {
        let days = allDays.map {
            BlockProgress.DayCandidate(id: $0.id, date: $0.date, status: $0.status)
        }
        let start = startDate.formatted(date: .abbreviated, time: .omitted)
        guard !days.isEmpty else { return start }
        let completed = BlockProgress.completedCount(days: days)
        return start + " · " + String(localized: "\(completed)/\(days.count) days trained")
    }
}
