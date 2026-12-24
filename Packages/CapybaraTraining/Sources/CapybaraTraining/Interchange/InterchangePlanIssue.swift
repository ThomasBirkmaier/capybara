import Foundation

/// One finding of the plan import (issue #442): an error rejects the whole plan, a warning is
/// shown in the preview but doesn't block it. `path` names the place in the plan in reading
/// order — e.g. `W3 › 2026-12-16 › Squat › Set 2` — so Claude (and the athlete) can find it.
nonisolated public struct InterchangePlanIssue: Equatable, Hashable, Sendable {
    nonisolated public enum Severity: String, Equatable, Hashable, Sendable {
        case error
        case warning
    }

    /// Which rule produced the finding — stable for tests, never shown.
    nonisolated public enum Code: String, Equatable, Hashable, Sendable {
        // File
        case unreadableFile
        case invalidSchema
        case unknownFormat
        case unsupportedVersion
        // Block
        case emptyBlockName
        case invalidWeekday
        case emptyBlock
        case emptyWeek
        case datesNotAscending
        case weekdayNotScheduled
        case duplicateWeekdayInWeek
        case duplicateDate
        case unsupportedSessionType
        case weekTooLong
        // Rides
        case rideMissing
        case rideOnStrengthDay
        case exercisesOnRide
        case invalidRide
        case unknownRideTemplate
        case invalidRideTemplate
        case coachedAthleteRide
        /// Issue #936: a heart-rate hold segment and no LTHR in the export: it rides its start target.
        case rideHoldWithoutThreshold
        // A ride template's lineage (issue #856)
        case invalidRideTemplateBase
        case rideTemplateBaseChanged
        // Exercise references
        case ambiguousReference
        case unknownExercise
        case unknownNewExerciseKey
        // New exercises
        case invalidNewExerciseKey
        case duplicateNewExerciseKey
        case emptyExerciseName
        case duplicateExerciseName
        case unsupportedCombination
        case invalidMuscleShares
        case invalidVariationBase
        case invalidVariationFactor
        case baseOnNonVariation
        /// Issue #862: a systemic load outside 0.05 … 1.0, or on a movement kind.
        case invalidSystemicLoad
        // Start 1RMs
        case invalidStartOneRepMax
        case duplicateStartOneRepMax
        case missingOneRepMax
        // Sets
        case noSets
        case repsOutOfRange
        case rpeOutOfRange
        case weightNotAllowed
        case weightMissing
        case weightNegative
        case durationMissing
        case durationNotAllowed
        case repsNotAllowed
        case amrapOnTime
        /// Issue #891: a weight, hold or other value beyond what a person can do.
        case valueTooLarge
        /// Issue #891: a date before 1990 or too far ahead.
        case dateOutOfRange
        /// Issue #942: a day's `startTime` that is no `HH:mm` time of day.
        case invalidStartTime
        /// Issue #892: more days, exercises or sets than any plan holds (`InterchangePlanLimits`).
        case tooManyEntries
        // Week plans (issue #518)
        case weekUnknownBlock
        case weekBlockClosed
        case weekUnknownWeek
        case weekUnknownDay
        case weekDuplicateDay
        case weekDayLocked
        case weekDayChanged
        case weekDateOutsideWeek
        case weekDateInPast
        case weekContentNotSupported
        case weekSameDayStrength
        // History files (issue #590)
        case historyDayNotPast
        case historyDayEmpty
        case historySkippedWithExercises
        case historyOverlapsBlock
        case historyBlocksOverlap
        case historyWeekTooLong
        // Exercise adjustments (issue #603)
        case adjustmentNotVariation
        case duplicateAdjustment
        case adjustmentReasonMissing
        /// Issue #862: an entry that names no factor, systemic load or muscle shares.
        case adjustmentEmpty
        // Training logs of hand-filled sheets (issue #589)
        case logSheetCodeMismatch
        case logRideDay
        case logDayNotOpen
        case logDayInFuture
        /// Issue #919: the training date lies more than four weeks from the planned day.
        case logDateFarFromPlan
        // Focus files (issue #658)
        case focusEmpty
        case focusUnknownLift
        case focusNotMainLift
        case focusDuplicateLift
        case focusDuplicateWeeklyGoal
        case focusInvalidValue
        // Replacing a block (issue #720)
        case replaceUnknownBlock
        case replaceBlockStarted
        case replaceBlockClosed
        // Revising a running block (issue #762)
        case revisionEmpty
        case revisionPendingWeeks
        case revisionInvalidNewWeek
        case revisionUnknownWeek
        case revisionDayInPast
        case revisionSessionRunning
        case revisionRemoveWithChanges
        case revisionKindChange
        case revisionNewDayIncomplete
        /// Issue #919: a new day that the week already holds, open, with the same exercises or ride.
        case revisionNewDayExists
        case revisionOverlapsBlock
        case revisionWeekNotRemovable
        /// Issue #1062: a week's percentage for all its rides; a ride carries its own.
        case weekRideScaleRetired
        // Issue #579: whose plan it is
        case athleteMissing
        case wrongAthlete
        // Warnings
        case staleExport
        case startInPast
        case missingStartOneRepMax
        case emptyDay
        case unknownCategory
        case rideResultIgnored
        case historySetsWithoutRPE
        case adjustmentLargeChange
        case adjustmentUnchanged
        case logUncertainValues
        case logDateOutsideWeek
        case rideTemplateReplaced
        case rideTemplateBaseAdded
        case rideTemplateNewVersion
        /// Issue #1062: a ride's target rises more than 3 % above the last ride of its workout.
        case rideTargetJump
        case blockAlreadyImported
        case blockOverlaps
        case replaceAmbiguous
        case focusGoalDateInPast
        case focusLimitedWithoutNote
        case focusUnchanged
        /// Issue #1146: the focus's `from` lies before today; it applies at once.
        case focusStartInPast
        case revisionChangesNothing
        case revisionExtendsBlock
        case revisionEndsBlock
        case revisionShortensBlock
        // Block plans against the focus (issue #658)
        case focusLimitedPlannedHeavy
        case focusLiftMissing
        case focusWeeklyGoalShort
        // Issue #862: a new exercise that may already exist, or one without muscle shares
        case similarExercise
        case missingMuscleShares
    }

    public var severity: Severity
    public var code: Code
    public var path: String
    public var message: String

    public init(severity: Severity, code: Code, path: String, message: String) {
        self.severity = severity
        self.code = code
        self.path = path
        self.message = message
    }

    public static func error(_ code: Code, path: String, _ message: String) -> InterchangePlanIssue {
        InterchangePlanIssue(severity: .error, code: code, path: path, message: message)
    }

    public static func warning(_ code: Code, path: String, _ message: String) -> InterchangePlanIssue {
        InterchangePlanIssue(severity: .warning, code: code, path: path, message: message)
    }

    /// "path: message", or just the message for a file-level finding.
    public var line: String {
        path.isEmpty ? message : "\(path): \(message)"
    }

    /// The text handed back to Claude ("Copy errors", `<file>.errors.txt`): one finding per line,
    /// errors first, then warnings.
    public static func report(errors: [InterchangePlanIssue], warnings: [InterchangePlanIssue]) -> String {
        let format = "\(InterchangePlan.formatIdentifier) v\(InterchangePlan.currentFormatVersion)"
        var lines = ["Capybara rejected this plan (\(format))."]
        if !errors.isEmpty {
            lines.append("")
            lines.append("Errors:")
            lines += errors.map { "- \($0.line)" }
        }
        if !warnings.isEmpty {
            lines.append("")
            lines.append("Warnings:")
            lines += warnings.map { "- \($0.line)" }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// The path separator used in `InterchangePlanIssue.path`.
nonisolated enum InterchangePlanPath {
    static let separator = " › "

    static func join(_ parts: String...) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: separator)
    }
}
