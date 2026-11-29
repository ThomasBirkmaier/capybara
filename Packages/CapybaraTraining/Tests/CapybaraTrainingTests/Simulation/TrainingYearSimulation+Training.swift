import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining

/// One visit to the gym: the session screen's store, the stopwatch slot the screen keeps in
/// `@AppStorage`, and the wall clock that moves on with every set.
final class SimulatedSession {
    let store = SessionLogStore()
    var now: Date
    var stopwatch: ActiveWorkoutState?
    var completions: [Date] = []

    init(start: Date) {
        now = start
        store.now = { [unowned self] in self.now }
    }
}

// MARK: - The day

extension TrainingYearSimulation {
    /// Whatever is planned for today: strength first, then the ride.
    func trainToday() throws {
        catchUpOnAMissedDay()
        let calendar = SimulationCalendar.local
        let due = openDays()
            .filter { calendar.isDate($0.date, inSameDayAs: clock) }
            .sorted { ($0.isCycling ? 1 : 0, $0.sortOrder) < ($1.isCycling ? 1 : 0, $1.sortOrder) }
        for day in due {
            if day.isCycling {
                try ride(day)
            } else {
                try trainOrPostpone(day)
            }
        }
    }

    /// The still planned days of the athlete's started blocks.
    func openDays() -> [TrainingDay] {
        trainingBlocks
            .filter { BlockLifecycle.isActive($0.lifecycleCandidate, today: clock, calendar: SimulationCalendar.local) }
            .flatMap(\.allDays)
            .filter { $0.status == .planned }
    }

    /// "Move to today": a strength day missed earlier this week is pulled onto a free day, when
    /// the app offers it.
    func catchUpOnAMissedDay() {
        guard let block = runningBlock else { return }
        let calendar = SimulationCalendar.local
        let candidates = block.allDays.map {
            TodayOverview.Candidate(id: $0.id, date: $0.date, status: $0.status, isCycling: $0.isCycling)
        }
        let overview = TodayOverview.overview(days: candidates, today: clock, calendar: calendar)
        guard overview.today.isEmpty,
              let missedID = overview.missed.first(where: { id in
                  TodayOverview.canMoveToToday(id, in: candidates, today: clock, calendar: calendar)
              }),
              let day = block.allDays.first(where: { $0.id == missedID }), !day.isCycling,
              random.chance(0.7)
        else { return }
        day.date = TodayOverview.movedToToday(day.date, today: clock, calendar: calendar)
        context.saveChanges()
        ledger.movedDays.insert(day.id)
        ledger.count("Day moved to today")
    }

    func trainOrPostpone(_ day: TrainingDay) throws {
        let roll = random.int(1...100)
        if roll <= 5 {
            skip(day)
        } else if roll <= 13, !ledger.movedDays.contains(day.id) {
            // No time today: the day stays open and is missed from tomorrow on.
            ledger.count("Day postponed")
        } else {
            try train(day)
        }
    }

    func skip(_ day: TrainingDay) {
        if day.isCycling {
            RideDayActions.skip(day, context: context)
        } else {
            SessionLogStore().skip(day, in: makeSessionContext())
        }
        check(day.status == .skipped, "skipping \(SimulationCalendar.iso(day.date)) left it \(day.status)")
        ledger.days[day.id] = .skipped
        ledger.count(day.isCycling ? "Ride skipped" : "Strength day skipped")
    }
}

// MARK: - Strength

extension TrainingYearSimulation {
    /// A whole strength session as the session screen drives it: open, Start, every set, the odd
    /// change of plan at the gym, Finish.
    func train(_ day: TrainingDay) throws {
        let athlete = try #require(profile)
        let session = SimulatedSession(start: clock)
        let store = session.store
        let opening = makeSessionContext()
        _ = timings.measure("open session") { store.materializeSets(for: day, in: opening) }
        session.stopwatch = WorkoutStopwatchSlot.startWrite(storedState: nil, forDayID: day.id, now: session.now)
        check(session.stopwatch != nil, "the stopwatch did not start on a free slot")
        store.stampStartedAt(day, at: session.now, in: opening)

        // Warm-up, then the exercises in plan order. Some days end after half of them.
        session.now += TimeInterval(random.int(300...600))
        let stopsEarly = random.chance(0.07)
        let slots = day.sortedExercises
        check(!slots.isEmpty, "the strength day on \(SimulationCalendar.iso(day.date)) has no exercises")
        for (index, slot) in slots.enumerated() {
            if stopsEarly, index >= max(1, slots.count / 2) { break }
            if index > 0, random.chance(0.03) {
                _ = store.skipExercise(slot, day: day, in: makeSessionContext())
                ledger.count("Exercise skipped")
                continue
            }
            if random.chance(0.04) { substitute(slot, store: store) }
            logOpenSets(of: slot, on: day, athlete: athlete, session: session)
            if random.chance(0.05) {
                store.addSet(to: slot, day: day, in: makeSessionContext())
                ledger.count("Extra set")
                logOpenSets(of: slot, on: day, athlete: athlete, session: session)
            }
        }
        if stopsEarly {
            ledger.count("Session ended early")
        } else if random.chance(0.04), let curl = exercise("biceps-curl") {
            let extra = store.addExtra(curl, to: day, in: makeSessionContext())
            ledger.count("Extra exercise")
            logOpenSets(of: extra, on: day, athlete: athlete, session: session)
        }
        finish(day, session: session)
        if random.chance(0.05) { reopenAndAmend(day, athlete: athlete, session: session) }
        clock = session.now
        recordBackupFile()
    }

    /// "Replace exercise…" before the first set: the barbell is taken, so the cable row it is.
    func substitute(_ slot: PlannedExercise, store: SessionLogStore) {
        guard slot.exercise?.catalogKey == ExerciseCatalog.importKey(for: "barbell-row"),
              let replacement = exercise("seated-cable-row") else { return }
        let replaced = store.applySubstitution(replacement, to: slot, in: makeSessionContext())
        check(replaced, "replacing an exercise without a logged set was refused")
        check(slot.effectiveExercise?.id == replacement.id, "the replaced slot doesn't perform its replacement")
        ledger.count("Exercise replaced")
    }

    /// Logs every open row of `slot`, one rest apart.
    func logOpenSets(
        of slot: PlannedExercise, on day: TrainingDay, athlete: AthleteProfile, session: SimulatedSession
    ) {
        let store = session.store
        var logged = 0
        while let set = TrainingSessionModel.activeSet(in: slot) {
            guard logged < 20 else {
                check(false, "\(slot.displayName ?? "an exercise") never runs out of open sets")
                return
            }
            logged += 1
            session.now += TimeInterval(random.int(90...240))
            let ctx = makeSessionContext()
            let values = performedValues(for: set, of: slot, on: day, store: store, in: ctx)
            store.model.pending[set.id] = values
            let outcome = timings.measure("log set") {
                store.toggleCompleted(set, exercise: slot, day: day, in: ctx)
            }
            check(!outcome.didReactivate, "logging an open set re-activated it")
            session.stopwatch = session.stopwatch?.markingFirstSet(at: session.now)
            session.completions.append(session.now)
            remember(set, values: values, slot: slot, day: day, at: session.now)
            if let record = outcome.newRecord { adopt(record, athlete: athlete, store: store) }
        }
    }

    /// What the athlete enters for a set: the sheet's pre-filled values, a step more or less on
    /// some sets, a rep short on others, and the RPE it felt like.
    func performedValues(
        for set: LoggedSet, of slot: PlannedExercise, on day: TrainingDay, store: SessionLogStore,
        in ctx: SessionContext
    ) -> TrainingSessionModel.PendingSet {
        var values = store.effectiveValues(for: set, exercise: slot, day: day, in: ctx)
        let metric = slot.effectiveExercise
        let step = metric?.resolvedWeightStepKg(global: ctx.increment) ?? ctx.increment
        if metric?.isLoaded ?? true {
            var weight = values.weight ?? 0
            if weight <= 0 { weight = 20 }
            if random.chance(0.12) {
                weight += step
            } else if random.chance(0.08) {
                weight = max(step, weight - step)
            }
            values.weight = weight
        } else if metric?.load == .bodyweightPlus {
            values.weight = random.chance(0.3) ? 5 : 0
        }
        if (metric?.target ?? .reps) == .time {
            values.durationSeconds = max(10, (values.durationSeconds ?? 30) + Double(random.int(-5...10)))
        } else {
            if values.reps <= 0 { values.reps = 8 }
            if random.chance(0.1) { values.reps = max(1, values.reps - 1) }
        }
        if let metric, let weight = values.weight,
           let felt = feltRPE(weight: weight, reps: values.reps, lift: metric.id) {
            values.rpe = felt
        } else {
            let shift: Double = random.pick([-1, -0.5, 0, 0, 0, 0.5]) ?? 0
            values.rpe = min(RPETable.maxRPE, max(RPETable.minRPE, values.rpe + shift))
        }
        return values
    }

    /// What a main lift can really be lifted for this week: a slow, steady gain over the years.
    func capacity(of lift: UUID) -> Double? {
        capacityAtStart[lift].map { $0 * (1 + 0.12 * Double(week) / 52) }
    }

    /// The RPE a main-lift set feels like: the one whose 1RM estimate comes closest to what the
    /// athlete can really lift, half a point off on some days. Nil for every other exercise.
    func feltRPE(weight: Double, reps: Int, lift: UUID) -> Double? {
        guard let capacity = capacity(of: lift) else { return nil }
        let scale = stride(from: RPETable.minRPE, through: RPETable.maxRPE, by: 0.5)
        let closest = scale.min { lhs, rhs in
            let left = OneRepMax.estimated(weight: weight, reps: reps, rpe: lhs) ?? .infinity
            let right = OneRepMax.estimated(weight: weight, reps: reps, rpe: rhs) ?? .infinity
            return abs(left - capacity) < abs(right - capacity)
        }
        guard let closest else { return nil }
        let shift: Double = random.pick([-0.5, 0, 0, 0, 0.5]) ?? 0
        return min(RPETable.maxRPE, max(RPETable.minRPE, closest + shift))
    }

    /// Files a logged set in the ledger, as the athlete entered it.
    func remember(
        _ set: LoggedSet, values: TrainingSessionModel.PendingSet, slot: PlannedExercise, day: TrainingDay,
        at date: Date
    ) {
        let metric = slot.effectiveExercise
        ledger.sets[set.id] = SimulationLedger.LoggedSetEntry(
            dayID: day.id, exerciseID: metric?.id,
            weight: (metric?.recordsWeight ?? true) ? (values.weight ?? 0) : 0,
            reps: values.reps, rpe: values.rpe, durationSeconds: values.durationSeconds, completedAt: date
        )
        ledger.count("Set logged")
    }

    /// The "new 1RM?" offer after a strong set: mostly taken, sometimes declined.
    func adopt(_ record: SessionLogStore.OneRepMaxPR, athlete: AthleteProfile, store: SessionLogStore) {
        let tracked = ledger.trackedOneRepMaxes[record.exerciseId]
        check(
            tracked == record.currentValue,
            "\(record.exerciseName): the record offer compares against \(record.currentValue) kg, "
                + "the athlete tracks \(tracked.map { "\($0)" } ?? "nothing")"
        )
        check(record.newValue > record.currentValue, "\(record.exerciseName): a record below the tracked 1RM")
        guard random.chance(0.8) else {
            ledger.count("1RM record declined")
            return
        }
        store.adoptRecord(record, profile: athlete, in: makeSessionContext())
        ledger.trackedOneRepMaxes[record.exerciseId] = record.newValue
        ledger.count("1RM record adopted")
    }

    /// Finish, with the stopwatch's time and the rest-time figures the screen stamps. One in
    /// twenty forgets to finish for an hour; the idle cap takes the forgotten time off.
    func finish(_ day: TrainingDay, session: SimulatedSession) {
        session.now += TimeInterval(random.int(60...300))
        if random.chance(0.05) {
            session.now += 50 * 60
            session.stopwatch = IdleSessionNormalizer.normalize(
                state: session.stopwatch, lastActivity: day.latestCompletedAt, now: session.now
            )
            ledger.count("Finish forgotten")
        }
        let elapsed = session.stopwatch?.elapsed(at: session.now)
        let summary = RestTimeAnalytics.summary(
            completions: session.completions,
            pauses: session.stopwatch?.closedPauseIntervals(at: session.now) ?? []
        )
        let metrics = SessionLogStore.SessionFinishMetrics(
            timeToFirstSet: session.stopwatch?.firstSetElapsed,
            averageSetGap: summary?.averageSeconds, setGapSampleCount: summary?.sampleCount
        )
        session.store.finish(
            day, duration: SessionLogStore.resolvedDuration(elapsed: elapsed, existing: day.durationSeconds),
            metrics: metrics, in: makeSessionContext()
        )
        session.stopwatch = nil
        check(day.status == .completed, "finishing left the day \(day.status)")
        let duration = day.durationSeconds ?? 0
        check(
            duration > 0 && duration < 4 * 3_600,
            "the session on \(SimulationCalendar.iso(day.date)) lasted \(duration) s"
        )
        if ledger.days[day.id] != .completed { ledger.count("Strength day finished") }
        ledger.days[day.id] = .completed
    }

    /// Finished by mistake: reopen, correct the last set of the first exercise, finish again.
    func reopenAndAmend(_ day: TrainingDay, athlete: AthleteProfile, session: SimulatedSession) {
        let store = session.store
        let before = day.durationSeconds
        let banked = store.reopen(day, in: makeSessionContext(), canClaimSlot: true)
        check(day.status == .planned, "reopening left the day \(day.status)")
        check(banked == before, "reopening handed back \(banked ?? -1) s of \(before ?? -1) s")
        session.now += 120
        session.stopwatch = ActiveWorkoutState(dayId: day.id, accumulated: banked ?? 0, runningSince: session.now)
        store.stampStartedAt(day, at: session.now, in: makeSessionContext())
        if let slot = day.sortedExercises.first(where: \.isLogged), let set = slot.performedSets.last,
           var entry = ledger.sets[set.id] {
            let isTimed = (slot.effectiveExercise?.target ?? .reps) == .time
            let values = TrainingSessionModel.PendingSet(
                weight: set.weight > 0 ? set.weight : nil,
                reps: isTimed ? set.reps : set.reps + 1,
                rpe: set.rpe ?? 8,
                durationSeconds: isTimed ? (set.durationSeconds ?? 30) + 5 : set.durationSeconds
            )
            store.model.pending[set.id] = values
            let record = store.amend(set, exercise: slot, day: day, in: makeSessionContext())
            entry.reps = values.reps
            entry.durationSeconds = values.durationSeconds
            ledger.sets[set.id] = entry
            if let record { adopt(record, athlete: athlete, store: store) }
        }
        session.now += 60
        finish(day, session: session)
        ledger.count("Day reopened and corrected")
    }
}

// MARK: - Rides

extension TrainingYearSimulation {
    /// A planned ride of the block, ridden on the trainer ten minutes from now.
    func ride(_ day: TrainingDay) throws {
        let athlete = try #require(profile)
        if random.chance(0.06) {
            skip(day)
            return
        }
        complete(ride: day, startingAt: clock.addingTimeInterval(600), athlete: athlete)
    }

    /// A ride started from the Ride tab: free, or now and then a unit from the library. It
    /// belongs to the running block's current week, or to "Free rides" while no block runs.
    func rideFree(name: String) throws {
        let athlete = try #require(profile)
        let start = clock.addingTimeInterval(900)
        let template = week % 14 == 10 ? RideLibrary.template(id: "endurance-60") : nil
        let running = runningBlock
        let day = RideTabStart.makeRide(
            template: template, freeRideName: name, profile: athlete, now: start,
            calendar: SimulationCalendar.local, context: context
        )
        let home = day.cycle?.block
        if let running {
            check(
                home?.id == running.id,
                "a ride from the Ride tab went to “\(home?.name ?? "no block")” while “\(running.name)” runs"
            )
        } else {
            check(
                home?.holdsFreeRides == true,
                "a ride without a running block went to “\(home?.name ?? "no block")”"
            )
        }
        ledger.count(template == nil ? "Free ride started" : "Library ride started")
        complete(ride: day, startingAt: start, athlete: athlete)
    }

    /// Start, the recorded seconds, the result and Finish, as the ride screen does it.
    func complete(ride day: TrainingDay, startingAt start: Date, athlete: AthleteProfile) {
        RideDayActions.stampStart(day, at: start, profile: athlete.powerProfile, context: context)
        let isFree = day.isFreeRide
        var seconds: Int
        if isFree {
            seconds = 60 * random.int(25...50)
            let settings = FreeRide.start(profile: athlete.powerProfile, lastErgWatts: nil)
            RideDayActions.materializeFreeRide(day, settings: settings, endedAt: TimeInterval(seconds))
        } else {
            seconds = day.effectiveRideSegments.totalSeconds
        }
        let planned = day.effectiveRideSegments
        guard seconds > 0, !planned.isEmpty else {
            check(false, "the ride “\(day.rideName)” on \(SimulationCalendar.iso(day.date)) has nothing to ride")
            return
        }
        if !isFree, random.chance(0.1) {
            seconds = min(seconds, max(600, seconds * 2 / 3))
            ledger.count("Ride cut short")
        }
        let samples = recording(planned, seconds: seconds)
        let end = start.addingTimeInterval(TimeInterval(seconds))
        let result = RideDayActions.result(
            planned: planned,
            origin: .live(skips: [], endedAt: TimeInterval(seconds), startedAt: start, samples: samples),
            entry: RideDayActions.Entry(durationSeconds: TimeInterval(seconds), rpe: Double(random.int(3...8))),
            now: end
        )
        let saved = RideDayActions.finish(day, result: result, recording: samples, context: context)
        check(saved, "finishing the ride “\(day.rideName)” did not save")
        ledger.rides[day.id] = SimulationLedger.RideEntry(
            durationSeconds: result.durationSeconds, sampleCount: samples.count,
            averagePower: result.avgPower, startedAt: result.startedAt
        )
        ledger.rideOrder.append(day.id)
        ledger.days[day.id] = .completed
        ledger.count("Ride finished")
        clock = end
        recordBackupFile()
    }

    /// What the trainer, the pedals' cadence and the chest strap report, second by second.
    func recording(_ planned: [RideSegment], seconds: Int) -> RideSamples {
        var samples = RideSamples()
        var second = 0
        for segment in planned {
            let target = Double(segment.ergTarget ?? 150)
            var left = max(0, segment.seconds)
            while left > 0, second < seconds {
                samples.record(
                    second: second,
                    power: RideLiveReadings.Value(value: target + Double(random.int(-8...8)), source: .trainer),
                    cadence: RideLiveReadings.Value(value: Double(random.int(84...96)), source: .trainer),
                    heartRate: RideLiveReadings.Value(
                        value: 105 + target / 5 + Double(random.int(-3...3)), source: .strap
                    ),
                    erg: segment.mode == .erg
                )
                second += 1
                left -= 1
            }
        }
        return samples
    }

    /// Sunday's outdoor ride comes off the bike computer as a file. The athlete imports the whole
    /// folder every time, so everything from earlier weeks has to be recognised as known.
    func importWeekendRide(on today: Date) throws {
        let start = SimulationCalendar.at(9, 30, on: today)
        let seconds = 60 * random.int(45...75)
        var points: [ActivityPoint] = []
        points.reserveCapacity(seconds)
        var powerSum = 0
        for second in 0..<seconds {
            let power = 150 + random.int(-40...60)
            powerSum += power
            points.append(ActivityPoint(
                time: start.addingTimeInterval(TimeInterval(second)), distance: Double(second) * 7.5, speed: 7.5,
                heartRate: 125 + random.int(0...20), cadence: 80 + random.int(0...15), power: power
            ))
        }
        let series = try ActivitySeries(points: points, start: start).encoded()
        importFolder.append(ParsedActivity(
            source: .file, fileFormat: .fit, sport: .ride, name: "Weekend ride \(week + 1)", notes: "",
            start: start, elapsedSeconds: Double(seconds), movingSeconds: Double(seconds),
            distanceMeters: Double(seconds) * 7.5, averagePower: powerSum / seconds, averageHeartRate: 135,
            sourceFileName: "weekend-\(week + 1).fit", externalID: "", seriesData: series
        ))
        let known = try ActivityImport.knownActivities(in: context)
        let folder = importFolder
        let preview = timings.measure("import folder") { ActivityImport.preview(folder, known: known) }
        check(
            preview.toImport.count == 1 && preview.duplicateCount == folder.count - 1,
            "a folder of \(folder.count) rides with one new one offers \(preview.toImport.count) and names "
                + "\(preview.duplicateCount) known"
        )
        let inserted = try ActivityImport.insert(preview.toImport, into: context, importedAt: clock)
        ledger.activityIDs.formUnion(inserted.map(\.id))
        ledger.count("Ride imported")
    }
}
