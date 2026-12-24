import CapybaraTraining
import Foundation

/// Testing round 2: the open days of a block as `capybara.plan` writes them, so a revision or a
/// replacing block starts from the days as they stand instead of being rebuilt from the short
/// texts of `week_details` (notes and set details got lost on the way).
extension ExchangeQueries {

    /// `plan_days`: per week of `block` its open days (planned, nothing recorded) in the plan
    /// format, between `from` and `to` when given; trained, skipped and started days are only
    /// counted.
    public func planDays(_ block: ExchangeData.Block, from: Date?, to: Date?) -> JSONValue {
        let counted = Set(countedDays.map(\.day.id))
        var weeks: [JSONValue] = []
        for cycle in block.cycles {
            let inRange = cycle.days.filter { day in
                (from.map { day.date >= $0 } ?? true) && (to.map { day.date <= $0 } ?? true)
            }
            guard !inRange.isEmpty else { continue }
            let open = inRange.filter { day in
                day.status == .planned && !hasRecordedSets(day) && counted.contains(day.id)
            }
            .sorted { ($0.date, $0.startTime ?? "") < ($1.date, $1.startTime ?? "") }
            weeks.append(.compact([
                "name": .string(cycle.name),
                "weekId": .string(cycle.id.uuidString),
                "deload": cycle.deload == true ? .bool(true) : .null,
                "rideScalePercent": .integer(cycle.rideScalePercent),
                "days": .array(open.map { planDay(PlacedDay(block: block, cycle: cycle, day: $0)) }),
                "otherDays": .integer(inRange.count == open.count ? nil : inRange.count - open.count)
            ]))
        }
        let (oneRepMaxes, flagged) = blockOneRepMaxRows(block)
        return .compact([
            "block": .compact([
                "name": .string(block.name),
                "blockId": .string(block.id.uuidString),
                "status": .string(block.status.rawValue),
                "trainingWeekdays": .array(block.trainingWeekdays.map { .integer($0) }),
                "blockOneRepMaxes": oneRepMaxes.isEmpty ? .null : .array(oneRepMaxes)
            ]),
            "weeks": .array(weeks),
            "hint": .string(Self.planDaysHint),
            "oneRepMaxHint": flagged ? .string(Self.oneRepMaxHint) : .null,
            "source": source
        ])
    }

    /// The block's frozen 1RMs by exercise name; since #1140 each against the running estimate,
    /// its band and last measured day, marked `stale` and `aboveEstimate` (the frozen 1RM above
    /// estimate + band). `flagged` when any is either.
    private func blockOneRepMaxRows(_ block: ExchangeData.Block) -> (rows: [JSONValue], flagged: Bool) {
        let ages = estimateAges()
        var flagged = false
        let rows: [JSONValue] = (block.plannedOneRepMaxes ?? [:])
            .compactMap { key, value -> (name: String, value: JSONValue)? in
                guard let id = UUID(uuidString: key) else { return nil }
                let name = data.exerciseName(id) ?? key
                let age = ages[id]
                // Issue #1140: the frozen 1RM against the running estimate and its age.
                let above = age.map { value > $0.kg + ($0.band ?? 0) } ?? false
                if above || age?.isStale == true { flagged = true }
                return (name, .compact([
                    "exerciseId": .string(id.uuidString), "exercise": .string(name), "valueKg": .decimal(value),
                    "estimateKg": .decimal(age?.kg), "bandKg": .decimal(age?.band),
                    "lastMeasured": .text(age?.lastMeasured.map { ExchangeDates.day($0, calendar: calendar) }),
                    "stale": age?.isStale == true ? .bool(true) : .null,
                    "aboveEstimate": above ? .bool(true) : .null
                ]))
            }
            .sorted { $0.name < $1.name }
            .map(\.value)
        return (rows, flagged)
    }

    static let planDaysHint = """
        Open days as capybara.plan writes them: copy a day into a revision (keep dayId and checksum, \
        change what should change) or into a replacing block (leave dayId and checksum out). exercise \
        is only for reading; the format ignores it. A main lift's set without weight is planned against \
        the block 1RM; a set without rpe is a lighter row. plannedKg is the weight the app shows (block \
        1RM, load curve, sets before); only for reading, the format ignores it. otherDays counts the \
        week's days that are trained, started or skipped and not listed.
        """

    static let oneRepMaxHint = """
        Block 1RMs never change (#762): every planned kg of the block rests on them. When one lies above \
        the estimate and its band, plan that lift's RPE lower (about 3 % of the weight per RPE point); a \
        variation whose factor is off belongs in exerciseAdjustments. A stale estimate (no measured day \
        in 6 weeks) rests on old sets.
        """

    /// How `load_block` (#1140) writes a day: a replacing block's day (no id, checksum or weekday),
    /// or a revision's (id and checksum, no session type); both without `plannedKg`.
    enum DraftForm {
        case block
        case revision
    }

    /// One open day in the plan format, with what a revision needs to name it; for `load_block` in
    /// `form`, a ride without what only an export carries (result, origin, unit key) and a library
    /// ride without segments, its `scalePercent` with the week's `weekPercent` of an older
    /// export folded in.
    func planDay(_ placed: PlacedDay, form: DraftForm? = nil, weekPercent: Int = 0) -> JSONValue {
        let day = placed.day
        let ride = ExchangeData.isRide(day)
        let lines = ride || form != nil ? [] : setLines(placed)
        var cycling: JSONValue = .null
        if ride, let session = day.cycling {
            cycling = form == nil ? Self.planRide(session) : Self.draftRide(session, weekPercent: weekPercent)
        }
        return .compact([
            "dayId": form == .block ? .null : .string(day.id.uuidString),
            "checksum": form == .block ? .null : .text(day.checksum),
            "date": dayLabel(day.date),
            "weekday": form == nil ? .string(weekdayName(calendar.component(.weekday, from: day.date))) : .null,
            "startTime": .text(day.startTime),
            "note": .text(day.note),
            "sessionType": form == .revision ? .null : .string(
                ride ? InterchangeExport.Day.cyclingSessionType : InterchangeExport.Day.strengthSessionType
            ),
            "exercises": ride ? .null : .array((day.exercises ?? []).enumerated().map { index, slot in
                planSlot(slot, lines: lines.indices.contains(index) ? lines[index] : [])
            }),
            "cycling": cycling
        ])
    }

    private static func planRide(_ session: InterchangeCyclingSession) -> JSONValue {
        var session = session
        session.result = nil
        return (try? JSONValue.decode(JSONEncoder().encode(session))) ?? .null
    }

    private static func draftRide(_ session: InterchangeCyclingSession, weekPercent: Int) -> JSONValue {
        guard case .object(var members) = planRide(session) else { return .null }
        for key in ["result", "origin", "unitKey", "resultKept"] { members[key] = nil }
        if session.templateId != nil {
            // A library day carries no segments in a plan; the app resolves them from the template.
            members["segments"] = nil
            let percent = InterchangeRidePlan.clampedPercent((session.scalePercent ?? 0) + weekPercent)
            members["scalePercent"] = percent == 0 ? nil : .integer(percent)
        }
        return .object(members)
    }

    /// A slot's sets; since #1140 a set without weight carries `plannedKg`, the weight the app
    /// plans for it (`lines`, from `setLines`), for a loaded main lift or variation.
    private func planSlot(_ slot: ExchangeData.Slot, lines: [SetLine]) -> JSONValue {
        let sets: [JSONValue] = data.plannedSets(slot).enumerated().map { index, row in
            let rpe = row.double("rpe") ?? 0
            let weight = row.double("weightKg")
            let planned = weight == nil && lines.indices.contains(index) ? lines[index].plannedKg : nil
            return .compact([
                "reps": .integer(row.int("reps")),
                "rpe": rpe > 0 ? .decimal(rpe) : .null,
                "weight": .decimal(weight),
                "plannedKg": Self.tenth(planned),
                "durationSeconds": .decimal(row.double("durationSeconds").flatMap { $0 > 0 ? $0 : nil }),
                "isAMRAP": row.flag("amrap") ? .bool(true) : .null
            ])
        }
        return .compact([
            "exerciseId": .text(slot.exerciseId?.uuidString),
            "exercise": .text(data.exerciseName(slot.exerciseId) ?? slot.name),
            "note": .text(slot.note),
            "sets": .array(sets)
        ])
    }
}
