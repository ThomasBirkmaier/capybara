import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #320: `StrengthSnapshot.oneRepMaxes`/`.oneRMSources`, `TrainingBlock.plannedOneRepMaxes`
/// and `PlannedExercise.setPlanOverrides` used to re-run a fresh `JSONDecoder().decode` of the
/// whole blob on *every* read. These are the regression guards: each accessor's `DecodeCache`
/// decodes once per distinct backing blob no matter how many times it's read, a write through the
/// typed setter is visible on the very next read, and an external change to the backing `Data`
/// (bypassing the setter entirely — a fresh fetch, an undo, a store merge) is also picked up.
@Suite("DecodeCache")
@MainActor
struct DecodeCacheTests {

    // MARK: - The generic box itself

    @Test("Cache miss on a new key decodes and stores; a matching key returns the memo untouched")
    func sr_1b8c5edc_ak_rg88_genericBoxHitAndMiss() {
        let cache = DecodeCache<[Int]>()
        #expect(cache.key == nil)
        #expect(cache.value == nil)
        #expect(cache.decodeCount == 0)

        cache.key = Data([1])
        cache.value = [1, 2, 3]
        cache.decodeCount += 1
        #expect(cache.decodeCount == 1)

        // A second "read" that recognizes the same key never touches decodeCount itself — that's
        // the caller's job (the model accessors below), this just proves the box holds state.
        #expect(cache.key == Data([1]))
        #expect(cache.value == [1, 2, 3])
    }

    // MARK: - StrengthSnapshot.oneRepMaxes

    @Test("StrengthSnapshot.oneRepMaxes decodes once across repeated reads on the same instance")
    func sr_1b8c5edc_ak_vc72_oneRepMaxesDecodesOnce() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"; context.insert(profile)
        let squat = Exercise(); squat.name = "Squat"; squat.profile = profile; context.insert(squat)

        let snapshot = StrengthSnapshot()
        snapshot.profile = profile
        snapshot.oneRepMaxes = [squat.id: 150]
        context.insert(snapshot)
        try context.save()

        #expect(snapshot.oneRepMaxesCache.decodeCount == 0) // the setter itself never decodes

        for _ in 0..<10 {
            #expect(snapshot.oneRepMaxes[squat.id] == 150)
        }
        #expect(snapshot.oneRepMaxesCache.decodeCount == 1)
    }

    @Test("StrengthSnapshot.oneRepMaxes: a write through the setter is visible on the next read")
    func sr_1b8c5edc_ak_vc72_oneRepMaxesSetterWriteVisible() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"; context.insert(profile)
        let squat = Exercise(); squat.name = "Squat"; squat.profile = profile; context.insert(squat)
        let bench = Exercise(); bench.name = "Bench"; bench.profile = profile; context.insert(bench)

        let snapshot = StrengthSnapshot()
        snapshot.profile = profile
        snapshot.oneRepMaxes = [squat.id: 150]
        context.insert(snapshot)
        try context.save()

        _ = snapshot.oneRepMaxes // warm the cache
        let countAfterWarm = snapshot.oneRepMaxesCache.decodeCount

        snapshot.oneRepMaxes = [squat.id: 150, bench.id: 90]
        #expect(snapshot.oneRepMaxes[bench.id] == 90)
        #expect(snapshot.oneRepMaxes[squat.id] == 150)
        #expect(snapshot.oneRepMaxesCache.decodeCount == countAfterWarm + 1)
    }

    @Test("StrengthSnapshot.oneRepMaxes: an external change to the backing Data is visible next read")
    func sr_1b8c5edc_ak_vc72_oneRepMaxesExternalDataChangeVisible() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"; context.insert(profile)
        let squat = Exercise(); squat.name = "Squat"; squat.profile = profile; context.insert(squat)

        let snapshot = StrengthSnapshot()
        snapshot.profile = profile
        snapshot.oneRepMaxes = [squat.id: 150]
        context.insert(snapshot)
        try context.save()

        #expect(snapshot.oneRepMaxes[squat.id] == 150) // warms the cache

        // Bypass the typed setter entirely and poke the backing Data directly — simulating a
        // fresh SwiftData fetch materializing a changed value, an undo, or a store merge.
        let replacement = try JSONEncoder().encode([squat.id: 999.0])
        snapshot.oneRepMaxesData = replacement

        #expect(snapshot.oneRepMaxes[squat.id] == 999)
    }

    @Test("StrengthSnapshot.oneRepMaxes: nil and empty-dict blobs both read as empty")
    func sr_1b8c5edc_ak_vc72_oneRepMaxesNilAndEmptyBothReadEmpty() throws {
        let snapshot = StrengthSnapshot()
        #expect(snapshot.oneRepMaxes.isEmpty)
        #expect(snapshot.oneRepMaxesData == nil)
        #expect(snapshot.oneRepMaxesCache.decodeCount == 0) // nil short-circuits, no JSONDecoder call

        snapshot.oneRepMaxes = [:] // setter's isEmpty-branch collapses back to nil
        #expect(snapshot.oneRepMaxesData == nil)
        #expect(snapshot.oneRepMaxes.isEmpty)
    }

    // MARK: - StrengthSnapshot.oneRMSources

    @Test("StrengthSnapshot.oneRMSources decodes once across repeated reads on the same instance")
    func sr_1b8c5edc_ak_vc72_oneRMSourcesDecodesOnce() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"; context.insert(profile)
        let squat = Exercise(); squat.name = "Squat"; squat.profile = profile; context.insert(squat)

        let snapshot = StrengthSnapshot()
        snapshot.profile = profile
        snapshot.oneRMSources = [squat.id: .projected]
        context.insert(snapshot)
        try context.save()

        #expect(snapshot.oneRMSourcesCache.decodeCount == 0) // the setter itself never decodes
        for _ in 0..<10 {
            #expect(snapshot.oneRMSources[squat.id] == .projected)
        }
        #expect(snapshot.oneRMSourcesCache.decodeCount == 1)
    }

    @Test("StrengthSnapshot.oneRMSources: a write through the setter is visible on the next read")
    func sr_1b8c5edc_ak_vc72_oneRMSourcesSetterWriteVisible() throws {
        let snapshot = StrengthSnapshot()
        let squat = UUID()
        snapshot.oneRMSources = [squat: .entered]
        #expect(snapshot.oneRMSources[squat] == .entered)

        snapshot.oneRMSources = [squat: .projected]
        #expect(snapshot.oneRMSources[squat] == .projected)
    }

    @Test("StrengthSnapshot.oneRMSources: an external change to the backing Data is visible next read")
    func sr_1b8c5edc_ak_vc72_oneRMSourcesExternalDataChangeVisible() throws {
        let snapshot = StrengthSnapshot()
        let squat = UUID()
        snapshot.oneRMSources = [squat: .entered]
        #expect(snapshot.oneRMSources[squat] == .entered)

        snapshot.oneRMSourcesData = try JSONEncoder().encode([squat: OneRMSource.projected])
        #expect(snapshot.oneRMSources[squat] == .projected)
    }

    // MARK: - TrainingBlock.plannedOneRepMaxes

    @Test("TrainingBlock.plannedOneRepMaxes decodes once across repeated reads on the same instance")
    func sr_1b8c5edc_ak_vc72_plannedOneRepMaxesDecodesOnce() throws {
        let block = TrainingBlock()
        let squat = UUID()
        block.plannedOneRepMaxes = [squat: 120]

        #expect(block.plannedOneRepMaxesCache.decodeCount == 0) // the setter itself never decodes
        for _ in 0..<10 {
            #expect(block.plannedOneRepMaxes[squat] == 120)
        }
        #expect(block.plannedOneRepMaxesCache.decodeCount == 1)
    }

    @Test("TrainingBlock.plannedOneRepMaxes: a write through the setter is visible on the next read")
    func sr_1b8c5edc_ak_vc72_plannedOneRepMaxesSetterWriteVisible() throws {
        let block = TrainingBlock()
        let squat = UUID()
        block.plannedOneRepMaxes = [squat: 120]
        #expect(block.plannedOneRepMaxes[squat] == 120)

        block.plannedOneRepMaxes = [squat: 130]
        #expect(block.plannedOneRepMaxes[squat] == 130)
    }

    @Test("TrainingBlock.plannedOneRepMaxes: an external change to the backing Data is visible next read")
    func sr_1b8c5edc_ak_vc72_plannedOneRepMaxesExternalDataChangeVisible() throws {
        let block = TrainingBlock()
        let squat = UUID()
        block.plannedOneRepMaxes = [squat: 120]
        #expect(block.plannedOneRepMaxes[squat] == 120)

        block.plannedOneRepMaxesData = try JSONEncoder().encode([squat: 140.0])
        #expect(block.plannedOneRepMaxes[squat] == 140)
    }

    @Test("TrainingBlock.plannedOneRepMaxes: nil and empty-dict blobs both read as empty")
    func sr_1b8c5edc_ak_vc72_plannedOneRepMaxesNilAndEmptyBothReadEmpty() {
        let block = TrainingBlock()
        #expect(block.plannedOneRepMaxes.isEmpty)
        #expect(block.plannedOneRepMaxesData == nil)
        #expect(block.plannedOneRepMaxesCache.decodeCount == 0)

        block.plannedOneRepMaxes = [:]
        #expect(block.plannedOneRepMaxesData == nil)
        #expect(block.plannedOneRepMaxes.isEmpty)
    }

    // MARK: - PlannedExercise.setPlanOverrides

    @Test("PlannedExercise.setPlanOverrides decodes once across repeated reads on the same instance")
    func sr_1b8c5edc_ak_hgwq_setPlanOverridesDecodesOnce() throws {
        let planned = PlannedExercise()
        let plans = [
            SetPlan(reps: 5, rpe: 8, weight: 100),
            SetPlan(reps: 3, rpe: 9, weight: 110)
        ]
        planned.setPlanOverrides = plans

        #expect(planned.setPlanOverridesCache.decodeCount == 0) // the setter itself never decodes
        for _ in 0..<10 {
            #expect(planned.setPlanOverrides == plans)
        }
        #expect(planned.setPlanOverridesCache.decodeCount == 1)
    }

    @Test("PlannedExercise.setPlanOverrides: a write through the setter is visible on the next read")
    func sr_1b8c5edc_ak_hgwq_setPlanOverridesSetterWriteVisible() throws {
        let planned = PlannedExercise()
        planned.setPlanOverrides = [SetPlan(reps: 5, rpe: 8)]
        #expect(planned.setPlanOverrides == [SetPlan(reps: 5, rpe: 8)])

        planned.setPlanOverrides = [SetPlan(reps: 3, rpe: 9), SetPlan(reps: 3, rpe: 9)]
        #expect(planned.setPlanOverrides == [SetPlan(reps: 3, rpe: 9), SetPlan(reps: 3, rpe: 9)])
    }

    @Test("PlannedExercise.setPlanOverrides: an external change to the backing Data is visible next read")
    func sr_1b8c5edc_ak_hgwq_setPlanOverridesExternalDataChangeVisible() throws {
        let planned = PlannedExercise()
        planned.setPlanOverrides = [SetPlan(reps: 5, rpe: 8)]
        #expect(planned.setPlanOverrides == [SetPlan(reps: 5, rpe: 8)])

        planned.setPlansData = try JSONEncoder().encode([SetPlan(reps: 8, rpe: 7)])
        #expect(planned.setPlanOverrides == [SetPlan(reps: 8, rpe: 7)])
    }

    @Test("PlannedExercise.setPlanOverrides: nil and empty-array blobs both read as empty")
    func sr_1b8c5edc_ak_hgwq_setPlanOverridesNilAndEmptyBothReadEmpty() {
        let planned = PlannedExercise()
        #expect(planned.setPlanOverrides.isEmpty)
        #expect(planned.setPlansData == nil)
        #expect(planned.setPlanOverridesCache.decodeCount == 0)

        planned.setPlanOverrides = []
        #expect(planned.setPlansData == nil)
        #expect(planned.setPlanOverrides.isEmpty)
    }

    // MARK: - Ride and profile accessors (performance review N1)

    @Test("AthleteProfile.powerProfile decodes once and follows a new blob")
    func sr_1b8c5edc_ak_hgwq_powerProfileDecodesOnce() throws {
        let profile = AthleteProfile()
        var power = PowerProfile()
        power.thresholdWatts = 250
        profile.powerProfile = power

        for _ in 0..<10 {
            #expect(profile.powerProfile?.thresholdWatts == 250)
        }
        #expect(profile.powerProfileCache.decodeCount == 1)

        power.thresholdWatts = 260
        profile.powerProfileData = try JSONEncoder().encode(power)
        #expect(profile.powerProfile?.thresholdWatts == 260)

        profile.powerProfile = nil
        #expect(profile.powerProfile == nil)
    }

    @Test("AthleteProfile.powerProfileHistory decodes a stored history once")
    func sr_1b8c5edc_ak_hgwq_powerProfileHistoryDecodesOnce() {
        let profile = AthleteProfile()
        var power = PowerProfile()
        power.thresholdWatts = 250
        profile.savePowerProfile(power)
        let history = profile.powerProfileHistory

        for _ in 0..<10 {
            #expect(profile.powerProfileHistory == history)
        }
        #expect(profile.powerProfileHistoryCache.decodeCount == 1)
    }

    @Test("TrainingDay.rideFormChanges decodes once and reads empty without a blob")
    func sr_1b8c5edc_ak_hgwq_rideFormChangesDecodesOnce() {
        let day = TrainingDay()
        #expect(day.rideFormChanges.isEmpty)
        #expect(day.rideFormChangesCache.decodeCount == 0)

        let changes = [RideFormChange(segment: 1, second: 30, percent: -5)]
        day.rideFormChanges = changes
        for _ in 0..<10 {
            #expect(day.rideFormChanges == changes)
        }
        #expect(day.rideFormChangesCache.decodeCount == 1)

        day.rideFormChanges = []
        #expect(day.rideFormChanges.isEmpty)
    }

    @Test("Exercise.muscleSharesBySlug decodes once and follows a write")
    func sr_1b8c5edc_ak_hgwq_muscleSharesDecodesOnce() {
        let exercise = Exercise()
        exercise.muscleSharesBySlug = ["chest": 0.6, "triceps": 0.4]
        for _ in 0..<10 {
            #expect(exercise.muscleSharesBySlug["chest"] == 0.6)
        }
        #expect(exercise.muscleSharesCache.decodeCount == 1)

        exercise.muscleSharesBySlug = ["chest": 1]
        #expect(exercise.muscleSharesBySlug == ["chest": 1])
    }

    @Test("TrainingDay.rideSamples decodes once and follows a write (performance review M6)")
    func sr_1b8c5edc_ak_hgwq_rideSamplesDecodesOnce() {
        let day = TrainingDay()
        #expect(day.rideSamples == nil)
        #expect(day.rideSamplesCache.decodeCount == 0)

        var samples = RideSamples()
        for second in 0..<60 {
            samples.record(
                second: second, power: RideLiveReadings.Value(value: 200, source: .pedals),
                cadence: nil, heartRate: nil
            )
        }
        day.rideSamples = samples
        for _ in 0..<10 {
            #expect(day.rideSamples?.count == samples.count)
        }
        #expect(day.rideSamplesCache.decodeCount == 1)

        day.rideSamples = nil
        #expect(day.rideSamples == nil)
    }
}
