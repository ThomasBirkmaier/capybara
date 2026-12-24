import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `StrengthFitBuilder` (issue #445): a finished strength day → the `FitWorkout` Strava imports.
/// Window, set order and rest, the per-load weight rules, skipped work, swaps and the fallbacks
/// for older days and user-created exercises.
@Suite("StrengthFitBuilder")
@MainActor
struct StrengthFitBuilderTests {

    /// 2026-11-22 10:00:00 UTC.
    private let start = Date(timeIntervalSince1970: 1_795_341_600)

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let day: TrainingDay
    }

    private func makeFixture() throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let block = TrainingBlock(); context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; context.insert(cycle)
        let day = TrainingDay()
        day.cycle = cycle
        day.date = start
        day.status = .completed
        day.startedAt = start
        day.durationSeconds = 1_500
        context.insert(day)
        return Fixture(container: container, context: context, day: day)
    }

    @discardableResult
    private func addExercise(
        _ fixture: Fixture, slug: String?, load: SetLoad = .loaded, target: SetTarget = .reps,
        sortOrder: Int
    ) -> PlannedExercise {
        let exercise = Exercise()
        exercise.name = slug ?? "My Exercise"
        exercise.catalogKey = slug.map { ExerciseCatalog.importKey(for: $0) }
        exercise.load = load
        exercise.target = target
        fixture.context.insert(exercise)
        let planned = PlannedExercise()
        planned.exercise = exercise
        planned.sortOrder = sortOrder
        planned.day = fixture.day
        fixture.day.exercises.append(planned)
        fixture.context.insert(planned)
        return planned
    }

    @discardableResult
    private func logSet(
        _ fixture: Fixture, _ planned: PlannedExercise, index: Int, reps: Int = 0, weight: Double = 0,
        duration: Double? = nil, at offset: TimeInterval?
    ) -> LoggedSet {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = reps
        set.weight = weight
        set.durationSeconds = duration
        set.completedAt = offset.map { start.addingTimeInterval($0) }
        set.exercise = planned
        planned.loggedSets.append(set)
        fixture.context.insert(set)
        return set
    }

    private func activeSets(_ workout: FitWorkout) -> [FitWorkout.WorkoutSet] {
        workout.sets.filter { $0.kind == .active }
    }

    // MARK: - Availability

    @Test("Only a completed day becomes a workout")
    func sr_94d4b415_ak_pbcs_onlyCompletedDays() throws {
        let fixture = try makeFixture()
        let squat = addExercise(fixture, slug: "squat", sortOrder: 0)
        logSet(fixture, squat, index: 0, reps: 5, weight: 100, at: 300)
        fixture.day.status = .planned
        #expect(StrengthFitBuilder.workout(for: fixture.day) == nil)
        fixture.day.status = .skipped
        #expect(StrengthFitBuilder.workout(for: fixture.day) == nil)
        fixture.day.status = .completed
        #expect(StrengthFitBuilder.workout(for: fixture.day) != nil)
    }

    @Test("A day whose start can't be resolved yields no workout")
    func sr_94d4b415_ak_pbcs_unresolvableStart() throws {
        let fixture = try makeFixture()
        fixture.day.startedAt = nil
        fixture.day.durationSeconds = nil
        #expect(StrengthFitBuilder.workout(for: fixture.day) == nil)
    }

    // MARK: - Window

    @Test("Start is startedAt, end the last logged set, moving time the day's duration")
    func sr_94d4b415_ak_hrzc_window() throws {
        let fixture = try makeFixture()
        let squat = addExercise(fixture, slug: "squat", sortOrder: 0)
        logSet(fixture, squat, index: 0, reps: 5, weight: 100, at: 300)
        logSet(fixture, squat, index: 1, reps: 5, weight: 100, at: 1_700)
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))
        #expect(workout.activity == .strengthTraining)
        #expect(workout.start == start)
        #expect(workout.end == start.addingTimeInterval(1_700))
        #expect(workout.timerSeconds == 1_500)
    }

    @Test("Moving time never exceeds the elapsed window")
    func sr_94d4b415_ak_hrzc_timerClampedToElapsed() throws {
        let fixture = try makeFixture()
        fixture.day.durationSeconds = 5_000
        let squat = addExercise(fixture, slug: "squat", sortOrder: 0)
        logSet(fixture, squat, index: 0, reps: 5, weight: 100, at: 600)
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))
        #expect(workout.timerSeconds == 600)
    }

    @Test("An older day without startedAt starts at last set minus duration, or earlier at its first set")
    func sr_94d4b415_ak_hrzc_fallbackStart() throws {
        let fixture = try makeFixture()
        fixture.day.startedAt = nil
        fixture.day.durationSeconds = 600
        let squat = addExercise(fixture, slug: "squat", sortOrder: 0)
        logSet(fixture, squat, index: 0, reps: 5, weight: 100, at: 300)
        logSet(fixture, squat, index: 1, reps: 5, weight: 100, at: 1_000)
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))
        // Fallback start = 1000 − 600 = 400, but the first set was checked off at 300 and
        // worked for 15 s, so the workout starts at 285.
        #expect(workout.start == start.addingTimeInterval(285))
        #expect(workout.end == start.addingTimeInterval(1_000))
    }

    // MARK: - Sets

    @Test("Sets follow check-off order with rest sets in between; reps × 3 s is the working time")
    func sr_bd4fafa3_ak_d4cx_setOrderAndRest() throws {
        let fixture = try makeFixture()
        let squat = addExercise(fixture, slug: "squat", sortOrder: 0)
        let bench = addExercise(fixture, slug: "bench", sortOrder: 1)
        logSet(fixture, squat, index: 0, reps: 5, weight: 100, at: 300)
        logSet(fixture, bench, index: 0, reps: 8, weight: 80, at: 480)   // superset-style interleave
        logSet(fixture, squat, index: 1, reps: 5, weight: 100, at: 600)
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))

        #expect(workout.sets.map(\.kind) == [.active, .rest, .active, .rest, .active])
        #expect(workout.sets.map(\.category) == [.squat, nil, .benchPress, nil, .squat])
        #expect(workout.sets[0].start == start.addingTimeInterval(285))
        #expect(workout.sets[0].durationSeconds == 15)
        #expect(workout.sets[1].start == start.addingTimeInterval(300))
        #expect(workout.sets[1].durationSeconds == 156)                  // until 480 − 24
        #expect(workout.sets[2].start == start.addingTimeInterval(456))
        #expect(workout.sets[2].durationSeconds == 24)
    }

    @Test("A set's estimated working time never reaches back past the previous set")
    func sr_bd4fafa3_ak_d4cx_workingTimeClampedToGap() throws {
        let fixture = try makeFixture()
        let squat = addExercise(fixture, slug: "squat", sortOrder: 0)
        logSet(fixture, squat, index: 0, reps: 5, weight: 100, at: 300)
        logSet(fixture, squat, index: 1, reps: 20, weight: 60, at: 310)   // 60 s estimate, 10 s gap
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))
        #expect(workout.sets.map(\.kind) == [.active, .active])
        #expect(workout.sets[1].start == start.addingTimeInterval(300))
        #expect(workout.sets[1].durationSeconds == 10)
    }

    @Test("Weight: kg when loaded, the added weight for bodyweight + weight, none for bodyweight or +0")
    func sr_bd4fafa3_ak_px90_weightRules() throws {
        let fixture = try makeFixture()
        let squat = addExercise(fixture, slug: "squat", sortOrder: 0)
        let pullUp = addExercise(fixture, slug: "pull-up", load: .bodyweightPlus, sortOrder: 1)
        let pushUp = addExercise(fixture, slug: "push-up", load: .bodyweight, sortOrder: 2)
        logSet(fixture, squat, index: 0, reps: 5, weight: 102.5, at: 300)
        logSet(fixture, pullUp, index: 0, reps: 8, weight: 10, at: 500)
        logSet(fixture, pullUp, index: 1, reps: 8, weight: 0, at: 700)
        logSet(fixture, pushUp, index: 0, reps: 15, weight: 20, at: 900)
        let sets = activeSets(try #require(StrengthFitBuilder.workout(for: fixture.day)))
        #expect(sets.map(\.weightKg) == [102.5, 10, nil, nil])
        #expect(sets.map(\.repetitions) == [5, 8, 8, 15])
        #expect(sets.map(\.category) == [.squat, .pullUp, .pullUp, .pushUp])
    }

    @Test("A held set has no reps even when a count was logged with it")
    func sr_bd4fafa3_ak_px90_heldSetIgnoresReps() throws {
        let fixture = try makeFixture()
        let plank = addExercise(fixture, slug: "plank", load: .bodyweight, target: .time, sortOrder: 0)
        logSet(fixture, plank, index: 0, reps: 3, duration: 60, at: 300)
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))
        let set = try #require(activeSets(workout).first)
        #expect(set.repetitions == nil)
        #expect(set.durationSeconds == 60)
    }

    @Test("A held set carries its duration and no reps")
    func sr_bd4fafa3_ak_px90_heldSet() throws {
        let fixture = try makeFixture()
        let plank = addExercise(fixture, slug: "plank", load: .bodyweight, target: .time, sortOrder: 0)
        logSet(fixture, plank, index: 0, duration: 60, at: 300)
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))
        let set = try #require(activeSets(workout).first)
        #expect(set.repetitions == nil)
        #expect(set.durationSeconds == 60)
        #expect(set.start == start.addingTimeInterval(240))
        #expect(set.category == .plank)
    }

    @Test("Skipped and unlogged sets are left out, done sets of a skipped exercise are written")
    func sr_bd4fafa3_ak_xxym_skippedWorkIsLeftOut() throws {
        let fixture = try makeFixture()
        let squat = addExercise(fixture, slug: "squat", sortOrder: 0)
        let bench = addExercise(fixture, slug: "bench", sortOrder: 1)
        logSet(fixture, squat, index: 0, reps: 5, weight: 100, at: 300)
        logSet(fixture, squat, index: 1, reps: 5, weight: 0, at: 400)     // skipped: no weight
        logSet(fixture, squat, index: 2, reps: 5, weight: 100, at: nil)   // never checked off
        logSet(fixture, bench, index: 0, reps: 5, weight: 80, at: 500)    // done, then skipped
        logSet(fixture, bench, index: 1, reps: 5, weight: 0, at: 600)
        bench.status = .skipped
        let sets = activeSets(try #require(StrengthFitBuilder.workout(for: fixture.day)))
        #expect(sets.map(\.category) == [.squat, .benchPress])
        #expect(sets.map(\.weightKg) == [100, 80])
    }

    @Test("A swapped exercise exports as the exercise actually trained")
    func sr_bd4fafa3_ak_xxym_swappedExercise() throws {
        let fixture = try makeFixture()
        let planned = addExercise(fixture, slug: "squat", sortOrder: 0)
        let swapped = Exercise()
        swapped.catalogKey = ExerciseCatalog.importKey(for: "leg-press")
        fixture.context.insert(swapped)
        planned.loggedExercise = swapped
        logSet(fixture, planned, index: 0, reps: 10, weight: 200, at: 300)
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))
        let set = try #require(activeSets(workout).first)
        #expect(set.category == FitExerciseMapping.category(forCatalogKey: swapped.catalogKey))
        #expect(set.weightKg == 200)
    }

    @Test("A user-created exercise exports as unknown but keeps reps and weight")
    func sr_bd4fafa3_ak_jzt3_userExercise() throws {
        let fixture = try makeFixture()
        let custom = addExercise(fixture, slug: nil, sortOrder: 0)
        logSet(fixture, custom, index: 0, reps: 12, weight: 30, at: 300)
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))
        let set = try #require(activeSets(workout).first)
        #expect(set.category == .unknown)
        #expect(set.repetitions == 12)
        #expect(set.weightKg == 30)
    }

    @Test("A completed day without performed sets still exports its time window")
    func sr_94d4b415_ak_hrzc_dayWithoutSets() throws {
        let fixture = try makeFixture()
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))
        #expect(workout.sets.isEmpty)
        #expect(workout.end == start.addingTimeInterval(1_500))
    }

    @Test("The built workout encodes to a valid FIT file with one set message per set")
    func sr_bd4fafa3_ak_d4cx_encodesEndToEnd() throws {
        let fixture = try makeFixture()
        let squat = addExercise(fixture, slug: "squat", sortOrder: 0)
        logSet(fixture, squat, index: 0, reps: 5, weight: 100, at: 300)
        logSet(fixture, squat, index: 1, reps: 5, weight: 100, at: 500)
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))
        let file = try FitTestDecoder.decode(FitEncoder.encode(workout, timeZone: .gmt))
        #expect(file.messages(225).count == workout.sets.count)
    }

    // MARK: - File name

    @Test("The file name carries the session's start date in the given calendar's time zone")
    func sr_94d4b415_ak_tnc5_fileName() throws {
        let fixture = try makeFixture()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Pacific/Honolulu"))
        fixture.day.date = start.addingTimeInterval(-3 * 86_400)        // planned three days earlier
        fixture.day.startedAt = Date(timeIntervalSince1970: 1_795_312_800)   // 2026-11-22 02:00 UTC
        #expect(StrengthFitBuilder.fileName(for: fixture.day, calendar: calendar)
                == "capybara-strength-2026-11-21.fit")
    }

    @Test("Without a resolvable start the file name falls back to the planned date")
    func sr_94d4b415_ak_tnc5_fileNameFallback() throws {
        let fixture = try makeFixture()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        fixture.day.startedAt = nil
        fixture.day.durationSeconds = nil
        #expect(StrengthFitBuilder.fileName(for: fixture.day, calendar: calendar)
                == "capybara-strength-2026-11-22.fit")
    }

    @Test("A skipped set doesn't stretch the workout's end, a done set of a skipped exercise does")
    func sr_94d4b415_ak_hrzc_skippedExerciseDoesNotExtendEnd() throws {
        let fixture = try makeFixture()
        let squat = addExercise(fixture, slug: "squat", sortOrder: 0)
        let bench = addExercise(fixture, slug: "bench", sortOrder: 1)
        logSet(fixture, squat, index: 0, reps: 5, weight: 100, at: 300)
        logSet(fixture, bench, index: 0, reps: 5, weight: 80, at: 900)
        logSet(fixture, bench, index: 1, reps: 5, weight: 0, at: 1_500)   // skipped set
        bench.status = .skipped
        let workout = try #require(StrengthFitBuilder.workout(for: fixture.day))
        #expect(workout.end == start.addingTimeInterval(900))
    }

    @Test("A completed day with nothing logged and no duration can't be exported")
    func sr_94d4b415_ak_pbcs_emptyWindow() throws {
        let fixture = try makeFixture()
        fixture.day.durationSeconds = nil
        #expect(StrengthFitBuilder.workout(for: fixture.day) == nil)
    }
}
