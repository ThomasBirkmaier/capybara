import Foundation

/// A training plan Claude writes for the athlete (issue #442): a fully spelled-out block in the
/// documented format `capybara.plan`, version 1 — see `docs/interchange/plan-v1.md` for the
/// field-by-field description, the validation rules and an annotated example.
///
/// The counterpart of `InterchangeExport` (#441) and deliberately built from the same vocabulary:
/// the same persisted raw values (`ExerciseKind`, `SetTarget`, `SetLoad`), kilograms, ISO 8601
/// dates (`InterchangeExportEncoder`), and exercise ids taken from the export. Every week becomes
/// one cycle with a single iteration and no progression — Claude computes each week explicitly.
///
/// Pure `Codable` value types; optional fields may be omitted. Nothing here is trusted: a decoded
/// plan only reaches the store through `InterchangePlanValidator` → `InterchangePlanImporter`.
nonisolated public struct InterchangePlan: Codable, Equatable, Sendable {
    /// The fixed `format` identifier.
    public static let formatIdentifier = "capybara.plan"
    /// The only format version this build reads.
    public static let currentFormatVersion = 1
    /// The file extension of the exported document type ("Open in Capybara").
    public static let fileExtension = "capyplan"
    /// File names the exchange folder scan accepts (compared case-insensitively).
    public static let folderSuffixes = [".capyplan", ".capyplan.json"]

    public var format: String
    public var formatVersion: Int
    public var createdAt: Date?
    /// Free text, e.g. "Claude".
    public var createdBy: String?
    /// `exportedAt` of the `capybara.export` file the plan was derived from.
    public var basedOnExportAt: Date?
    /// Issue #579: `profile.id` of the athlete the plan is for, from that athlete's context file.
    /// Required for a coached athlete; may be left out for the athlete's own plan.
    public var athleteId: UUID?
    /// Issue #720: the id (from the export) of the athlete's block this plan replaces — one that
    /// hasn't begun yet. Absent = a new block, unless the preview finds a matching one to update.
    public var replacesBlockId: UUID?
    public var block: Block
    /// Exercises the library doesn't have yet; referenced from the plan by their `key`.
    public var newExercises: [NewExercise]?
    /// Issue #463: new ride templates for the athlete's own library, relative to the power
    /// profile. Imported (or replaced by id) before the days, so a day may use them by id.
    public var rideTemplates: [RideTemplate]?
    public var weeks: [Week]
    /// Issue #603: new 1RM factors for existing variations, proposed by Claude from the athlete's
    /// logged sets. Applied together with the block, after the preview.
    public var exerciseAdjustments: [ExerciseAdjustment]?

    /// Whether `fileName` is a plan file the folder scan should pick up.
    public static func isPlanFileName(_ fileName: String) -> Bool {
        let lowered = fileName.lowercased()
        guard !lowered.hasPrefix(".") else { return false }
        return folderSuffixes.contains { lowered.hasSuffix($0) && lowered.count > $0.count }
    }
}

extension InterchangePlan {
    nonisolated public struct Block: Codable, Equatable, Sendable {
        public var name: String
        /// Rationale and goal of the block. A block has no note of its own, so the importer puts
        /// it into the first day's note.
        public var note: String?
        /// Calendar weekday components, 1 = Sunday … 7 = Saturday (as in the export). They only
        /// matter for cycles appended later in the app ("Add cycle"); the plan's days carry
        /// explicit dates.
        public var trainingWeekdays: [Int]
        /// Frozen block 1RMs (main lifts only). Missing lifts fall back to the current 1RM.
        public var startOneRepMaxes: [StartOneRepMax]?
    }

    /// One frozen block 1RM. Exactly one of `exerciseId` / `newExerciseKey` is set.
    nonisolated public struct StartOneRepMax: Codable, Equatable, Sendable {
        public var exerciseId: UUID?
        public var newExerciseKey: String?
        public var valueKg: Double
    }

    /// A library exercise to create alongside the block — the same fields as the export's
    /// `ExerciseRecord`, minus id/catalog key, plus a plan-local `key`.
    nonisolated public struct NewExercise: Codable, Equatable, Sendable {
        /// Plan-local identifier the slots and 1RMs reference (`newExerciseKey`).
        public var key: String
        public var name: String
        public var kind: ExerciseKind
        /// nil = the kind default (`SetTarget.default(for:)`).
        public var target: SetTarget?
        /// nil = the kind default (`SetLoad.default(for:)`).
        public var load: SetLoad?
        /// Muscle-group slug → share, summing to 1. Absent/empty = unassigned.
        public var muscleShares: [String: Double]?
        /// Name of an existing library category; absent or unknown (a warning) = uncategorized.
        public var categoryName: String?
        /// A variation's base main lift — an existing exercise …
        public var oneRepMaxBaseExerciseId: UUID?
        /// … or a main lift among `newExercises`.
        public var oneRepMaxBaseNewExerciseKey: String?
        public var oneRepMaxFactor: Double?
        /// Issue #862: the systemic load per hard set, 0.05 … 1.0, lifting kinds only; absent = the
        /// kind's default (main lift 0.9, variation its base's or 0.85, accessory 0.2).
        public var systemicLoad: Double?
    }

    /// Issue #603: a new `oneRMFactor` for an existing variation of the library — the way the
    /// variations personalize over time. Issue #862: also a new systemic load or new muscle shares
    /// for an existing lifting exercise. An entry carries at least one of the three. Shared by
    /// block and week plans and revisions.
    nonisolated public struct ExerciseAdjustment: Codable, Equatable, Sendable {
        /// An existing exercise; a variation with a base main lift for a factor.
        public var exerciseId: UUID
        /// The new factor, within the exercise editor's range 0.3 … 1.5.
        public var oneRepMaxFactor: Double?
        /// Issue #862: the new systemic load per hard set, 0.05 … 1.0.
        public var systemicLoad: Double?
        /// Issue #862: the new muscle shares (slug → share, summing to 1).
        public var muscleShares: [String: Double]?
        /// Why the values change (e.g. the logged sets it rests on); shown in the preview.
        public var reason: String

        public init(
            exerciseId: UUID, oneRepMaxFactor: Double? = nil, systemicLoad: Double? = nil,
            muscleShares: [String: Double]? = nil, reason: String
        ) {
            self.exerciseId = exerciseId
            self.oneRepMaxFactor = oneRepMaxFactor
            self.systemicLoad = systemicLoad
            self.muscleShares = muscleShares
            self.reason = reason
        }
    }

    nonisolated public struct Week: Codable, Equatable, Sendable {
        /// Becomes the cycle name, e.g. "W1" or "Deload".
        public var name: String
        public var days: [Day]
        /// Issue #465: this week's adjustment of every library ride in percent (−20 … +10), on
        /// top of a day's own `scalePercent`; e.g. 2 for "+2 %", −10 for a deload.
        public var rideScalePercent: Int?
        /// Issue #516: optional; true marks the week as a deload week (Progress tab and export
        /// read it instead of guessing from the name or the volume).
        public var deload: Bool?

        /// The days in the app's list order — by date, a strength day before a ride on the same
        /// date (as `BlockPlanner.rescheduleRootCycle` renumbers), otherwise in plan order. The
        /// importer creates them in this order and the preview lists them so.
        func orderedDays(calendar: Calendar) -> [Day] {
            days.enumerated().sorted { lhs, rhs in
                let left = calendar.startOfDay(for: lhs.element.date)
                let right = calendar.startOfDay(for: rhs.element.date)
                if left != right { return left < right }
                if lhs.element.isRide != rhs.element.isRide { return !lhs.element.isRide }
                return lhs.offset < rhs.offset
            }.map(\.element)
        }
    }

    nonisolated public struct Day: Codable, Equatable, Sendable {
        public var date: Date
        public var note: String?
        /// `"strength"` or `"cycling"`. Absent = `"cycling"` when `cycling` is given, else `"strength"`.
        public var sessionType: String?
        public var exercises: [Slot]?
        /// A ride day's plan (export schema, issue #446); its `result` isn't imported.
        public var cycling: InterchangeCyclingSession?
        /// Issue #942: the session's start time, `"HH:mm"` on the phone's clock; absent or `""` =
        /// none.
        public var startTime: String?

        /// `sessionType`, or the one its content implies when absent.
        var effectiveSessionType: String {
            sessionType ?? (cycling != nil
                ? InterchangeExport.Day.cyclingSessionType
                : InterchangeExport.Day.strengthSessionType)
        }

        /// A ride day — it runs on its own track: no weekday slot, may share a date with a strength day.
        public var isRide: Bool { effectiveSessionType == InterchangeExport.Day.cyclingSessionType }
    }

    /// One exercise of a day. Exactly one of `exerciseId` / `newExerciseKey` is set.
    nonisolated public struct Slot: Codable, Equatable, Sendable {
        public var exerciseId: UUID?
        public var newExerciseKey: String?
        public var note: String?
        public var sets: [PlannedSet]
    }

    /// One planned set row — `SetPlan` in the app.
    nonisolated public struct PlannedSet: Codable, Equatable, Sendable {
        /// Required for `target = reps`; absent (or 0) for `target = time`.
        public var reps: Int?
        /// The target RPE; 0 when the file leaves it out (issue #1117): a lighter set, such as a
        /// ramp-up row before the work sets, that the app doesn't count among the sets before.
        public var rpe: Double
        /// kg: required for loaded accessories, the optional added weight for `bodyweightPlus`;
        /// for main lifts and variations only on a row without RPE (else their weight derives
        /// from the block 1RM and the RPE).
        public var weight: Double?
        /// Hold target in seconds — required (> 0) for `target = time`, absent otherwise.
        public var durationSeconds: Double?
        /// `reps` is then the minimum. Not allowed for `target = time`.
        public var isAMRAP: Bool?

        public init(
            reps: Int? = nil, rpe: Double, weight: Double? = nil, durationSeconds: Double? = nil, isAMRAP: Bool? = nil
        ) {
            self.reps = reps
            self.rpe = rpe
            self.weight = weight
            self.durationSeconds = durationSeconds
            self.isAMRAP = isAMRAP
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: PlannedSetKeys.self)
            reps = try container.decodeIfPresent(Int.self, forKey: .reps)
            rpe = try container.decodeIfPresent(Double.self, forKey: .rpe) ?? 0
            weight = try container.decodeIfPresent(Double.self, forKey: .weight)
            durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
            isAMRAP = try container.decodeIfPresent(Bool.self, forKey: .isAMRAP)
        }

        /// Leaves `rpe` out for a row without one, as the file writes it.
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: PlannedSetKeys.self)
            try container.encodeIfPresent(reps, forKey: .reps)
            if rpe != 0 { try container.encode(rpe, forKey: .rpe) }
            try container.encodeIfPresent(weight, forKey: .weight)
            try container.encodeIfPresent(durationSeconds, forKey: .durationSeconds)
            try container.encodeIfPresent(isAMRAP, forKey: .isAMRAP)
        }
    }
}

/// The keys of `InterchangePlan.PlannedSet`, outside it to keep the nesting flat.
nonisolated private enum PlannedSetKeys: String, CodingKey {
    case reps, rpe, weight, durationSeconds, isAMRAP
}

extension InterchangePlan.PlannedSet {
    /// The row as the app stores it (`SetPlan`): reps only for reps targets, a duration only for
    /// timed ones, no weight for plain bodyweight work or for a 1RM-planned row with an RPE (its
    /// weight derives from the block 1RM; a row without RPE keeps its kg, issue #1117), AMRAP only
    /// on reps.
    nonisolated public func setPlan(target: SetTarget, load: SetLoad, plansAgainstOneRepMax: Bool) -> SetPlan {
        let isTime = target == .time
        return SetPlan(
            reps: isTime ? 0 : (reps ?? 0),
            rpe: rpe,
            weight: (plansAgainstOneRepMax && rpe > 0) || load == .bodyweight ? nil : weight,
            durationSeconds: isTime ? durationSeconds : nil,
            isAMRAP: !isTime && isAMRAP == true
        )
    }
}

// MARK: - Coding

/// Reads a `capybara.plan` file. The version header is checked before the full decode, so a file
/// from a newer format version is rejected with a version message instead of a schema error.
nonisolated public enum InterchangePlanDecoder {

    /// Why a file couldn't even be decoded into an `InterchangePlan`.
    nonisolated public struct Failure: Error, Equatable, Sendable {
        public var issue: InterchangePlanIssue
    }

    nonisolated private struct Header: Decodable {
        var format: String?
        var formatVersion: Int?
    }

    public static func decode(_ data: Data, calendar: Calendar = .current) -> Result<InterchangePlan, Failure> {
        if case .failure(let failure) = checkHeader(data) { return .failure(failure) }
        let decoder = InterchangeExportEncoder.makePlanDecoder(calendar: calendar)
        do {
            return .success(try decoder.decode(InterchangePlan.self, from: data))
        } catch let error as DecodingError {
            return .failure(Failure(issue: describe(error)))
        } catch {
            return .failure(Failure(issue: .error(.invalidSchema, path: "", error.localizedDescription)))
        }
    }

    /// The `format` / `formatVersion` check every kind of plan file runs before its full decode
    /// (block, week and history plans share the header).
    static func checkHeader(_ data: Data) -> Result<Void, Failure> {
        let decoder = InterchangeExportEncoder.makeDecoder()
        let header: Header
        do {
            header = try decoder.decode(Header.self, from: data)
        } catch DecodingError.dataCorrupted(let context) where context.codingPath.isEmpty {
            return .failure(Failure(issue: .error(.unreadableFile, path: "", "The file isn't valid JSON.")))
        } catch let error as DecodingError {
            return .failure(Failure(issue: describe(error)))
        } catch {
            return .failure(Failure(issue: .error(.unreadableFile, path: "", error.localizedDescription)))
        }
        guard header.format == InterchangePlan.formatIdentifier else {
            return .failure(Failure(issue: .error(
                .unknownFormat, path: "format",
                "Expected \"\(InterchangePlan.formatIdentifier)\", found \"\(header.format ?? "nothing")\"."
            )))
        }
        guard header.formatVersion == InterchangePlan.currentFormatVersion else {
            let found = header.formatVersion.map(String.init) ?? "nothing"
            return .failure(Failure(issue: .error(
                .unsupportedVersion, path: "formatVersion",
                "This app reads version \(InterchangePlan.currentFormatVersion), found \(found)."
            )))
        }
        return .success(())
    }

    /// Encodes like the export (pretty-printed, sorted keys, ISO 8601 with offset).
    public static func encode(_ plan: InterchangePlan, timeZone: TimeZone = .current) throws -> Data {
        try InterchangeExportEncoder.makeEncoder(timeZone: timeZone).encode(plan)
    }

    /// A schema error with the JSON path it happened at, e.g. `weeks[1].days[0].date`.
    static func describe(_ error: DecodingError) -> InterchangePlanIssue {
        func path(_ codingPath: [any CodingKey]) -> String {
            codingPath.reduce(into: "") { result, key in
                if let index = key.intValue {
                    result += "[\(index)]"
                } else {
                    result += result.isEmpty ? key.stringValue : ".\(key.stringValue)"
                }
            }
        }
        switch error {
        case .keyNotFound(let key, let context):
            return .error(.invalidSchema, path: path(context.codingPath), "Missing field \"\(key.stringValue)\".")
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return .error(.invalidSchema, path: path(context.codingPath), context.debugDescription)
        case .dataCorrupted(let context):
            return .error(.invalidSchema, path: path(context.codingPath), context.debugDescription)
        @unknown default:
            return .error(.invalidSchema, path: "", error.localizedDescription)
        }
    }
}
