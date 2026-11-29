import CapybaraTraining

/// iOS presentation of the domain `TrainingDayStatus`: the localized label the exported PDF's
/// day headers show. Presentation only — the package stays UI-free (mirrors `ExerciseKind+UI`).
extension TrainingDayStatus {
    var displayName: String {
        switch self {
        case .planned:   String(localized: "Planned")
        case .completed: String(localized: "Completed")
        case .skipped:   String(localized: "Skipped")
        }
    }
}
