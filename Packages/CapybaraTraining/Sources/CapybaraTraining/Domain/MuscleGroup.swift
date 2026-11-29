import Foundation

/// The muscle groups exercises distribute their training volume over (tonnage analysis).
/// String-backed like every persisted domain enum; the raw values are stored inside
/// `Exercise.muscleSharesData`, so cases may be added but never renamed. Unknown raw values
/// (e.g. from a future taxonomy) are preserved on disk and simply skipped by the typed accessor.
nonisolated public enum MuscleGroup: String, CaseIterable, Codable, Sendable {
    case chest              = "chest"              // Chest
    case shoulders          = "shoulders"          // Shoulders (overall)
    case triceps            = "triceps"            // Triceps
    case biceps             = "biceps"             // Biceps
    case forearms           = "forearms"           // Forearms/Grip
    case latsUpperBack      = "lats_upper_back"    // Back (wide/Lat) – Pull
    case lowerBackErectors  = "lower_back_erectors"// Lower Back (Erector) – Hinge
    case trapsNeck          = "traps_neck"         // Traps/Neck
    case core               = "core"               // Core/Trunk
    case quads              = "quads"              // Quads
    case hamstrings         = "hamstrings"         // Hamstrings
    case glutes             = "glutes"             // Glutes
    case calves             = "calves"             // Calves
}
