#if DEBUG
import Foundation
import SwiftData
import CapybaraTraining

/// Simulator-only demo data behind the `-seedDemoData` launch argument: one active block of
/// five weeks (the last a deload), three of them trained, with a ride each week; one fully
/// finished block (an earlier block), twelve weeks of squat and bench before that (`seedStrengthHistory`), and one
/// draft (issue #213) so every screen renders without a paired Mac. Never compiled into release builds; never runs twice (idempotent by block name).
@MainActor
enum DemoSeed {
    static let blockName = "Demo Hypertrophy"
    static let completedBlockName = "Demo GPP"
    static let planningBlockName = "Demo Peaking"
    static let historyBlockName = "Demo Base"

    private struct ExercisePlan {
        var sets: Int
        var reps: Int
        var rpe: Double
        var manualWeight: Double?
        var target: SetTarget = .reps
        var load: SetLoad = .loaded
        var durationSeconds: Double?
    }

    static func seedIfRequested(context: ModelContext) {
        guard CommandLine.arguments.contains("-seedDemoData") else { return }
        let existing = (try? context.fetch(FetchDescriptor<TrainingBlock>())) ?? []
        guard !existing.contains(where: { $0.name == blockName }) else { return }

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let activeStart = calendar.date(byAdding: .day, value: -21, to: today) else { return }

        let profile = AthleteProfile()
        profile.name = "Demo"
        // Zones and bests on the imported rides' page (issue #593) need a threshold and a max HR.
        profile.powerProfile = PowerProfile(thresholdWatts: 260, maxHeartRate: 188)
        context.insert(profile)
        let exercises = makeExercises(profile: profile, startDate: activeStart, context: context)

        seedActiveBlock(exercises, profile: profile, start: activeStart, today: today, context: context)

        // Finished block three weeks earlier (History tab): all days done, one skipped.
        if let gppStart = calendar.date(byAdding: .day, value: -21, to: activeStart),
           let gppSkipDay = calendar.date(byAdding: .day, value: 11, to: gppStart) {
            let gppWeeks = makeBlock(
                completedBlockName, profile: profile, startDate: gppStart, weeks: 2, context: context
            )
            let gppDays = seedDays(exercises, into: gppWeeks, startDate: gppStart, context: context) {
                calendar.isDate($0, inSameDayAs: gppSkipDay) ? .skipped : .completed
            }
            seedEarlierRide(around: gppDays, blockStart: gppStart, today: today, context: context)
            seedStrengthHistory(of: exercises.map(\.0), profile: profile, endingBefore: gppStart, context: context)
        }

        // A draft right after the active block's five weeks (issues #213, #515, #574): all days
        // planned, not scheduled yet, so it lists under Drafts — `-openPlanBlock`/`-openPlanDay`
        // land on it.
        if let peakingStart = calendar.date(byAdding: .day, value: 35, to: activeStart) {
            let peakingWeeks = makeBlock(
                planningBlockName, profile: profile, startDate: peakingStart, weeks: 2, context: context
            )
            // Issue #574: a draft until "Schedule block", whatever its dates.
            peakingWeeks.first?.block?.returnToDraft()
            for week in peakingWeeks { applySplitProgression(to: week) }
            let peakingDays = seedDays(
                exercises, into: peakingWeeks, startDate: peakingStart, context: context
            ) { _ in .planned }
            if let offset = calendar.dateComponents([.day], from: today, to: peakingStart).day {
                seedRides(
                    [DemoRide(offset + 1, .planned)], around: peakingDays,
                    today: today, context: context
                )
            }
        }
        seedImportedRides(today: today, context: context)
        context.saveChanges()
    }

    /// The running block, "Demo Hypertrophy", from `start`.
    private static func seedActiveBlock(
        _ exercises: [(Exercise, ExercisePlan)], profile: AthleteProfile, start: Date, today: Date,
        context: ModelContext
    ) {
        // Active block: three strength days a week (offsets 0/2/4, alternating two day plans)
        // over five weeks, anchored three weeks before today — NOT on a weekday (Monday, Sunday,
        // …), so the fourth week's days always land at today + {0, +2, +4}. That straddles today
        // by construction on every weekday and under every calendar `firstWeekday`: three weeks
        // trained, the rest planned (today included), so the block never fully completes into
        // History and never sits entirely in the future with no completed days to show, just
        // because "today" happens to fall on a locale's week boundary. Each week is its own cycle,
        // as Claude's plans and the planner make them (issue #1078: one cycle "W1–2" left Today's
        // block card a single wide tile, on the first App Store screenshot), and Today stands in
        // week 4 of 5, as in a real block.
        //
        // The trade: wherever days are bucketed into Monday-anchored calendar weeks, a
        // weekday-agnostic anchor doesn't fill them evenly; the block's own weeks (its cycles)
        // stay three days each. Expected, not a regression — uneven calendar weeks are cosmetic,
        // whereas the weekday anchor this replaced made the whole block disappear from the Start
        // tab (issue #383).
        let weeks = makeBlock(
            blockName, profile: profile, startDate: start, weeks: 5, endsWithDeload: true, context: context
        )
        for week in weeks { applySplitProgression(to: week) }
        let activeDays = seedDays(exercises, into: weeks, startDate: start, context: context) {
            $0 < today ? .completed : .planned
        }
        // A ride each week (issue #446), on its last day: three ridden, the heart a little calmer
        // each time, two planned, so the day lists, the ride screen and the unit's history have
        // both states to show.
        seedRides(
            [
                DemoRide(-15, .completed, heartRateOffset: 3), DemoRide(-8, .completed, heartRateOffset: 1.5),
                DemoRide(-1, .completed), DemoRide(6, .planned), DemoRide(13, .planned)
            ],
            around: activeDays, today: today, context: context
        )
    }

    /// Split progression for the planner smokes: RPE on the main lifts, reps on the rest.
    private static func applySplitProgression(to cycle: TrainingCycle) {
        cycle.progressionType = .moreWeight
        var mainConfig = ProgressionConfig(); mainConfig.rirDelta = -0.5
        cycle.progressionConfig = mainConfig
        cycle.accessoryProgressionType = .moreReps
        var accessoryConfig = ProgressionConfig(); accessoryConfig.repsDelta = 1
        cycle.accessoryProgressionConfig = accessoryConfig
    }

    /// A block of `weeks` cycles named W1, W2, … in order, one per week as Claude's plans and
    /// the planner make them; with `endsWithDeload` the last one is the "Deload" week.
    static func makeBlock(
        _ name: String, profile: AthleteProfile, startDate: Date, weeks: Int,
        endsWithDeload: Bool = false, context: ModelContext
    ) -> [TrainingCycle] {
        let block = TrainingBlock()
        block.name = name
        block.startDate = startDate
        block.profile = profile
        context.insert(block)
        return (0..<max(1, weeks)).map { index -> TrainingCycle in
            let cycle = TrainingCycle()
            let isDeload = endsWithDeload && index == weeks - 1
            cycle.name = isDeload ? "Deload" : "W\(index + 1)"
            cycle.isDeload = isDeload ? true : nil
            cycle.sortOrder = index
            cycle.isRoot = index == 0
            cycle.block = block
            context.insert(cycle)
            return cycle
        }
    }

    /// Three days a week (offsets 0/2/4, see `dayPlan`) from `startDate`, one week per cycle;
    /// `statusFor` decides per date. A deload week plans one set less at one RPE lower.
    /// `startDate` is deliberately not a weekday anchor — see the call site.
    @discardableResult
    private static func seedDays(
        _ exercises: [(Exercise, ExercisePlan)],
        into weeks: [TrainingCycle], startDate: Date, context: ModelContext,
        statusFor: (Date) -> TrainingDayStatus
    ) -> [TrainingDay] {
        let calendar = Calendar.current
        var seeded: [TrainingDay] = []
        for (weekOffset, cycle) in weeks.enumerated() {
            var plans = exercises
            if cycle.isDeloadWeek {
                plans = exercises.map { pair -> (Exercise, ExercisePlan) in
                    var lighter = pair.1
                    if lighter.sets > 1 { lighter.sets -= 1 }
                    lighter.rpe -= 1
                    return (pair.0, lighter)
                }
            }
            for (sortOrder, dayOffset) in [0, 2, 4].enumerated() {
                guard let date = calendar.date(
                    byAdding: .day, value: weekOffset * 7 + dayOffset, to: startDate
                ) else { continue }
                let day = TrainingDay()
                day.date = date
                day.sortOrder = sortOrder
                day.status = statusFor(date)
                day.cycle = cycle
                context.insert(day)
                seedExercises(dayPlan(plans, dayIndex: sortOrder), into: day, context: context)
                seeded.append(day)
            }
        }
        return seeded
    }

    /// The week's middle day trains the high-bar squat and push-ups, the other two the squat and
    /// curls (issue #1078: never two squats on one day); bench, plank and lateral raise every day.
    private static func dayPlan(
        _ plans: [(Exercise, ExercisePlan)], dayIndex: Int
    ) -> [(Exercise, ExercisePlan)] {
        guard plans.count == 7 else { return plans }
        let picks = dayIndex == 1 ? [2, 1, 4, 5, 6] : [0, 1, 3, 5, 6]
        return picks.map { plans[$0] }
    }

    /// Issue #628: the same ride once before, ten days into the finished block, so the ridden
    /// page has a comparison and a history of its unit; a little harder on the heart.
    private static func seedEarlierRide(
        around days: [TrainingDay], blockStart: Date, today: Date, context: ModelContext
    ) {
        guard let offset = Calendar.current.dateComponents([.day], from: today, to: blockStart).day else { return }
        seedRides(
            [DemoRide(offset + 10, .completed, heartRateOffset: 4)], around: days,
            today: today, context: context
        )
    }

    /// One seeded threshold ride: days from today, status, and how much higher the heart beats.
    private struct DemoRide {
        var offset: Int
        var status: TrainingDayStatus
        var heartRateOffset: Double = 0

        init(_ offset: Int, _ status: TrainingDayStatus, heartRateOffset: Double = 0) {
            self.offset = offset
            self.status = status
            self.heartRateOffset = heartRateOffset
        }
    }

    /// Adds a threshold ride for each of `rides` to the week
    /// of the last `existing` strength day on or before it (else the first), and renumbers each
    /// week's `sortOrder` by date so the rides sit between the strength days.
    private static func seedRides(
        _ rides: [DemoRide],
        around existing: [TrainingDay], today: Date, context: ModelContext
    ) {
        let calendar = Calendar.current
        let byDate = existing.sorted { $0.date < $1.date }
        var all = existing
        for ride in rides {
            guard let date = calendar.date(byAdding: .day, value: ride.offset, to: today),
                  let cycle = (byDate.last(where: { $0.date <= date }) ?? byDate.first)?.cycle else { continue }
            let day = TrainingDay()
            day.date = date
            day.status = ride.status
            day.cycle = cycle
            context.insert(day)
            day.sessionType = .cycling
            day.rideName = "Threshold 3 × 8"
            day.rideSegments = demoRide
            day.note = "Keep the recoveries truly easy."
            if ride.status == .completed {
                let total = demoRide.totalSeconds
                let start = date.addingTimeInterval(7 * 3600)
                // Issue #628: a recording, so the ridden page has its curves, bests and zones.
                let samples = demoRecording(heartRateOffset: ride.heartRateOffset)
                day.rideSamples = samples
                day.rideResult = RideResult(
                    source: .trainer, startedAt: start,
                    finishedAt: start.addingTimeInterval(TimeInterval(total + 120)),
                    durationSeconds: TimeInterval(total), avgPower: 198,
                    avgHeartRate: 139 + ride.heartRateOffset, rpe: 7,
                    segments: demoSegments(samples)
                )
                day.durationSeconds = TimeInterval(total)
                day.startedAt = start
            }
            all.append(day)
        }
        let weeks = Dictionary(grouping: all) { $0.cycle?.id }
        for days in weeks.values {
            for (index, day) in days.sorted(by: { $0.date < $1.date }).enumerated() {
                day.sortOrder = index
            }
        }
    }

    /// `demoRide` as the trainer, the pedals and the strap would have recorded it: the ERG
    /// targets with a little wobble, free riding around 130 W, the heart rate climbing a bit
    /// with each interval.
    private static func demoRecording(heartRateOffset: Double) -> RideSamples {
        var samples = RideSamples()
        var second = 0
        for segment in demoRide {
            for inSegment in 0..<segment.seconds {
                let wobble = sin(Double(second) / 7) * 5 + sin(Double(second) / 23) * 3
                let watts: Double
                if let range = segment.power {
                    watts = (range.lower + range.upper) / 2 + wobble
                } else if segment.cadence != nil {
                    watts = 230 + wobble
                } else {
                    watts = 130 + wobble
                }
                let isThreshold = segment.name.hasPrefix("Threshold")
                let progress = Double(inSegment) / Double(max(1, segment.seconds))
                let heartRate = (isThreshold ? 150 + 12 * progress + Double(second) / 400 : 118 + watts / 10)
                    + heartRateOffset
                let cadence = segment.cadence.map { ($0.lower + $0.upper) / 2 } ?? 88
                // Issue #501: the pedals' split, even but for the second threshold interval, so
                // the "Left / Right" card and its column in "Per interval" show.
                let balanceLeft = 50.2 + sin(Double(second) / 40) * 0.8
                    - (segment.name == "Threshold 2" ? 2.6 : 0)
                samples.record(
                    second: second,
                    power: .init(value: watts, source: .pedals),
                    cadence: .init(value: cadence + sin(Double(second) / 5) * 2, source: .pedals),
                    heartRate: .init(value: heartRate.rounded(), source: .strap),
                    erg: segment.mode == .erg, speedKmh: 22 + watts / 15, balanceLeft: balanceLeft
                )
                second += 1
            }
        }
        return samples
    }

    /// Each segment's figures against its targets, as a finished ride stores them.
    private static func demoSegments(_ samples: RideSamples) -> [RideResult.Segment] {
        let spans = RideMetrics.spans(
            planned: demoRide.map(\.seconds), skips: [], endedAt: TimeInterval(demoRide.totalSeconds)
        )
        return RideMetrics.segments(samples, spans: spans, planned: demoRide).map { figures in
            RideResult.Segment(
                index: figures.index, seconds: demoRide[figures.index].seconds, skipped: false,
                avgPower: figures.avgPower, avgCadence: figures.avgCadence, avgHeartRate: figures.avgHeartRate,
                timeInTarget: figures.timeInTarget, modeUsed: figures.modeUsed
            )
        }
    }

    private static let demoRide: [RideSegment] = {
        var segments = [
            RideSegment(name: "Warm-up", seconds: 600, mode: .erg, power: .init(140, 160)),
            RideSegment(name: "Openers", seconds: 60, mode: .free, cadence: .init(100, 110))
        ]
        for index in 1...3 {
            segments.append(RideSegment(
                name: "Threshold \(index)", seconds: 480, mode: .erg,
                power: .init(250, 270), cadence: .init(88, 95), heartRate: .init(150, 165)
            ))
            if index < 3 {
                segments.append(RideSegment(name: "Recovery", seconds: 240, mode: .erg, power: .init(130, 150)))
            }
        }
        segments.append(RideSegment(name: "Cool-down", seconds: 600, mode: .free))
        return segments
    }()

    private static func makeExercises(
        profile: AthleteProfile, startDate: Date, context: ModelContext
    ) -> [(Exercise, ExercisePlan)] {
        let squat = makeMetric("Squat", isMainLift: true, profile: profile, context: context)
        let bench = makeMetric("Bench Press", isMainLift: true, profile: profile, context: context)
        let curl = makeMetric("Curls", isMainLift: false, profile: profile, context: context)
        let raise = makeMetric("Lateral Raise", isMainLift: false, profile: profile, context: context)
        // Variation deriving its 1RM: Squat × 0.9 → library + planner show the factor path.
        let highBar = makeMetric(
            "High-Bar Squat", isMainLift: false, profile: profile, context: context
        )
        highBar.oneRMBaseExerciseId = squat.id
        highBar.oneRMFactor = 0.9
        // Non-loaded demo pair: a `.reps` bodyweight exercise and a `.time` held exercise —
        // both excluded from tonnage/muscle-strain (see `Exercise.isLoaded`).
        let pushUp = makeMetric(
            "Push-Up", isMainLift: false, profile: profile, context: context,
            load: .bodyweight
        )
        let plank = makeMetric(
            "Plank", isMainLift: false, profile: profile, context: context,
            target: .time, load: .bodyweight
        )

        // Muscle shares for the tonnage sheet: a weighted low-bar split, two plain
        // assignments — and Lateral Raise deliberately unassigned (exercises the nil bucket).
        squat.muscleShares = [.quads: 0.55, .glutes: 0.3, .lowerBackErectors: 0.15]
        highBar.muscleShares = [.quads: 0.9, .glutes: 0.1]
        bench.muscleShares = [.chest: 0.7, .triceps: 0.3]
        curl.muscleShares = [.biceps: 0.9, .forearms: 0.1]
        pushUp.muscleShares = [.chest: 0.8, .triceps: 0.2]
        plank.muscleShares = [.core: 1]

        let physiology = StrengthSnapshot()
        physiology.effectiveDate = startDate
        physiology.oneRepMaxes = [squat.id: 140, bench.id: 100]
        physiology.profile = profile
        context.insert(physiology)

        return [
            (squat, ExercisePlan(sets: 3, reps: 8, rpe: 8, manualWeight: nil)),
            (bench, ExercisePlan(sets: 3, reps: 10, rpe: 7, manualWeight: nil)),
            (highBar, ExercisePlan(sets: 3, reps: 8, rpe: 8, manualWeight: nil)),
            (curl, ExercisePlan(sets: 3, reps: 12, rpe: 8, manualWeight: 20)),
            (pushUp, ExercisePlan(sets: 3, reps: 15, rpe: 8, manualWeight: nil, load: .bodyweight)),
            (plank, ExercisePlan(
                sets: 3, reps: 0, rpe: 7, manualWeight: nil,
                target: .time, load: .bodyweight, durationSeconds: 45
            )),
            // Planned like the other accessories, so Today and the App Store screens show its sets.
            (raise, ExercisePlan(sets: 3, reps: 15, rpe: 8, manualWeight: 8))
        ]
    }

    private static func makeMetric(
        _ name: String, isMainLift: Bool, profile: AthleteProfile, context: ModelContext,
        target: SetTarget? = nil, load: SetLoad? = nil
    ) -> Exercise {
        let metric = Exercise()
        metric.name = name
        metric.kind = isMainLift ? .mainLift : .accessory
        if let target {
            metric.target = target
        }
        if let load {
            metric.load = load
        }
        metric.profile = profile
        context.insert(metric)
        return metric
    }

    private static func seedExercises(
        _ plans: [(Exercise, ExercisePlan)], into day: TrainingDay, context: ModelContext
    ) {
        for (sortOrder, (metric, plan)) in plans.enumerated() {
            let exercise = PlannedExercise()
            exercise.exercise = metric
            exercise.plannedSets = plan.sets
            exercise.plannedReps = plan.reps
            exercise.targetRPE = plan.rpe
            exercise.plannedWeightManual = plan.manualWeight
            exercise.plannedDurationManual = plan.durationSeconds
            exercise.sortOrder = sortOrder
            exercise.day = day
            context.insert(exercise)

            // Log-only extra: one open set row (like addExtra creates it mid-session).
            if plan.sets == 0 {
                let set = LoggedSet()
                set.setIndex = 0
                set.exercise = exercise
                context.insert(set)
                continue
            }

            guard day.status == .completed else { continue }
            for index in 0..<plan.sets {
                let set = LoggedSet()
                set.setIndex = index
                set.rpe = plan.rpe
                set.completedAt = day.date
                set.exercise = exercise
                if plan.load == .loaded {
                    set.reps = plan.reps
                    set.weight = plan.manualWeight ?? 100
                } else if plan.target == .time {
                    set.durationSeconds = plan.durationSeconds ?? 45
                } else {
                    set.reps = plan.reps
                }
                context.insert(set)
            }
        }
    }
}
// MARK: - Imported rides (issue #593)

extension DemoSeed {
    /// One outdoor ride as the demo draws it.
    private struct DemoActivity {
        var daysAgo: Int
        var name: String
        var minutes: Int
        /// The loop's mean radius; rides with the same radius take the same route.
        var radiusMeters: Double
        /// Scales the power of the whole ride.
        var effort: Double
        var sprintWatts: Int
        var balanceLeft: Double?
    }

    /// Three rides as if imported from a Strava archive, each with route, altitude, speed,
    /// power, heart rate and cadence: the same ~90 min loop two days ago (with left/right
    /// balance) and half a year ago (with the stronger climb, so "best since" shows), and a
    /// shorter loop five weeks ago. `-openImportedRide` opens the newest.
    static func seedImportedRides(today: Date, context: ModelContext) {
        let rides = [
            DemoActivity(
                daysAgo: 2, name: "Isar loop", minutes: 90, radiusMeters: 6_000, effort: 1.0,
                sprintWatts: 820, balanceLeft: 49.1
            ),
            DemoActivity(
                daysAgo: 37, name: "Short loop", minutes: 55, radiusMeters: 3_600, effort: 0.95,
                sprintWatts: 700, balanceLeft: nil
            ),
            DemoActivity(
                daysAgo: 182, name: "Isar loop", minutes: 92, radiusMeters: 6_000, effort: 1.06,
                sprintWatts: 760, balanceLeft: nil
            )
        ]
        var refreshes: [ActivityRefresh] = []
        for (index, ride) in rides.enumerated() {
            guard let day = Calendar.current.date(byAdding: .day, value: -ride.daysAgo, to: today) else { continue }
            let start = day.addingTimeInterval(9 * 3_600)
            let points = demoPoints(ride, start: start)
            guard let data = try? ActivitySeries(points: points, start: start).encoded() else { continue }
            let power = points.compactMap(\.power)
            let heartRate = points.compactMap(\.heartRate)
            let activity = ExternalActivity()
            activity.source = .stravaArchive
            activity.fileFormat = .fit
            activity.sport = .ride
            activity.name = ride.name
            activity.startDate = start
            activity.elapsedSeconds = Double(ride.minutes * 60)
            activity.movingSeconds = Double(ride.minutes * 60)
            activity.distanceMeters = points.last?.distance
            activity.ascentMeters = 110
            activity.averagePower = power.reduce(0, +) / max(power.count, 1)
            activity.maxPower = power.max()
            activity.averageHeartRate = heartRate.reduce(0, +) / max(heartRate.count, 1)
            activity.maxHeartRate = heartRate.max()
            activity.averageCadence = 86
            activity.calories = power.reduce(0, +) / 1_000
            activity.sourceFileName = "activities/demo-\(index).fit.gz"
            activity.externalID = "demo-\(index)"
            context.insert(activity)
            refreshes.append(ActivityRefresh(activityID: activity.id, seriesData: data))
        }
        // The series blob isn't public: `insert` stores it as a refresh, and saves.
        do {
            try ActivityImport.insert([], refreshing: refreshes, into: context)
        } catch {
            assertionFailure("Demo rides not saved: \(error)")
        }
    }

    /// Where on the loop a rider is: the climb of 110 m (slow, hard), its descent (fast,
    /// easy) or the flat.
    private struct LoopSection {
        var pace: Double
        var altitude: Double
        var watts: Double

        init(angle: Double) {
            switch angle {
            case 1.0..<1.8: (pace, altitude, watts) = (0.55, 515 + 110 * (angle - 1.0) / 0.8, 285)
            case 1.8..<2.4: (pace, altitude, watts) = (1.35, 625 - 110 * (angle - 1.8) / 0.6, 60)
            default: (pace, altitude, watts) = (1.0, 515 + 6 * sin(5 * angle), 175)
            }
        }
    }

    /// A wobbly loop around Munich's center.
    private struct DemoLoop {
        static let latitude = 48.137
        static let longitude = 11.575
        let radius: Double

        func offset(_ angle: Double) -> (east: Double, north: Double) {
            let radius = radius * (1 + 0.12 * sin(3 * angle))
            return (radius * cos(angle), radius * sin(angle))
        }

        func coordinate(_ angle: Double) -> (latitude: Double, longitude: Double) {
            let place = offset(angle)
            let metersPerLatitude = 111_320.0
            let metersPerLongitude = metersPerLatitude * cos(Self.latitude * .pi / 180)
            return (Self.latitude + place.north / metersPerLatitude, Self.longitude + place.east / metersPerLongitude)
        }

        var length: Double {
            let steps = 2_000
            return (1...steps).reduce(0.0) { total, step in
                let before = offset(2 * .pi * Double(step - 1) / Double(steps))
                let after = offset(2 * .pi * Double(step) / Double(steps))
                return total + hypot(after.east - before.east, after.north - before.north)
            }
        }
    }

    /// One point per second around the loop, with a one-minute effort and a sprint.
    private static func demoPoints(_ ride: DemoActivity, start: Date) -> [ActivityPoint] {
        let loop = DemoLoop(radius: ride.radiusMeters)
        let loopLength = loop.length
        // The ride ends just before its start, so both markers show.
        let length = loopLength * 0.985
        let seconds = ride.minutes * 60
        // First pass: the pace per second; then scaled so the ride covers the loop.
        var paces: [Double] = []
        var covered = 0.0
        for second in 0..<seconds {
            let angle = 2 * .pi * min(covered / length, 1)
            let pace = LoopSection(angle: angle).pace * (1 + 0.05 * sin(Double(second) / 37))
            paces.append(pace)
            covered += pace * length / Double(seconds)
        }
        let scale = length / covered
        var points: [ActivityPoint] = []
        var distance = 0.0
        var heartRate = 95.0
        for second in 0..<seconds {
            let speed = paces[second] * scale * length / Double(seconds)
            distance += speed
            let angle = 2 * .pi * min(distance / loopLength, 1)
            let part = LoopSection(angle: angle)
            let watts = demoWatts(ride, part: part, second: second, of: seconds)
            heartRate += (min(95 + 0.3 * watts, 186) - heartRate) / 25
            let time = Double(second)
            let place = loop.coordinate(angle)
            points.append(ActivityPoint(
                time: start.addingTimeInterval(time),
                latitude: place.latitude, longitude: place.longitude,
                altitude: part.altitude, distance: distance, speed: speed,
                heartRate: Int(heartRate.rounded()),
                cadence: Int((part.pace < 1 ? 74 : 89 + 3 * sin(time / 50)).rounded()),
                power: Int(max(watts, 0).rounded()),
                balanceLeft: ride.balanceLeft.map { $0 + 1.2 * sin(time / 300) - (part.pace < 1 ? 0.8 : 0) }
            ))
        }
        return points
    }

    private static func demoWatts(_ ride: DemoActivity, part: LoopSection, second: Int, of seconds: Int) -> Double {
        let time = Double(second)
        let oneMinute = Double(seconds) * 0.3
        let sprint = Double(seconds) * 0.8
        if time >= sprint, time < sprint + 10 { return Double(ride.sprintWatts) - 25 * (time - sprint) }
        if time >= oneMinute, time < oneMinute + 60 { return 430 * ride.effort }
        if part.watts < 100 { return 60 + 20 * sin(time * 0.2) }
        return part.watts * ride.effort + 18 * sin(time * 0.9) + 12 * sin(time * 0.31)
    }
}
#endif
