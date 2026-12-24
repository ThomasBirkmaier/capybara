import CapybaraTraining
import Foundation

/// Issue #1075: turns a plan's days and the export's days around them into `PlanContext.Day`s:
/// what each day counts (sets, hard sets, heavy legs, time at a hard power), how long it takes and
/// what load it carries. A trained day keeps the load `training_load` gave it; a planned one gets
/// the estimate the plan's days get, so both sides of the window are counted alike.
struct PlanContextBuilder {

    /// What an exercise counts as in the context.
    struct Lift {
        var name: String
        /// A lifting exercise (main lift, variation, accessory), which bears load.
        var lifting: Bool
        /// A main lift or a variation.
        var againstMainLift: Bool
        /// A squat or deadlift, or one of their variations.
        var legs: Bool
    }

    /// One set of a day.
    struct LiftSet {
        var lift: Lift
        var rpe: Double?
    }

    /// One day of the export with the week it is in.
    struct PlacedDay {
        var day: ExchangeData.Day
        var cycle: ExchangeData.Cycle
        var blockId: UUID
    }

    /// A ride's planned time at `PlanContext.hardRidePercentOfFTP` or more; free segments without
    /// watts count at this share of FTP, as the structure strip draws them.
    static let freeSegmentShareOfFTP = 0.5

    let data: ExchangeData
    let calendar: Calendar
    let now: Date
    let timing: ExchangeData.SessionTiming?
    /// The sessions of `training_load` of both files, the context's winning.
    let sessions: [ExchangeData.Row]
    let loads: [UUID: Double]
    let placed: [PlacedDay]
    /// The plan's new ride templates, then the athlete's own.
    var templates: [RideTemplate]
    /// The plan's new exercises by key.
    var newExercises: [String: InterchangePlan.NewExercise] = [:]
    /// The 1RM factors the plan sets for variations, by exercise id.
    var factorChanges: [UUID: Double] = [:]

    init(data: ExchangeData, calendar: Calendar, now: Date = Date(), planTemplates: [RideTemplate] = []) {
        self.data = data
        self.now = now
        // Weeks start on Monday as in the app and `training_load`, whatever the Mac's locale says.
        self.calendar = calendar.mondayFirst
        timing = data.sessionTiming
        let rows = Self.sessions(data)
        sessions = rows
        var loads: [UUID: Double] = [:]
        for row in rows {
            guard let id = row.uuid("id"), let load = row.double("load") else { continue }
            loads[id] = load
        }
        self.loads = loads
        // Only the sessions that count (review finding 29): a day a block that ended left planned
        // adds nothing to a week.
        placed = ExchangeQueries(data: data, calendar: calendar, now: now).countedDays.map { entry in
            PlacedDay(day: entry.day, cycle: entry.cycle, blockId: entry.block.id)
        }
        templates = planTemplates + data.context.rideTemplates
    }

    private static func sessions(_ data: ExchangeData) -> [ExchangeData.Row] {
        let recent = data.context.trainingLoad.map { load in
            load.sessions.map { ExchangeData.Row(cells: $0, columns: load.columns.sessions) }
        } ?? []
        let older = data.history?.trainingLoad.map { load in
            load.sessions.map { ExchangeData.Row(cells: $0, columns: load.columns.sessions) }
        } ?? []
        let known = Set(recent.compactMap { $0.uuid("id") })
        return older.filter { row in row.uuid("id").map { !known.contains($0) } ?? true } + recent
    }

    // MARK: - Exercises

    func lift(id: UUID?) -> Lift? {
        guard let id, let exercise = data.exercise(id: id), let kind = exercise.kind else { return nil }
        return Lift(
            name: exercise.name, lifting: Strain.bearsStrain(kind),
            againstMainLift: kind == .mainLift || kind == .variation, legs: isLegLift(exercise)
        )
    }

    func lift(_ slot: InterchangePlan.Slot) -> Lift? {
        if let id = slot.exerciseId { return lift(id: id) }
        guard let key = slot.newExerciseKey, let definition = newExercises[key] else { return nil }
        var legs = false
        if definition.kind == .mainLift {
            legs = Self.isLegMainLift(shares: definition.muscleShares ?? [:], catalogKey: nil)
        } else if definition.kind == .variation {
            if let id = definition.oneRepMaxBaseExerciseId, let base = data.exercise(id: id) {
                legs = base.kind == .mainLift && isLegLift(base)
            } else if let baseKey = definition.oneRepMaxBaseNewExerciseKey, let base = newExercises[baseKey] {
                legs = base.kind == .mainLift && Self.isLegMainLift(shares: base.muscleShares ?? [:], catalogKey: nil)
            }
        }
        return Lift(
            name: definition.name, lifting: Strain.bearsStrain(definition.kind),
            againstMainLift: definition.kind == .mainLift || definition.kind == .variation, legs: legs
        )
    }

    /// A main lift whose muscles lie mostly in the legs (squat, deadlift), or a variation of one.
    func isLegLift(_ exercise: ExchangeData.Exercise) -> Bool {
        switch exercise.kind {
        case .mainLift?:
            return Self.isLegMainLift(shares: exercise.muscleShares, catalogKey: exercise.catalogKey)
        case .variation?:
            guard let baseID = exercise.baseExerciseId, let base = data.exercise(id: baseID), base.kind == .mainLift
            else { return false }
            return Self.isLegMainLift(shares: base.muscleShares, catalogKey: base.catalogKey)
        default:
            return false
        }
    }

    /// The built-in squat and deadlift, or a main lift with at least half of its muscle shares in
    /// quads, glutes and hamstrings.
    static func isLegMainLift(shares: [String: Double], catalogKey: String?) -> Bool {
        if let catalogKey, ["capy.exercise.squat", "capy.exercise.deadlift"].contains(catalogKey) { return true }
        let total = shares.values.reduce(0, +)
        let legs = ["quads", "glutes", "hamstrings"].reduce(0) { $0 + (shares[$1] ?? 0) }
        return total > 0 && legs / total >= 0.5
    }

    // MARK: - Counting a day

    /// Sets, hard sets and heavy legs of a strength day's sets.
    static func count(_ sets: [LiftSet], into day: inout PlanContext.Day) {
        let lifting = sets.filter(\.lift.lifting)
        day.sets = sets.count
        day.hardSets = lifting.filter { ($0.rpe ?? 0) >= TonnageDistribution.hardSetMinimumRPE }.count
        let heavy = lifting.filter { ($0.rpe ?? 0) >= PlanContext.heavyRPE }
        day.heavyLegs = PlanContext.unique(heavy.filter(\.lift.legs).map(\.lift.name))
        day.isHeavyLift = heavy.contains { $0.lift.againstMainLift }
        let names = PlanContext.unique(sets.filter(\.lift.againstMainLift).map(\.lift.name))
        day.name = names.isEmpty ? "Strength" : names.joined(separator: ", ")
    }

    /// A planned strength day's minutes (`SessionTiming.minutes`) and load: mean planned RPE of
    /// its lifting sets × minutes ÷ 6, as `training_load` counts a trained one.
    func estimate(_ sets: [LiftSet], into day: inout PlanContext.Day) {
        let minutes = (timing ?? ExchangeData.SessionTiming()).minutes(sets: sets.count)
        day.minutes = minutes
        let rpes = sets.filter(\.lift.lifting).compactMap(\.rpe).filter { $0 > 0 }
        guard sets.contains(where: \.lift.lifting) else {
            day.load = 0
            return
        }
        let rpe = rpes.isEmpty ? TrainingLoad.defaultStrengthRPE : rpes.reduce(0, +) / Double(rpes.count)
        day.load = TrainingLoad.rpeLoad(seconds: minutes * 60, rpe: rpe)
    }

    /// A ride's minutes, its time at a hard power and its load: hours × (NP ÷ FTP)² × 100, NP from
    /// the target watts (the fourth-power mean over the segments' seconds, a segment without watts
    /// at `freeSegmentShareOfFTP`). Without an FTP only the minutes.
    func estimate(_ segments: [RideSegment], into day: inout PlanContext.Day) {
        let total = segments.reduce(0) { $0 + max(0, $1.seconds) }
        day.minutes = Double(total) / 60
        guard let ftp = data.powerProfile?.thresholdWatts, ftp > 0, total > 0 else { return }
        let fallback = Double(ftp) * Self.freeSegmentShareOfFTP
        let hardWatts = Double(ftp) * PlanContext.hardRidePercentOfFTP / 100
        var fourth = 0.0
        var hard = 0
        for segment in segments where segment.seconds > 0 {
            let watts = segment.ergTarget.map { Double($0) } ?? fallback
            fourth += Double(segment.seconds) * pow(watts, 4)
            if watts >= hardWatts { hard += segment.seconds }
        }
        day.hardRideSeconds = hard
        let normalized = pow(fourth / Double(total), 0.25)
        day.load = TrainingLoad.powerLoad(seconds: Double(total), normalizedPower: normalized, thresholdWatts: ftp)
    }

    /// A ride as it will be ridden: a library ride resolved with the profile and its percentage
    /// (its own plus `weekPercent`), a ride in watts (or one ridden) as written.
    func segments(_ session: InterchangeCyclingSession, weekPercent: Int) -> [RideSegment] {
        if session.segments.isEmpty, let id = session.templateId,
           let template = RideLibrary.template(id: id, custom: templates) {
            let percent = InterchangeRidePlan.clampedPercent((session.scalePercent ?? 0) + weekPercent)
            return template.resolve(profile: data.powerProfile, planPercent: percent).segments
        }
        return InterchangeRidePlan.segments(from: session)
    }

    func rideName(_ session: InterchangeCyclingSession) -> String {
        let name = session.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        return session.templateId.map { RideLibrary.template(id: $0, custom: templates)?.name ?? $0 } ?? "Ride"
    }

    // MARK: - Days

    /// A day the plan writes, from its exercises or ride.
    func written(
        _ content: InterchangeBlockRevisionOperation.Content, date: Date, week: String, weekPercent: Int = 0
    ) -> PlanContext.Day {
        var day = PlanContext.Day(
            date: calendar.startOfDay(for: date), source: .plan, isRide: false, name: "", week: week
        )
        switch content {
        case .exercises(let slots):
            let sets = slots.flatMap { slot in
                lift(slot).map { lift in slot.sets.map { LiftSet(lift: lift, rpe: $0.rpe) } } ?? []
            }
            Self.count(sets, into: &day)
            estimate(sets, into: &day)
        case .ride(let session):
            day.isRide = true
            day.name = rideName(session)
            estimate(segments(session, weekPercent: weekPercent), into: &day)
        }
        return day
    }

    /// A day of the export as it stands: a trained one with what was done and the load
    /// `training_load` gave it, a planned one with its plan; nil for a skipped day.
    func existing(_ placed: PlacedDay) -> PlanContext.Day? {
        let day = placed.day
        guard day.status != .skipped else { return nil }
        let trained = day.status == .completed
        let isRide = ExchangeData.isRide(day)
        var result = PlanContext.Day(
            date: calendar.startOfDay(for: day.date), source: trained ? .trained : .planned, isRide: isRide,
            name: "Ride", week: nil
        )
        if isRide {
            if let session = day.cycling {
                result.name = rideName(session)
                estimate(segments(session, weekPercent: placed.cycle.rideScalePercent ?? 0), into: &result)
                // Issue #1140: a trained ride is long by the time ridden, not by its plan.
                if trained, let seconds = session.result?.durationSeconds, seconds > 0 {
                    result.minutes = seconds / 60
                }
            }
        } else {
            let sets = trained ? loggedSets(day) : plannedSets(day)
            Self.count(sets, into: &result)
            estimate(sets, into: &result)
            if trained, let seconds = day.durationSeconds { result.minutes = seconds / 60 }
        }
        if trained, let load = loads[day.id] { result.load = load }
        return result
    }

    private func plannedSets(_ day: ExchangeData.Day) -> [LiftSet] {
        (day.exercises ?? []).flatMap { slot -> [LiftSet] in
            guard let lift = lift(id: slot.exerciseId) else { return [] }
            return data.plannedSets(slot).map { LiftSet(lift: lift, rpe: $0.double("rpe")) }
        }
    }

    private func loggedSets(_ day: ExchangeData.Day) -> [LiftSet] {
        (day.exercises ?? []).flatMap { slot -> [LiftSet] in
            guard let lift = lift(id: ExchangeData.performedExerciseId(slot)) else { return [] }
            return data.loggedSets(slot).filter { ExchangeData.isPerformed($0) }
                .map { LiftSet(lift: lift, rpe: $0.double("rpe")) }
        }
    }
}
