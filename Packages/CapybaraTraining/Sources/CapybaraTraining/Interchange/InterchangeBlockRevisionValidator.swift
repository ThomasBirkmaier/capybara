import Foundation

/// Strict, pure check of a revision of a running block (issue #762) against the phone's current
/// view of it (`InterchangeWeekPlanState`, the same as a week plan's) and the athlete's library
/// (`InterchangePlanLibrary`, the same as a block plan's). Every finding is collected; any error
/// rejects the whole revision.
///
/// The one rule that keeps training safe: only open days may change — planned, not started,
/// nothing logged, today or later, not holding a running session, and with the fingerprint of the
/// export Claude read. A day's new content passes exactly the block plan's day, exercise, set and
/// ride rules (`InterchangePlanValidator.Run.checkDay`). A revision never sets a 1RM: the block's
/// frozen 1RMs count for its trained weeks too, so a lighter week goes through RPE, sets and reps.
nonisolated public enum InterchangeBlockRevisionValidator {

    public static func validate(
        data: Data, state: InterchangeWeekPlanState, library: InterchangePlanLibrary,
        runningDayIDs: Set<UUID> = [], now: Date, calendar: Calendar = .current
    ) -> InterchangeBlockRevisionValidation {
        if case .failure(let failure) = InterchangePlanDecoder.checkHeader(data) {
            return .invalid(errors: [failure.issue], warnings: [])
        }
        let decoder = InterchangeExportEncoder.makePlanDecoder(calendar: calendar)
        let plan: InterchangeBlockRevision
        do {
            plan = try decoder.decode(InterchangeBlockRevision.self, from: data)
        } catch let error as DecodingError {
            return .invalid(errors: [InterchangePlanDecoder.describe(error)], warnings: [])
        } catch {
            return .invalid(errors: [.error(.unreadableFile, path: "", error.localizedDescription)], warnings: [])
        }
        return validate(
            plan, state: state, library: library, runningDayIDs: runningDayIDs, now: now, calendar: calendar
        )
    }

    public static func validate(
        _ plan: InterchangeBlockRevision, state: InterchangeWeekPlanState, library: InterchangePlanLibrary,
        runningDayIDs: Set<UUID> = [], now: Date, calendar: Calendar = .current
    ) -> InterchangeBlockRevisionValidation {
        let days = plan.days.map { ($0.exercises ?? []).map(\.sets.count) }
        let segments = plan.days.compactMap { $0.cycling?.segments.count }
            + (plan.rideTemplates ?? []).map(\.segments.count)
        if let issue = InterchangePlanLimits.oversized(
            days, newExercises: plan.newExercises?.count ?? 0, rideTemplates: plan.rideTemplates?.count ?? 0,
            adjustments: plan.exerciseAdjustments?.count ?? 0, segments: segments
        ) {
            return .invalid(errors: [issue], warnings: [])
        }
        var check = Check(
            plan: plan, state: state, library: library, runningDayIDs: runningDayIDs, now: now, calendar: calendar
        )
        return check.run()
    }
}

// MARK: - One run

extension InterchangeBlockRevisionValidator {

    /// One day of the block as it ends up after the revision.
    nonisolated struct FinalDay {
        var id: UUID?
        var week: Int
        var date: Date
        var isRide: Bool
        var status: TrainingDayStatus
        /// Trainable afterwards: open and not in the past.
        var isOpen: Bool
    }

    nonisolated struct Check {

        let plan: InterchangeBlockRevision
        let state: InterchangeWeekPlanState
        let library: InterchangePlanLibrary
        let runningDayIDs: Set<UUID>
        let calendar: Calendar
        let today: Date
        var errors: [InterchangePlanIssue] = []
        var warnings: [InterchangePlanIssue] = []
        /// The block plan's rules for the days' content, over a plan that holds only the
        /// revision's new exercises and ride templates.
        var content: InterchangePlanValidator.Run

        init(
            plan: InterchangeBlockRevision, state: InterchangeWeekPlanState, library: InterchangePlanLibrary,
            runningDayIDs: Set<UUID>, now: Date, calendar: Calendar
        ) {
            self.plan = plan
            self.state = state
            self.library = library
            self.runningDayIDs = runningDayIDs
            self.calendar = calendar
            today = calendar.startOfDay(for: now)
            let blockName = state.blocks.first { $0.id == plan.blockId }?.name ?? ""
            let carrier = InterchangePlan(
                format: plan.format, formatVersion: plan.formatVersion, createdAt: nil, createdBy: nil,
                basedOnExportAt: nil, athleteId: nil, replacesBlockId: nil,
                block: InterchangePlan.Block(name: blockName, note: nil, trainingWeekdays: [], startOneRepMaxes: nil),
                newExercises: plan.newExercises, rideTemplates: plan.rideTemplates, weeks: [], exerciseAdjustments: nil
            )
            content = InterchangePlanValidator.Run(plan: carrier, library: library, calendar: calendar)
        }

        mutating func error(_ code: InterchangePlanIssue.Code, _ path: String, _ message: String) {
            errors.append(.error(code, path: path, message))
        }

        mutating func warning(_ code: InterchangePlanIssue.Code, _ path: String, _ message: String) {
            warnings.append(.warning(code, path: path, message))
        }

        func label(_ weekName: String, _ date: Date) -> String {
            InterchangePlanPath.join(weekName, InterchangePlanValidator.dayLabel(date, calendar: calendar))
        }

        // MARK: Run

        mutating func run() -> InterchangeBlockRevisionValidation {
            checkHeader()
            let adjustments = InterchangeExerciseAdjustments.check(
                plan.exerciseAdjustments ?? [], exercises: library.exercises
            )
            errors += adjustments.errors
            warnings += adjustments.warnings
            if plan.days.isEmpty && (plan.exerciseAdjustments ?? []).isEmpty && (plan.removeWeeks ?? []).isEmpty {
                error(.revisionEmpty, "days", "The revision changes no day or week and adjusts no exercise.")
            }
            guard let block = state.blocks.first(where: { $0.id == plan.blockId }) else {
                error(.weekUnknownBlock, "blockId", "No block with this id — use a block id from the context file.")
                return .invalid(errors: errors, warnings: warnings)
            }
            checkBlock(block)
            content.checkNewExercises()
            content.checkRideTemplates()
            content.checkCoachedAthleteRides()

            let weekNames = checkNewWeeks(block)
            var finals = initialDays(block)
            let operations = resolveDays(block, weekNames: weekNames, finals: &finals)
            let removedWeeks = resolveRemovedWeeks(
                block, weekNames: weekNames, operations: operations, finals: finals
            )
            checkFinalState(block, weekNames: weekNames, operations: operations, finals: finals)
            checkOneRepMaxes(block)
            let templateReplacements = content.checkReplacedTemplates()
            errors += content.errors
            warnings += content.warnings
            guard errors.isEmpty else { return .invalid(errors: errors, warnings: warnings) }
            return .valid(validated(
                block, weekNames: weekNames, operations: operations, finals: finals, removedWeeks: removedWeeks,
                factorChanges: adjustments.changes, templateReplacements: templateReplacements
            ))
        }

        private mutating func checkBlock(_ block: InterchangeWeekPlanState.Block) {
            if !block.isOpen {
                error(
                    .weekBlockClosed, "blockId", "“\(block.name)” is closed; a revision only changes an open block."
                )
            }
            if block.hasPendingWeeks {
                error(
                    .revisionPendingWeeks, "blockId",
                    "“\(block.name)” has weeks that were never created (\"Create weeks\" in the Plan tab). "
                        + "Create them on the phone, export again and revise the new file."
                )
            }
        }

        /// The checked revision: its operations by new date, and what the preview tells.
        private mutating func validated( // swiftlint:disable:this function_parameter_count
            _ block: InterchangeWeekPlanState.Block, weekNames: [String],
            operations: [InterchangeBlockRevisionOperation], finals: [FinalDay], removedWeeks: Set<Int>,
            factorChanges: [InterchangeFactorChange], templateReplacements: [InterchangeTemplateReplacement]
        ) -> InterchangeValidatedBlockRevision {
            let ordered = operations.sorted { lhs, rhs in
                let left = calendar.startOfDay(for: lhs.newDate)
                let right = calendar.startOfDay(for: rhs.newDate)
                return left != right ? left < right : !lhs.isRide && rhs.isRide
            }
            let endsBlock = !finals.contains { $0.isOpen }
            if endsBlock {
                warning(
                    .revisionEndsBlock, "days",
                    "No open day is left afterwards, so “\(block.name)” is done once the revision is applied."
                )
            }
            var validated = InterchangeValidatedBlockRevision(
                plan: plan, blockId: block.id, blockName: block.name, weekNames: weekNames,
                existingWeekCount: block.weeks.count, operations: ordered, warnings: warnings,
                factorChanges: factorChanges, templateReplacements: templateReplacements
            )
            validated.lockedDayCount = block.weeks.flatMap(\.days).filter { !isChangeable($0) }.count
            validated.endsBlock = endsBlock
            validated.removedWeekIndices = removedWeeks.sorted()
            validated.lastDay = finals.map { calendar.startOfDay(for: $0.date) }.max()
            validated.diff = diff(block, weekNames: weekNames, operations: ordered, removedWeeks: removedWeeks)
            return validated
        }

        private mutating func checkHeader() {
            if plan.format != InterchangePlan.formatIdentifier {
                error(.unknownFormat, "format", "Expected \"\(InterchangePlan.formatIdentifier)\".")
            }
            if plan.formatVersion != InterchangePlan.currentFormatVersion {
                error(
                    .unsupportedVersion, "formatVersion",
                    "This app reads version \(InterchangePlan.currentFormatVersion), found \(plan.formatVersion)."
                )
            }
            if let issue = library.athlete?.issue(forPlanAthleteID: plan.athleteId) { errors.append(issue) }
            if let basedOn = plan.basedOnExportAt, let logged = state.lastLoggedSetAt, basedOn < logged {
                warning(
                    .staleExport, "basedOnExportAt",
                    "The revision is based on an export older than the last logged set — newer training isn't "
                        + "considered. The days it changes are checked against the phone."
                )
            }
        }

        /// Open, not in the past and not holding a running session: a day a revision may change.
        func isChangeable(_ day: InterchangeWeekPlanState.Day) -> Bool {
            day.isOpen && calendar.startOfDay(for: day.date) >= today && !runningDayIDs.contains(day.id)
        }

        // MARK: New weeks

        /// The block's week names followed by the new weeks', after checking the new weeks.
        private mutating func checkNewWeeks(_ block: InterchangeWeekPlanState.Block) -> [String] {
            var names = block.weeks.map(\.name)
            var keys: Set<String> = []
            for (index, week) in (plan.newWeeks ?? []).enumerated() {
                let trimmed = week.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let name = trimmed.isEmpty ? "W\(block.weeks.count + index + 1)" : trimmed
                let path = InterchangePlanPath.join("newWeeks[\(index)]", name)
                let key = week.key.trimmingCharacters(in: .whitespacesAndNewlines)
                if key.isEmpty {
                    error(.revisionInvalidNewWeek, path, "A new week needs a \"key\" the days can name.")
                } else if !keys.insert(key).inserted {
                    error(.revisionInvalidNewWeek, path, "The key \"\(key)\" names two new weeks.")
                } else if block.weeks.contains(where: {
                    $0.id.uuidString.caseInsensitiveCompare(key) == .orderedSame
                }) {
                    error(.revisionInvalidNewWeek, path, "The key \"\(key)\" is the id of an existing week.")
                }
                if let percent = week.rideScalePercent, !InterchangeRidePlan.scalePercentRange.contains(percent) {
                    let range = InterchangeRidePlan.scalePercentRange
                    error(
                        .invalidRide, InterchangePlanPath.join(path, "rideScalePercent"),
                        "rideScalePercent must be between \(range.lowerBound) and \(range.upperBound)."
                    )
                }
                names.append(name)
            }
            if let count = plan.newWeeks?.count, count > 0 {
                warning(
                    .revisionExtendsBlock, "newWeeks",
                    "The revision makes “\(block.name)” \(count) week\(count == 1 ? "" : "s") longer."
                )
            }
            return names
        }

        /// The index of the week `reference` names: an existing week's id or a new week's key.
        func weekIndex(_ reference: String, in block: InterchangeWeekPlanState.Block) -> Int? {
            let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
            if let id = UUID(uuidString: trimmed), let index = block.weeks.firstIndex(where: { $0.id == id }) {
                return index
            }
            guard let index = (plan.newWeeks ?? []).firstIndex(where: {
                $0.key.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed
            }) else { return nil }
            return block.weeks.count + index
        }

        func weekPercent(_ index: Int, block: InterchangeWeekPlanState.Block) -> Int? {
            if index < block.weeks.count { return block.weeks[index].rideScalePercent }
            let new = plan.newWeeks ?? []
            let offset = index - block.weeks.count
            return new.indices.contains(offset) ? new[offset].rideScalePercent : nil
        }
    }
}
