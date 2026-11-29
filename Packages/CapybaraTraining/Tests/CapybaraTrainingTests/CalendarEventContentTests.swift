import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `CalendarEventContent`: the title + notes text issue #392's calendar export builds its
/// `EKEvent` from.
@Suite("CalendarEventContent")
@MainActor
struct CalendarEventContentTests {

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Lifter"
        container.mainContext.insert(profile)
        return Store(container: container, profile: profile)
    }

    private func makeExercise(
        _ name: String, store: Store, kind: ExerciseKind = .accessory,
        target: SetTarget = .reps, loaded: SetLoad = .loaded
    ) -> Exercise {
        let metric = Exercise()
        metric.name = name
        metric.kind = kind
        metric.target = target
        metric.load = loaded
        metric.profile = store.profile
        store.context.insert(metric)
        return metric
    }

    private func makeDay(
        _ store: Store, blockName: String = "Push Block", date: Date = Date(),
        status: TrainingDayStatus = .completed
    ) -> TrainingDay {
        let block = TrainingBlock(); block.profile = store.profile; block.name = blockName
        store.context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block
        store.context.insert(cycle)
        let day = TrainingDay(); day.date = date; day.cycle = cycle; day.status = status
        store.context.insert(day)
        return day
    }

    @discardableResult
    private func plan(_ metric: Exercise, day: TrainingDay, store: Store) -> PlannedExercise {
        let exercise = PlannedExercise()
        exercise.exercise = metric
        exercise.sortOrder = day.exercises.count
        exercise.day = day
        store.context.insert(exercise)
        return exercise
    }

    @discardableResult
    private func logSet(
        _ exercise: PlannedExercise, index: Int, reps: Int = 0, weight: Double = 0,
        rpe: Double? = nil, durationSeconds: Double? = nil, store: Store
    ) -> LoggedSet {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = reps
        set.weight = weight
        set.rpe = rpe
        set.durationSeconds = durationSeconds
        set.completedAt = Date()
        set.exercise = exercise
        store.context.insert(set)
        return set
    }

    private let locale = Locale(identifier: "en_US")

    private func dayLabel(_ day: TrainingDay) -> String {
        day.date.formatted(
            .dateTime.weekday(.abbreviated).day().month(.abbreviated).year().locale(locale)
        )
    }

    // MARK: - title

    @Test("title combines the block name with the day's date label")
    func sr_41049d55_ak_rn2k_titleCombinesBlockNameAndDayLabel() throws {
        let store = try makeStore()
        let day = makeDay(store, blockName: "Push Block")
        #expect(CalendarEventContent.title(for: day, locale: locale) == "Push Block · \(dayLabel(day))")
    }

    @Test("title falls back to 'Training' when the block has no name")
    func sr_41049d55_ak_rn2k_titleFallsBackToTrainingWhenBlockNameIsBlank() throws {
        let store = try makeStore()
        let day = makeDay(store, blockName: "")
        #expect(CalendarEventContent.title(for: day, locale: locale) == "Training · \(dayLabel(day))")
    }

    // MARK: - notes: empty day

    @Test("notes falls back to a placeholder line for a day with no exercises")
    func sr_7faf6692_ak_chgr_notesEmptyDayNoExercises() throws {
        let store = try makeStore()
        let day = makeDay(store)
        #expect(CalendarEventContent.notes(for: day, unit: .kg, locale: locale) == "No sets logged.")
    }

    @Test("notes falls back to the same placeholder when every set was skipped")
    func sr_7faf6692_ak_chgr_notesEmptyDayEverySetSkipped() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let metric = makeExercise("Bench Press", store: store, kind: .mainLift)
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, reps: 0, weight: 0, store: store) // isSkipped: weight <= 0
        #expect(CalendarEventContent.notes(for: day, unit: .kg, locale: locale) == "No sets logged.")
    }

    // MARK: - notes: reps/weight/RPE line shape

    @Test("a loaded reps set renders weight × reps with the RPE suffix")
    func sr_7faf6692_ak_m4vr_notesLoadedRepsSet() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let metric = makeExercise("Bench Press", store: store, kind: .mainLift)
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, reps: 5, weight: 100, rpe: 8, store: store)
        let notes = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        #expect(notes.contains("Bench Press"))
        #expect(notes.contains("Set 1: 100 kg × 5 @ RPE 8"))
    }

    @Test("a missing (nil) RPE omits the @ RPE suffix entirely, not a dash")
    func sr_7faf6692_ak_m4vr_notesMissingRPE() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let metric = makeExercise("Bench Press", store: store, kind: .mainLift)
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, reps: 5, weight: 100, rpe: nil, store: store)
        let notes = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        #expect(notes.contains("Set 1: 100 kg × 5"))
        #expect(!notes.contains("RPE"))
    }

    @Test("a bodyweight set carries no weight cell and contributes no tonnage")
    func sr_7faf6692_ak_m4vr_notesBodyweightSetNoTonnage() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let metric = makeExercise("Pull-up", store: store, kind: .accessory, loaded: .bodyweight)
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, reps: 10, rpe: 7, store: store)
        let notes = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        #expect(notes.contains("Set 1: 10 @ RPE 7"))
        #expect(!notes.contains("Tonnage"))
    }

    @Test("a .time-targeted set shows its hold duration instead of reps")
    func sr_7faf6692_ak_m4vr_notesTimeTargetedSet() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let metric = makeExercise(
            "Plank", store: store, kind: .accessory, target: .time, loaded: .bodyweight
        )
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, rpe: 6, durationSeconds: 90, store: store)
        let notes = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        #expect(notes.contains("Set 1: 1:30 @ RPE 6"))
    }

    @Test("a skipped set (unperformed) is excluded from its exercise's lines")
    func sr_7faf6692_ak_chgr_notesSkippedSetExcluded() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let metric = makeExercise("Bench Press", store: store, kind: .mainLift)
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, reps: 5, weight: 100, rpe: 8, store: store)
        logSet(exercise, index: 1, reps: 0, weight: 0, store: store) // skipped
        let notes = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        #expect(notes.contains("Set 1:"))
        #expect(!notes.contains("Set 2:"))
    }

    @Test("exercises with nothing performed are omitted from the notes entirely")
    func sr_7faf6692_ak_chgr_notesUnperformedExerciseOmitted() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let performed = makeExercise("Bench Press", store: store, kind: .mainLift)
        let performedSlot = plan(performed, day: day, store: store)
        logSet(performedSlot, index: 0, reps: 5, weight: 100, rpe: 8, store: store)
        let untouched = makeExercise("Overhead Press", store: store, kind: .accessory)
        plan(untouched, day: day, store: store)
        let notes = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        #expect(notes.contains("Bench Press"))
        #expect(!notes.contains("Overhead Press"))
    }

    // MARK: - notes: unit conversion

    @Test("weights convert to the requested unit at the display boundary")
    func sr_7faf6692_ak_m4vr_notesConvertsToRequestedUnit() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let metric = makeExercise("Bench Press", store: store, kind: .mainLift)
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, reps: 5, weight: 100, rpe: 8, store: store)
        let notesKg = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        let notesLb = CalendarEventContent.notes(for: day, unit: .lb, locale: locale)
        #expect(notesKg.contains("100 kg"))
        #expect(notesLb.contains("220.46 lb"))
    }

    // MARK: - notes: bottom line

    @Test("the bottom line reports tonnage, set count, duration, gap, first set, and average RPE")
    func sr_7faf6692_ak_ffgr_notesBottomLineReportsAllFigures() throws {
        let store = try makeStore()
        let day = makeDay(store)
        day.durationSeconds = 3_723 // 1h 2m 3s -> IOSFormat.stopwatch renders "1:02:03"
        day.averageSetGapSeconds = 105 // "01:45"
        day.timeToFirstSetSeconds = 42 // "00:42"
        let metric = makeExercise("Bench Press", store: store, kind: .mainLift)
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, reps: 5, weight: 100, rpe: 8, store: store)
        logSet(exercise, index: 1, reps: 5, weight: 100, rpe: 9, store: store)
        let notes = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        #expect(notes.contains("Tonnage: 1,000 kg"))
        #expect(notes.contains("Sets: 2"))
        #expect(notes.contains("Duration: 1:02:03"))
        #expect(notes.contains("Ø between sets: 01:45"))
        #expect(notes.contains("First set: 00:42"))
        #expect(notes.contains("Avg RPE: 8.5"))
    }

    @Test("a bodyweight-only day's bottom line omits the tonnage line")
    func sr_7faf6692_ak_ffgr_notesBottomLineOmitsTonnageForBodyweightOnlyDay() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let metric = makeExercise("Pull-up", store: store, kind: .accessory, loaded: .bodyweight)
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, reps: 10, rpe: 7, store: store)
        let notes = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        #expect(!notes.contains("Tonnage"))
        #expect(notes.contains("Sets: 1"))
    }

    @Test("a day with no rated sets omits the average-RPE line")
    func sr_7faf6692_ak_ffgr_notesBottomLineOmitsAverageRPEWhenNothingIsRated() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let metric = makeExercise("Bench Press", store: store, kind: .mainLift)
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, reps: 5, weight: 100, rpe: nil, store: store)
        let notes = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        #expect(!notes.contains("Avg RPE"))
    }

    // MARK: - bodyweight + weight (issue #430)

    @Test("a bodyweight + weight set with added weight reads '+10 kg × 8 @ RPE 8'")
    func sr_7faf6692_ak_m4vr_notesBodyweightPlusWithAddedWeight() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let metric = makeExercise("Pull-Up", store: store, loaded: .bodyweightPlus)
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, reps: 8, weight: 10, rpe: 8, store: store)
        let notes = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        #expect(notes.contains("Set 1: +10 kg × 8 @ RPE 8"))
        #expect(!notes.contains("Tonnage"))
    }

    @Test("a bodyweight + weight set with no added weight reads like bodyweight")
    func sr_7faf6692_ak_m4vr_notesBodyweightPlusWithoutAddedWeight() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let metric = makeExercise("Pull-Up", store: store, loaded: .bodyweightPlus)
        let exercise = plan(metric, day: day, store: store)
        logSet(exercise, index: 0, reps: 8, weight: 0, rpe: 8, store: store)
        let notes = CalendarEventContent.notes(for: day, unit: .kg, locale: locale)
        #expect(notes.contains("Set 1: 8 @ RPE 8"))
    }
}
