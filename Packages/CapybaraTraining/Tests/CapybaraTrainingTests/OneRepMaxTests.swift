import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Effective-1RM resolution: own snapshot value, variation via base × factor (single level),
/// and the main-lift treatment used by the progression path.
@Suite("OneRepMax")
@MainActor
struct OneRepMaxTests {

    private struct Fixture {
        let container: ModelContainer
        let lowBar: Exercise
        let highBar: Exercise
        let curl: Exercise
        let snapshot: StrengthSnapshot
        var all: [Exercise] { [lowBar, highBar, curl] }
    }

    private func makeFixture() throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"; context.insert(profile)

        let lowBar = Exercise(); lowBar.name = "Low-Bar Squat"
        lowBar.kind = .mainLift; lowBar.profile = profile; context.insert(lowBar)
        let highBar = Exercise(); highBar.name = "High-Bar Squat"
        highBar.oneRMBaseExerciseId = lowBar.id; highBar.oneRMFactor = 0.9
        highBar.profile = profile; context.insert(highBar)
        let curl = Exercise(); curl.name = "Curl"
        curl.profile = profile; context.insert(curl)

        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [lowBar.id: 100]
        snapshot.profile = profile; context.insert(snapshot)
        try context.save()
        return Fixture(
            container: container, lowBar: lowBar, highBar: highBar, curl: curl,
            snapshot: snapshot
        )
    }

    @Test("Main lift resolves its own snapshot value")
    func sr_864014a6_ak_shzc_ownValue() throws {
        let fixture = try makeFixture()
        #expect(OneRepMax.effective(
            for: fixture.lowBar, allMetrics: fixture.all, snapshot: fixture.snapshot
        ) == 100)
    }

    @Test("Variation derives base × factor")
    func sr_864014a6_ak_xtq5_derivedValue() throws {
        let fixture = try makeFixture()
        #expect(OneRepMax.effective(
            for: fixture.highBar, allMetrics: fixture.all, snapshot: fixture.snapshot
        ) == 90)
    }

    @Test("An own value wins over a configured base × factor")
    func sr_864014a6_ak_xtq5_ownValueBeatsDerivation() throws {
        let fixture = try makeFixture()
        fixture.snapshot.oneRepMaxes = [
            fixture.lowBar.id: 100, fixture.highBar.id: 95
        ]
        #expect(OneRepMax.effective(
            for: fixture.highBar, allMetrics: fixture.all, snapshot: fixture.snapshot
        ) == 95)
    }

    @Test("Accessory without 1RM or base resolves to nil")
    func sr_864014a6_ak_pdmc_accessoryNil() throws {
        let fixture = try makeFixture()
        #expect(OneRepMax.effective(
            for: fixture.curl, allMetrics: fixture.all, snapshot: fixture.snapshot
        ) == nil)
    }

    @Test("Nil without a snapshot")
    func sr_864014a6_ak_shzc_noSnapshot() throws {
        let fixture = try makeFixture()
        #expect(OneRepMax.effective(
            for: fixture.lowBar, allMetrics: fixture.all, snapshot: nil
        ) == nil)
    }

    @Test("Base without own 1RM (variation chain) resolves to nil")
    func sr_864014a6_ak_pdmc_noChains() throws {
        let fixture = try makeFixture()
        // Pause squat points at High-Bar, which itself only derives — chains don't resolve.
        let context = fixture.container.mainContext
        let pause = Exercise(); pause.name = "Pause Squat"
        pause.oneRMBaseExerciseId = fixture.highBar.id; pause.oneRMFactor = 0.85
        context.insert(pause)
        #expect(OneRepMax.effective(
            for: pause, allMetrics: fixture.all + [pause], snapshot: fixture.snapshot
        ) == nil)
    }

    @Test("Deleted base (id not in allMetrics) resolves to nil despite a stale snapshot key")
    func sr_864014a6_ak_pdmc_deletedBase() throws {
        let fixture = try makeFixture()
        #expect(OneRepMax.effective(
            for: fixture.highBar, allMetrics: [fixture.highBar, fixture.curl],
            snapshot: fixture.snapshot
        ) == nil)
    }

    @Test("record creates a new snapshot for a past latest, updates today's in place")
    func sr_4c87ce8b_ak_md4q_recordSnapshotConvention() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        fixture.snapshot.effectiveDate = calendar.date(byAdding: .day, value: -30, to: now) ?? now

        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        let created = OneRepMax.record(
            105, for: fixture.lowBar.id, profile: profile,
            snapshots: [fixture.snapshot], context: context, calendar: calendar, now: now
        )
        // New snapshot: carries the old values forward, effective today.
        #expect(created.id != fixture.snapshot.id)
        #expect(created.oneRepMaxes[fixture.lowBar.id] == 105)
        #expect(fixture.snapshot.oneRepMaxes[fixture.lowBar.id] == 100)

        // Second write on the same day mutates in place; nil removes the key.
        let updated = OneRepMax.record(
            nil, for: fixture.lowBar.id, profile: profile,
            snapshots: [fixture.snapshot, created], context: context,
            calendar: calendar, now: now
        )
        #expect(updated.id == created.id)
        #expect(updated.oneRepMaxes[fixture.lowBar.id] == nil)
        #expect(try context.fetch(FetchDescriptor<StrengthSnapshot>()).count == 2)
    }

    @Test("treatAsMainLift covers main lifts and variations, not accessories")
    func sr_864014a6_ak_xtq5_mainLiftTreatment() throws {
        let fixture = try makeFixture()
        #expect(OneRepMax.treatAsMainLift(fixture.lowBar))
        #expect(OneRepMax.treatAsMainLift(fixture.highBar))
        #expect(!OneRepMax.treatAsMainLift(fixture.curl))
        #expect(!OneRepMax.treatAsMainLift(nil))
    }

    // MARK: - Estimated 1RM (RPE-table inverse)

    @Test("estimated inverts the planning direction (round-trips through midpoint)")
    func sr_8dab8621_ak_v6r7_estimatedRoundTrips() throws {
        let estimate = try #require(OneRepMax.estimated(weight: 100, reps: 5, rpe: 8))
        #expect(estimate > 100)
        // The estimate, planned back at the same reps/RPE, reproduces the logged weight.
        #expect(abs(WeightSuggestion.midpoint(oneRM: estimate, reps: 5, targetRPE: 8) - 100) < 0.001)
    }

    @Test("estimated: a lower RPE at the same weight implies a higher max")
    func sr_8dab8621_ak_v6r7_estimatedMonotonicInRPE() throws {
        let easy = try #require(OneRepMax.estimated(weight: 100, reps: 5, rpe: 6))
        let hard = try #require(OneRepMax.estimated(weight: 100, reps: 5, rpe: 8))
        #expect(easy > hard)
    }

    @Test("estimated returns nil for unusable inputs")
    func sr_8dab8621_ak_pkps_estimatedGuards() {
        #expect(OneRepMax.estimated(weight: 0, reps: 5, rpe: 8) == nil)
        #expect(OneRepMax.estimated(weight: 100, reps: 0, rpe: 8) == nil)
    }

    // MARK: - newRecord (issue #416: the shared predicate behind detectNewOneRM and the ★ chart annotation)

    @Test("newRecord succeeds and rounds to the oneRMIncrement grid")
    func sr_8dab8621_ak_jvv3_newRecordSucceeds() throws {
        // 110 kg for 5 reps @ RPE 8 estimates well above the tracked 100 kg max.
        let rounded = try #require(OneRepMax.newRecord(
            weight: 110, reps: 5, rpe: 8, current: 100, increment: 2.5, oneRMIncrement: 0.5
        ))
        #expect(rounded > 100)
        #expect(rounded == WeightSuggestion.rounded(OneRepMax.estimated(weight: 110, reps: 5, rpe: 8) ?? 0, to: 0.5))
    }

    @Test("newRecord rejects an estimate that doesn't clear current + oneRMIncrement")
    func sr_8dab8621_ak_jvv3_newRecordRejectsBelowIncrement() {
        // 80 kg for 5 reps @ RPE 8 is well under the tracked 100 kg max.
        #expect(OneRepMax.newRecord(
            weight: 80, reps: 5, rpe: 8, current: 100, increment: 2.5, oneRMIncrement: 0.5
        ) == nil)
    }

    @Test("newRecord rejects a weight at or below the prescribed weight (issue #350's grid quantization)")
    func sr_8dab8621_ak_jvv3_newRecordRejectsAtOrBelowPrescribed() {
        // 180 × fraction(5 reps, RPE 7) = 141.48, rounded UP to the 2.5 kg grid ⇒ 142.5 — exactly
        // the logged weight, so this must not read as a record despite a technically-higher estimate.
        #expect(OneRepMax.newRecord(
            weight: 142.5, reps: 5, rpe: 7, current: 180, increment: 2.5, oneRMIncrement: 0.5
        ) == nil)
    }

    @Test("newRecord rejects a rounded estimate that doesn't exceed current")
    func sr_8dab8621_ak_jvv3_newRecordRejectsRoundedNotAboveCurrent() {
        // reps: 1, rpe: 10 ⇒ fraction == 1.0 exactly, so a weight equal to `current` estimates
        // to exactly `current` with no floating-point drift. With oneRMIncrement 0 the final
        // rounding is a no-op (`WeightSuggestion.rounded`'s `increment > 0` guard), so the
        // rounded estimate stays exactly `current` — not strictly above it. The increment: 3 grid
        // rounds the prescribed weight (100) down to 99, so the weight > prescribed guard still
        // passes and the rounded-estimate guard is the one left to reject it.
        #expect(OneRepMax.newRecord(
            weight: 100, reps: 1, rpe: 10, current: 100, increment: 3, oneRMIncrement: 0
        ) == nil)
    }

    // MARK: - isReliableEstimate (issue #503)

    @Test("isReliableEstimate holds for RPE 7 to 10 with 1 to 8 reps, and nowhere else")
    func sr_8dab8621_ak_qsp4_reliableEstimateBounds() {
        #expect(OneRepMax.reliableEstimateMinimumRPE == 7)
        #expect(OneRepMax.reliableEstimateMaximumReps == 8)
        #expect(OneRepMax.isReliableEstimate(reps: 1, rpe: 10))
        #expect(OneRepMax.isReliableEstimate(reps: 8, rpe: 7))
        #expect(OneRepMax.isReliableEstimate(reps: 5, rpe: 7.5))
        #expect(!OneRepMax.isReliableEstimate(reps: 9, rpe: 9))
        #expect(!OneRepMax.isReliableEstimate(reps: 5, rpe: 6.5))
        #expect(!OneRepMax.isReliableEstimate(reps: 5, rpe: 4))
        #expect(!OneRepMax.isReliableEstimate(reps: 0, rpe: 8))
    }

    @Test("newRecord rejects a set under RPE 7 or above 8 reps even when its estimate clears the max")
    func sr_8dab8621_ak_jvv3_newRecordRejectsUnreliableSets() throws {
        // Sanity: both estimates clear 100 kg by far, so only the reliability rule rejects them.
        #expect(try #require(OneRepMax.estimated(weight: 100, reps: 5, rpe: 6)) > 120)
        #expect(try #require(OneRepMax.estimated(weight: 100, reps: 10, rpe: 9)) > 120)
        #expect(OneRepMax.newRecord(
            weight: 100, reps: 5, rpe: 6, current: 100, increment: 2.5, oneRMIncrement: 0.5
        ) == nil)
        #expect(OneRepMax.newRecord(
            weight: 100, reps: 10, rpe: 9, current: 100, increment: 2.5, oneRMIncrement: 0.5
        ) == nil)
        // The boundary itself counts: 8 reps at RPE 7.
        #expect(OneRepMax.newRecord(
            weight: 100, reps: 8, rpe: 7, current: 100, increment: 2.5, oneRMIncrement: 0.5
        ) != nil)
    }

    // MARK: - Block-pinned resolution

    @Test("A block's baked 1RM wins and stays independent of later snapshot changes")
    func sr_f78ae9ac_ak_cps2_blockPinnedResolution() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let block = TrainingBlock()
        block.plannedOneRepMaxes = [fixture.lowBar.id: 100]
        context.insert(block)

        // Snapshot bumped to 150 after the block was baked at 100.
        fixture.snapshot.oneRepMaxes = [fixture.lowBar.id: 150]

        #expect(OneRepMax.effective(
            for: fixture.lowBar, allMetrics: fixture.all,
            block: block, date: Date(), snapshots: [fixture.snapshot]
        ) == 100)
        // Variation derives from the baked base, not the snapshot.
        #expect(OneRepMax.effective(
            for: fixture.highBar, allMetrics: fixture.all,
            block: block, date: Date(), snapshots: [fixture.snapshot]
        ) == 90)
    }

    @Test("Block resolution falls back per metric to the date snapshot when not baked")
    func sr_f78ae9ac_ak_cps2_blockPinnedPerMetricFallback() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let bench = Exercise(); bench.name = "Bench"; bench.kind = .mainLift
        bench.profile = fixture.lowBar.profile; context.insert(bench)

        let block = TrainingBlock()
        block.plannedOneRepMaxes = [fixture.lowBar.id: 100]  // bench not baked
        context.insert(block)
        fixture.snapshot.oneRepMaxes = [fixture.lowBar.id: 100, bench.id: 80]

        // Baked metric uses the pin; the un-baked one falls back to the snapshot.
        #expect(OneRepMax.effective(
            for: bench, allMetrics: fixture.all + [bench],
            block: block, date: Date(), snapshots: [fixture.snapshot]
        ) == 80)
    }

    @Test("No block (nil) resolves via the date-effective snapshot")
    func sr_f78ae9ac_ak_cps2_noBlockUsesDateResolution() throws {
        let fixture = try makeFixture()
        #expect(OneRepMax.effective(
            for: fixture.lowBar, allMetrics: fixture.all,
            block: nil, date: Date(), snapshots: [fixture.snapshot]
        ) == 100)
    }

    // MARK: - History: change-points, backfill, delete

    @Test("changePoints collapses consecutive equal values into distinct steps")
    func sr_4c87ce8b_ak_b9bk_changePointsCollapse() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }

        func day(_ offset: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 1, day: 1 + offset)) ?? Date()
        }
        // 100 (d0), 100 copied by an unrelated edit (d1), 120 (d2), 120 (d3).
        fixture.snapshot.effectiveDate = day(0)  // already lowBar:100
        for (offset, value) in [(1, 100.0), (2, 120.0), (3, 120.0)] {
            let snap = StrengthSnapshot(); snap.effectiveDate = day(offset)
            snap.oneRepMaxes = [fixture.lowBar.id: value]
            snap.profile = profile; context.insert(snap)
        }
        let snaps = try context.fetch(FetchDescriptor<StrengthSnapshot>())
        let points = OneRepMax.changePoints(for: fixture.lowBar.id, snapshots: snaps)
        #expect(points.map(\.kilograms) == [100, 120])
        #expect(points.map(\.date) == [day(0), day(2)])
    }

    @Test("record at a past date backfills and propagates forward over copied values")
    func sr_4c87ce8b_ak_x47r_recordAtPastDatePropagates() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        func day(_ offset: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 1, day: 1 + offset)) ?? Date()
        }
        // Two snapshots both carrying 100 (the later one copied it forward).
        fixture.snapshot.effectiveDate = day(0)  // lowBar:100
        let later = StrengthSnapshot(); later.effectiveDate = day(5)
        later.oneRepMaxes = [fixture.lowBar.id: 100]
        later.profile = profile; context.insert(later)

        // Correct the day-0 value to 110 → the copied day-5 value follows.
        OneRepMax.record(
            110, for: fixture.lowBar.id, profile: profile,
            snapshots: [fixture.snapshot, later], context: context, at: day(0), calendar: calendar
        )
        #expect(fixture.snapshot.oneRepMaxes[fixture.lowBar.id] == 110)
        #expect(later.oneRepMaxes[fixture.lowBar.id] == 110)
    }

    @Test("record forward-propagation stops at a genuinely different later value")
    func sr_4c87ce8b_ak_x47r_recordDoesNotOverrideRealChange() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        func day(_ offset: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 1, day: 1 + offset)) ?? Date()
        }
        fixture.snapshot.effectiveDate = day(0)  // lowBar:100
        let later = StrengthSnapshot(); later.effectiveDate = day(5)
        later.oneRepMaxes = [fixture.lowBar.id: 130]  // a real later change
        later.profile = profile; context.insert(later)

        OneRepMax.record(
            110, for: fixture.lowBar.id, profile: profile,
            snapshots: [fixture.snapshot, later], context: context, at: day(0), calendar: calendar
        )
        #expect(fixture.snapshot.oneRepMaxes[fixture.lowBar.id] == 110)
        #expect(later.oneRepMaxes[fixture.lowBar.id] == 130)  // untouched
    }

    @Test("record before every snapshot does not overwrite a later, independent value")
    func sr_4c87ce8b_ak_x47r_recordBeforeEarliestKeepsLaterValue() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        func day(_ offset: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 7, day: 1 + offset)) ?? Date()
        }
        // The only existing snapshot is the LATER one (04.07 → 100).
        fixture.snapshot.effectiveDate = day(3)  // lowBar:100

        // Backfill an earlier, lower value on 03.07 → the 04.07 change-point must stay put.
        OneRepMax.record(
            90, for: fixture.lowBar.id, profile: profile,
            snapshots: [fixture.snapshot], context: context, at: day(2), calendar: calendar
        )
        #expect(fixture.snapshot.oneRepMaxes[fixture.lowBar.id] == 100)  // 04.07 untouched

        let snaps = try context.fetch(FetchDescriptor<StrengthSnapshot>())
        #expect(OneRepMax.changePoints(for: fixture.lowBar.id, snapshots: snaps)
            .map(\.kilograms) == [90, 100])
    }

    @Test("removeChangePoint resets the value to the prior one and propagates")
    func sr_4c87ce8b_ak_b9bk_removeChangePointResets() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        func day(_ offset: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 1, day: 1 + offset)) ?? Date()
        }
        fixture.snapshot.effectiveDate = day(0)  // lowBar:100
        let mistake = StrengthSnapshot(); mistake.effectiveDate = day(5)
        mistake.oneRepMaxes = [fixture.lowBar.id: 999]  // fat-fingered
        mistake.profile = profile; context.insert(mistake)
        let after = StrengthSnapshot(); after.effectiveDate = day(9)
        after.oneRepMaxes = [fixture.lowBar.id: 999]    // copied the mistake forward
        after.profile = profile; context.insert(after)

        OneRepMax.removeChangePoint(
            for: fixture.lowBar.id, at: day(5),
            snapshots: [fixture.snapshot, mistake, after], context: context, calendar: calendar
        )
        #expect(mistake.oneRepMaxes[fixture.lowBar.id] == 100)  // back to the prior value
        #expect(after.oneRepMaxes[fixture.lowBar.id] == 100)    // propagated
        // History now shows a single flat value.
        let snaps = try context.fetch(FetchDescriptor<StrengthSnapshot>())
        #expect(OneRepMax.changePoints(for: fixture.lowBar.id, snapshots: snaps).map(\.kilograms) == [100])
    }

    @Test("removeChangePoint on the earliest value removes the key entirely")
    func sr_4c87ce8b_ak_b9bk_removeEarliestChangePoint() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard fixture.lowBar.profile != nil else {
            Issue.record("fixture profile missing"); return
        }
        fixture.snapshot.effectiveDate = calendar.date(
            from: DateComponents(year: 2026, month: 1, day: 1)
        ) ?? Date()

        OneRepMax.removeChangePoint(
            for: fixture.lowBar.id, at: fixture.snapshot.effectiveDate,
            snapshots: [fixture.snapshot], context: context, calendar: calendar
        )
        #expect(fixture.snapshot.oneRepMaxes[fixture.lowBar.id] == nil)
    }

    // MARK: - Block baking at creation

    @Test("createBlock freezes the main-lift 1RMs valid at the start date")
    func sr_f78ae9ac_ak_j7q1_createBlockBakesPlannedMaxes() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        fixture.snapshot.oneRepMaxes = [fixture.lowBar.id: 140]

        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Peak", startDate: Date(), weekdays: [2], iterations: 1
            ),
            profile: profile, context: context,
            snapshots: [fixture.snapshot], calendar: calendar
        )
        #expect(block.plannedOneRepMaxes[fixture.lowBar.id] == 140)
    }

    /// Regression for issue #351: `createBlock` used to always receive an empty `snapshots`
    /// array in production, so the freeze silently baked `[:]` no matter what the athlete had
    /// recorded. This pins the freeze against a snapshot that predates the block's start date —
    /// deliberately not relying on "today" being after some fixture snapshot's default date,
    /// which is exactly the arrangement that let the omission go unnoticed.
    @Test("createBlock's freeze is populated for a snapshot predating the block")
    func sr_f78ae9ac_ak_j7q1_createBlockPopulatesFreezeFromPriorSnapshot() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        let blockStart = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))
        )
        fixture.snapshot.effectiveDate = try #require(
            calendar.date(byAdding: .day, value: -10, to: blockStart)
        )
        fixture.snapshot.oneRepMaxes = [fixture.lowBar.id: 140]

        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Peak", startDate: blockStart, weekdays: [2], iterations: 1
            ),
            profile: profile, context: context,
            snapshots: [fixture.snapshot], calendar: calendar
        )

        #expect(block.plannedOneRepMaxes[fixture.lowBar.id] == 140)
        #expect(block.plannedOneRepMaxesData != nil)
    }

    /// A max adopted after the block started must not re-scale its already-frozen plan — the
    /// exact promise `OneRepMaxCelebrationView`'s "This block keeps its plan" footnote makes.
    @Test("A later adopted max does not re-scale the running block's frozen plan")
    func sr_f78ae9ac_ak_cps2_laterMaxDoesNotRescaleRunningBlock() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        let blockStart = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))
        )
        fixture.snapshot.effectiveDate = try #require(
            calendar.date(byAdding: .day, value: -10, to: blockStart)
        )
        fixture.snapshot.oneRepMaxes = [fixture.lowBar.id: 140]

        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Peak", startDate: blockStart, weekdays: [2], iterations: 1
            ),
            profile: profile, context: context,
            snapshots: [fixture.snapshot], calendar: calendar
        )
        #expect(block.plannedOneRepMaxes[fixture.lowBar.id] == 140)

        // A new max adopted a few days into the block.
        let later = StrengthSnapshot()
        later.effectiveDate = try #require(calendar.date(byAdding: .day, value: 3, to: blockStart))
        later.oneRepMaxes = [fixture.lowBar.id: 180]
        later.profile = profile
        context.insert(later)

        let dateInsideBlock = try #require(calendar.date(byAdding: .day, value: 5, to: blockStart))
        let allSnapshots = [fixture.snapshot, later]

        #expect(OneRepMax.effective(
            for: fixture.lowBar, allMetrics: fixture.all, block: block,
            date: dateInsideBlock, snapshots: allSnapshots
        ) == 140)
        #expect(OneRepMax.effective(
            for: fixture.lowBar, allMetrics: fixture.all, block: nil,
            date: dateInsideBlock, snapshots: allSnapshots
        ) == 180)
    }

    /// A block created before the athlete has any 1RM (e.g. the starter block) stays live: the
    /// freeze is empty rather than pinned to `[:]`-as-a-lie, so `effective` keeps resolving
    /// against whatever the athlete enters afterwards.
    @Test("A block created with no snapshots stays live (freeze empty, falls through)")
    func sr_f78ae9ac_ak_bggt_createBlockWithNoSnapshotsStaysLive() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }

        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Fresh", startDate: Date(), weekdays: [2], iterations: 1
            ),
            profile: profile, context: context,
            snapshots: [], calendar: calendar
        )

        #expect(block.plannedOneRepMaxes.isEmpty)
        #expect(block.plannedOneRepMaxesData == nil)
        #expect(OneRepMax.effective(
            for: fixture.lowBar, allMetrics: fixture.all, block: block, snapshot: fixture.snapshot
        ) == 100)
    }

    // MARK: - Deletion guard

    @Test("hasOwnValue is true only for exercises with an own recorded 1RM")
    func sr_864014a6_ak_shzc_hasOwnValueGuard() throws {
        let fixture = try makeFixture()
        let snapshots = [fixture.snapshot]  // lowBar: 100
        #expect(OneRepMax.hasOwnValue(for: fixture.lowBar.id, snapshots: snapshots))
        #expect(!OneRepMax.hasOwnValue(for: fixture.highBar.id, snapshots: snapshots)) // only derives
        #expect(!OneRepMax.hasOwnValue(for: fixture.curl.id, snapshots: snapshots))    // accessory
    }

    @Test("hasOwnValue drops to false once the value is cleared")
    func sr_864014a6_ak_shzc_hasOwnValueAfterRemoval() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        OneRepMax.record(
            nil, for: fixture.lowBar.id, profile: profile,
            snapshots: [fixture.snapshot], context: context
        )
        let snaps = try context.fetch(FetchDescriptor<StrengthSnapshot>())
        #expect(!OneRepMax.hasOwnValue(for: fixture.lowBar.id, snapshots: snaps))
    }

    // MARK: - Entered vs. projected source (issue #215)

    @Test("An untagged legacy snapshot value reads as .entered")
    func sr_4c87ce8b_ak_zr4n_untaggedValueReadsAsEntered() throws {
        let fixture = try makeFixture()
        // makeFixture never touches oneRMSources — mirrors pre-#215 data.
        #expect(fixture.snapshot.oneRMSources[fixture.lowBar.id] == nil)
        #expect((fixture.snapshot.oneRMSources[fixture.lowBar.id] ?? .entered) == .entered)
    }

    @Test("record defaults to .entered and tags an explicit .projected source")
    func sr_4c87ce8b_ak_zr4n_recordTagsSource() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        let now = Date()

        // Default source (no `source:` argument) is .entered.
        let entered = OneRepMax.record(
            105, for: fixture.lowBar.id, profile: profile,
            snapshots: [fixture.snapshot], context: context, now: now
        )
        #expect(entered.oneRMSources[fixture.lowBar.id] == .entered)

        // An explicit .projected source is tagged and stored.
        let projected = OneRepMax.record(
            120, for: fixture.highBar.id, profile: profile,
            snapshots: [fixture.snapshot], context: context, now: now, source: .projected
        )
        #expect(projected.oneRMSources[fixture.highBar.id] == .projected)
    }

    @Test("record propagates the source forward alongside the value")
    func sr_4c87ce8b_ak_zr4n_recordPropagatesSourceForward() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        func day(_ offset: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 1, day: 1 + offset)) ?? Date()
        }
        fixture.snapshot.effectiveDate = day(0)  // lowBar:100, untagged (.entered)
        let later = StrengthSnapshot(); later.effectiveDate = day(5)
        later.oneRepMaxes = [fixture.lowBar.id: 100]  // copied forward, also untagged
        later.profile = profile; context.insert(later)

        OneRepMax.record(
            110, for: fixture.lowBar.id, profile: profile,
            snapshots: [fixture.snapshot, later], context: context,
            at: day(0), calendar: calendar, source: .projected
        )
        #expect(fixture.snapshot.oneRMSources[fixture.lowBar.id] == .projected)
        #expect(later.oneRMSources[fixture.lowBar.id] == .projected)
    }

    @Test("removeChangePoint restores the prior source alongside the prior value")
    func sr_4c87ce8b_ak_zr4n_removeChangePointRestoresSource() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        func day(_ offset: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 1, day: 1 + offset)) ?? Date()
        }
        fixture.snapshot.effectiveDate = day(0)  // lowBar:100, untagged (.entered)
        let mistake = StrengthSnapshot(); mistake.effectiveDate = day(5)
        mistake.oneRepMaxes = [fixture.lowBar.id: 999]
        mistake.oneRMSources = [fixture.lowBar.id: .projected]
        mistake.profile = profile; context.insert(mistake)

        OneRepMax.removeChangePoint(
            for: fixture.lowBar.id, at: day(5),
            snapshots: [fixture.snapshot, mistake], context: context, calendar: calendar
        )
        // Reset to the prior (day 0) value, which restores its .entered source, not .projected.
        #expect(mistake.oneRepMaxes[fixture.lowBar.id] == 100)
        #expect(mistake.oneRMSources[fixture.lowBar.id] == .entered)
    }

    @Test("removeChangePoint on the earliest value clears the source key entirely")
    func sr_4c87ce8b_ak_zr4n_removeEarliestChangePointClearsSource() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard fixture.lowBar.profile != nil else {
            Issue.record("fixture profile missing"); return
        }
        fixture.snapshot.effectiveDate = calendar.date(
            from: DateComponents(year: 2026, month: 1, day: 1)
        ) ?? Date()
        fixture.snapshot.oneRMSources = [fixture.lowBar.id: .projected]

        OneRepMax.removeChangePoint(
            for: fixture.lowBar.id, at: fixture.snapshot.effectiveDate,
            snapshots: [fixture.snapshot], context: context, calendar: calendar
        )
        #expect(fixture.snapshot.oneRepMaxes[fixture.lowBar.id] == nil)
        #expect(fixture.snapshot.oneRMSources[fixture.lowBar.id] == nil)
    }

    @Test("removeExercise clears both the value and the source")
    func sr_4c87ce8b_ak_npp3_removeExerciseClearsValueAndSource() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        OneRepMax.record(
            105, for: fixture.lowBar.id, profile: profile,
            snapshots: [fixture.snapshot], context: context, source: .projected
        )
        #expect(fixture.snapshot.oneRepMaxes[fixture.lowBar.id] == 105)
        #expect(fixture.snapshot.oneRMSources[fixture.lowBar.id] == .projected)

        OneRepMax.removeExercise(
            fixture.lowBar.id, snapshots: [fixture.snapshot], context: context
        )
        #expect(fixture.snapshot.oneRepMaxes[fixture.lowBar.id] == nil)
        #expect(fixture.snapshot.oneRMSources[fixture.lowBar.id] == nil)
    }

    @Test("removeExercise leaves a sibling exercise's value and source untouched")
    func sr_4c87ce8b_ak_npp3_removeExerciseIsolatesSibling() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        OneRepMax.record(
            105, for: fixture.lowBar.id, profile: profile,
            snapshots: [fixture.snapshot], context: context, source: .projected
        )
        OneRepMax.record(
            60, for: fixture.curl.id, profile: profile,
            snapshots: [fixture.snapshot], context: context, source: .entered
        )

        OneRepMax.removeExercise(
            fixture.lowBar.id, snapshots: [fixture.snapshot], context: context
        )
        #expect(fixture.snapshot.oneRepMaxes[fixture.lowBar.id] == nil)
        #expect(fixture.snapshot.oneRMSources[fixture.lowBar.id] == nil)
        #expect(fixture.snapshot.oneRepMaxes[fixture.curl.id] == 60)
        #expect(fixture.snapshot.oneRMSources[fixture.curl.id] == .entered)
    }

    @Test("changePoints exposes the source of each distinct value")
    func sr_4c87ce8b_ak_zr4n_changePointsExposeSource() throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        guard let profile = fixture.lowBar.profile else {
            Issue.record("fixture profile missing"); return
        }
        func day(_ offset: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 1, day: 1 + offset)) ?? Date()
        }
        fixture.snapshot.effectiveDate = day(0)  // lowBar:100, untagged (.entered)
        let bumped = StrengthSnapshot(); bumped.effectiveDate = day(2)
        bumped.oneRepMaxes = [fixture.lowBar.id: 120]
        bumped.oneRMSources = [fixture.lowBar.id: .projected]
        bumped.profile = profile; context.insert(bumped)

        let snaps = try context.fetch(FetchDescriptor<StrengthSnapshot>())
        let points = OneRepMax.changePoints(for: fixture.lowBar.id, snapshots: snaps)
        #expect(points.map(\.kilograms) == [100, 120])
        #expect(points.map(\.source) == [.entered, .projected])
    }
}
