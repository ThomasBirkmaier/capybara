import CapybaraTraining
import Foundation

/// Issue #1074: the running 1RM estimate (`OneRepMaxEstimate`) as the app works it out, here from
/// the exported sets: the same groups, errors and filter, read with the lift's load curve. A single
/// day's form varies by more than a block's change, so the weekly series, the block review and the
/// block comparison read a lift's progress from the estimate, with the weekly best e1RM only beside it.
extension ExchangeQueries {

    /// One state of the estimate: after a measured day, or as of a date with its spread grown.
    struct EstimatePoint: Equatable {
        var date: Date
        var kg: Double
        /// Half the width of the 80 % band, ± kg.
        var band: Double
    }

    /// The estimate of a lift at the start and at the end of a stretch of days.
    struct EstimateChange: Equatable {
        var start: EstimatePoint
        var end: EstimatePoint

        /// End minus start; nil unless both stem from different days, as in the app (`LiftChange`).
        var changeKg: Double? { end.date > start.date ? end.kg - start.kg : nil }

        var changePercent: Double? {
            guard let changeKg, start.kg > 0 else { return nil }
            return changeKg / start.kg * 100
        }
    }

    /// Whether the app keeps a running estimate of `exercise`: a main lift loaded with reps.
    func hasRunningEstimate(_ exercise: ExchangeData.Exercise) -> Bool {
        guard exercise.kind == .mainLift else { return false }
        let load = SetLoad(rawValue: exercise.loadRaw) ?? .default(for: .mainLift)
        let target = SetTarget(rawValue: exercise.targetRaw) ?? .default(for: .mainLift)
        return load == .loaded && target == .reps
    }

    /// The main lifts with a running estimate, by id.
    var estimatedLifts: [ExchangeData.Exercise] {
        data.exercises.filter(hasRunningEstimate)
    }

    /// The lift's estimate after every measured day, oldest first (`OneRepMaxEstimate.states`):
    /// its done sets on completed days, also where it was logged as a substitute, in the order
    /// day, slot, set, each day rated per set or per row as its `ratedPerSet` says
    /// (calculation-rules.md › "Running 1RM estimate"). Empty for an exercise the app keeps no
    /// estimate of.
    func estimateStates(_ lift: ExchangeData.Exercise) -> [OneRepMaxEstimate.State] {
        guard hasRunningEstimate(lift) else { return [] }
        var sets: [OneRepMaxEstimate.DoneSet] = []
        for block in data.blocks {
            for day in block.cycles.flatMap(\.days) where day.status == .completed {
                for (position, slot) in (day.exercises ?? []).enumerated()
                where ExchangeData.performedExerciseId(slot) == lift.id {
                    sets += data.loggedSets(slot).compactMap { set -> OneRepMaxEstimate.DoneSet? in
                        // A loaded set without a weight is skipped (`LoggedSet.isSkipped`); any other
                        // set stays, so it ends a group as in the app.
                        guard !set.flag("skipped"), let weight = set.double("weightKg"), weight > 0 else { return nil }
                        return OneRepMaxEstimate.DoneSet(
                            dayDate: day.date, slotOrder: position, setIndex: set.int("setIndex") ?? 0,
                            weight: weight, reps: set.int("reps") ?? 0, rpe: set.double("rpe"),
                            ratedPerSet: day.ratedPerSet ?? false,
                            dayStartedAt: day.startedAt, dayID: day.id.uuidString
                        )
                    }
                }
            }
        }
        // Issue #1091: an export of older rules is read as the app that wrote it computed.
        let measurements = OneRepMaxEstimate.measurements(
            sets, curve: data.curve(forExercise: lift.id), reading: data.knowsSetFatigue ? .perSet : .groups,
            calendar: calendar
        )
        return OneRepMaxEstimate.states(measurements, calendar: calendar)
    }

    /// The states of every lift with a running estimate, by id (lifts without a state left out).
    func allEstimateStates() -> [UUID: [OneRepMaxEstimate.State]] {
        var result: [UUID: [OneRepMaxEstimate.State]] = [:]
        for lift in estimatedLifts {
            let states = estimateStates(lift)
            if !states.isEmpty { result[lift.id] = states }
        }
        return result
    }

    /// The calendar days among `days` that were completed and hold a performed set of `liftId`:
    /// the only days a state of the lift can belong to.
    func liftDays(_ liftId: UUID, in days: [ExchangeData.Day]) -> Set<Date> {
        Set(days.filter { day in
            day.status == .completed && (day.exercises ?? []).contains { slot in
                ExchangeData.performedExerciseId(slot) == liftId
                    && data.loggedSets(slot).contains(where: ExchangeData.isPerformed)
            }
        }.map { calendar.startOfDay(for: $0.date) })
    }

    /// The estimate after the first and after the last measured day of the lift among `days`
    /// (issue #745, the app's `BlockReview.liftChange`); nil without one.
    func estimateChange(
        _ states: [OneRepMaxEstimate.State], liftId: UUID, days: [ExchangeData.Day]
    ) -> EstimateChange? {
        let wanted = liftDays(liftId, in: days)
        let inside = states.filter { wanted.contains($0.date) }
        guard let first = inside.first, let last = inside.last else { return nil }
        return EstimateChange(start: Self.point(first), end: Self.point(last))
    }

    /// The estimate as of `date`: the last state on or before it with its spread grown by the days
    /// since (`OneRepMaxEstimate.current`), dated to that state's day; nil before the first.
    func estimate(_ states: [OneRepMaxEstimate.State], asOf date: Date) -> EstimatePoint? {
        guard let current = OneRepMaxEstimate.current(states, now: date, calendar: calendar) else { return nil }
        return EstimatePoint(date: current.lastMeasured, kg: current.kilograms, band: current.band)
    }

    static func point(_ state: OneRepMaxEstimate.State) -> EstimatePoint {
        EstimatePoint(date: state.date, kg: state.kilograms, band: state.band)
    }

    static func tenth(_ value: Double?) -> JSONValue {
        .decimal(value.map { ($0 * 10).rounded() / 10 })
    }

    func json(_ point: EstimatePoint) -> JSONValue {
        .object(["date": dayLabel(point.date), "kg": Self.tenth(point.kg), "band": Self.tenth(point.band)])
    }

    func json(_ change: EstimateChange) -> JSONValue {
        .compact([
            "start": json(change.start),
            "end": json(change.end),
            "changeKg": Self.tenth(change.changeKg),
            "changePercent": Self.tenth(change.changePercent)
        ])
    }

    // MARK: - Weekly series

    /// The columns `weekly_series` adds to each lift's week (issue #1074): the estimate after the
    /// lift's last measured day of the week and its spread (± kg); null in a week without one.
    static let weekEstimateColumns = ["estimateKg", "estimateBand"]

    /// The cells of `weekEstimateColumns` for one lift's week row of the file's series.
    func weekEstimate(_ row: ExchangeData.Row, states: [OneRepMaxEstimate.State], liftId: UUID) -> [JSONValue] {
        guard let cycleId = row.uuid("cycleId"),
              let cycle = data.blocks.lazy.flatMap(\.cycles).first(where: { $0.id == cycleId })
        else { return [.null, .null] }
        let days = liftDays(liftId, in: cycle.days)
        guard let last = states.last(where: { days.contains($0.date) }) else { return [.null, .null] }
        let point = Self.point(last)
        return [Self.tenth(point.kg), Self.tenth(point.band)]
    }
}
