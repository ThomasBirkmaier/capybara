import Foundation

/// The kind of an exercise — how it is planned, loaded and filed. String-backed like every
/// persisted domain enum; the raw value is stored in `Exercise.kindRaw` and read through the
/// typed `Exercise.kind` accessor, so cases may be added but never renamed. An unknown raw value
/// (a future taxonomy) decodes as `.accessory`.
///
/// Absorbs the former `Exercise.isMainLift` Bool (`kind == .mainLift`). `.variation` is backed by
/// `oneRMBaseExerciseId`/`oneRMFactor` (effective 1RM = base × factor). The four movement kinds
/// (`warmUp`/`mobility`/`stretch`/`rehab`) carry no 1RM; their logging mode is chosen by
/// `SetTarget.default(for:)`/`SetLoad.default(for:)` — reps for warm-up/mobility/rehab, time for
/// stretch, bodyweight for all four — so they log as bodyweight reps or held work rather than as
/// loaded `.accessory` sets.
nonisolated public enum ExerciseKind: String, CaseIterable, Codable, Sendable {
    case mainLift  = "main_lift"
    case variation = "variation"
    case accessory = "accessory"
    case warmUp    = "warm_up"
    case mobility  = "mobility"
    case stretch   = "stretch"
    case rehab     = "rehab"
}
