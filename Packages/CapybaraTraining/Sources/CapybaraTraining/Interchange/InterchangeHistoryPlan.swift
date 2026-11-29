import Foundation

/// Training done before Capybara, which Claude rebuilds from the athlete's old records (e.g. Excel
/// sheets) (issue #590): the same `capybara.plan` file, version 1, with `kind: "history"`. Instead
/// of a block to train it carries one or more past blocks with the sets actually performed. The
/// import creates them as closed blocks with trained days, so statistics, personal bests, the e1RM
/// history and the export count them like sets logged in the app. See
/// `docs/interchange/plan-v1.md`, "History".
///
/// Strength only; no rides. Nothing here is trusted: a decoded file only reaches the store through
/// `InterchangeHistoryValidator` → `InterchangeHistoryImporter`.
nonisolated public struct InterchangeHistoryPlan: Codable, Equatable, Sendable {
    /// The `kind` value of a history file.
    public static let kind = "history"

    public var format: String
    public var formatVersion: Int
    public var kind: String
    public var createdAt: Date?
    public var createdBy: String?
    /// Free text: where the data comes from, e.g. "Training 2024.xlsx". Shown in the preview, not stored.
    public var source: String?
    /// Issue #579: the athlete the history is for, as in `InterchangePlan.athleteId`.
    public var athleteId: UUID?
    /// Exercises the library doesn't have yet, exactly as in a block plan.
    public var newExercises: [InterchangePlan.NewExercise]?
    /// The past blocks, oldest first. They may not overlap each other or a block in the app.
    public var blocks: [Block]

    nonisolated public struct Block: Codable, Equatable, Sendable {
        public var name: String
        /// Goal or remarks; goes into the first day's note, as in a block plan.
        public var note: String?
        public var weeks: [Week]
    }

    nonisolated public struct Week: Codable, Equatable, Sendable {
        /// Becomes the cycle name; empty = "W<n>".
        public var name: String
        /// True marks a deload week, as in a block plan.
        public var deload: Bool?
        public var days: [Day]
    }

    nonisolated public struct Day: Codable, Equatable, Sendable {
        /// The training day; only the calendar day counts. Must lie before today.
        public var date: Date
        public var note: String?
        /// True for a day that was planned but didn't take place; it then has no exercises.
        public var skipped: Bool?
        public var exercises: [Slot]?

        var isSkipped: Bool { skipped == true }
    }

    /// One exercise of a day with its performed sets. Exactly one of `exerciseId` /
    /// `newExerciseKey` is set.
    nonisolated public struct Slot: Codable, Equatable, Sendable {
        public var exerciseId: UUID?
        public var newExerciseKey: String?
        public var note: String?
        public var sets: [PerformedSet]
    }

    /// One set as it was done — `LoggedSet` in the app.
    nonisolated public struct PerformedSet: Codable, Equatable, Sendable {
        /// Required for `target = reps`; absent (or 0) for `target = time`.
        public var reps: Int?
        /// kg: required (> 0) for loaded exercises, the optional added weight for `bodyweightPlus`,
        /// absent for plain bodyweight work.
        public var weight: Double?
        /// Optional; a set without RPE counts for volume and personal bests, not for the e1RM.
        public var rpe: Double?
        /// Hold time in seconds — required (> 0) for `target = time`, absent otherwise.
        public var durationSeconds: Double?
    }
}

extension InterchangeHistoryPlan {
    /// Every day of every block, in file order.
    nonisolated var allDays: [Day] { blocks.flatMap { $0.weeks.flatMap(\.days) } }

    /// Reads a history file: version header first (as `InterchangePlanDecoder`), then the full
    /// decode, so a newer version is rejected with a version message instead of a schema error.
    nonisolated public static func decode(
        _ data: Data, calendar: Calendar = .current
    ) -> Result<InterchangeHistoryPlan, InterchangePlanDecoder.Failure> {
        if case .failure(let failure) = InterchangePlanDecoder.checkHeader(data) { return .failure(failure) }
        do {
            return .success(try InterchangeExportEncoder.makePlanDecoder(calendar: calendar).decode(
                InterchangeHistoryPlan.self, from: data
            ))
        } catch let error as DecodingError {
            return .failure(.init(issue: InterchangePlanDecoder.describe(error)))
        } catch {
            return .failure(.init(issue: .error(.invalidSchema, path: "", error.localizedDescription)))
        }
    }
}
