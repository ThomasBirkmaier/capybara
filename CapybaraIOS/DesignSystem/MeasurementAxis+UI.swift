import SwiftUI
import CapybaraTraining

/// iOS presentation of the measurement axes shown in the exercise editor. Presentation only —
/// the package stays UI-free (mirrors `ExerciseKind+UI`).
extension SetTarget {
    var displayName: String {
        switch self {
        case .reps: String(localized: "Reps")
        case .time: String(localized: "Time")
        }
    }
}

extension SetLoad {
    var displayName: String {
        switch self {
        case .loaded: String(localized: "Weight")
        case .bodyweight: String(localized: "Bodyweight")
        case .bodyweightPlus: String(localized: "Bodyweight + weight")
        }
    }
}
