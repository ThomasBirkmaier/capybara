import Foundation
import SwiftData

/// Seeds a fully-planned, immediately-trainable "Starter block" at first launch, so a fresh
/// install has something to train on from the first launch — no empty Plan tab,
/// no "build your first block" chore. Runs once (gated by the caller on `TrainingBlock` count
/// being zero) after `ExerciseCatalog.seedDefaults`, since it resolves exercises by catalog key.
/// The caller must also skip when that count is UNKNOWN (a throwing fetch), not just when it's
/// positive — see `FirstLaunchSeedGate`.
@MainActor public enum StarterBlockSeeder {

    /// One template row: `slug` resolves against the already-seeded catalog (see
    /// `ExerciseCatalog.importKey(for:)`); `rpe` is a `Double` to match `PlannedExercise.targetRPE`.
    private struct TemplateRow {
        let slug: String
        let sets: Int
        let reps: Int
        let rpe: Double
    }

    /// A calm full-body session applied to every materialized day: the big three plus one
    /// pulling/pressing/curl accessory each.
    private static let template: [TemplateRow] = [
        TemplateRow(slug: "squat", sets: 3, reps: 5, rpe: 7),
        TemplateRow(slug: "bench", sets: 3, reps: 5, rpe: 7),
        TemplateRow(slug: "deadlift", sets: 1, reps: 5, rpe: 7),
        TemplateRow(slug: "barbell-row", sets: 3, reps: 8, rpe: 7),
        TemplateRow(slug: "overhead-press", sets: 3, reps: 8, rpe: 7),
        TemplateRow(slug: "biceps-curl", sets: 3, reps: 12, rpe: 7)
    ]

    /// Creates the starter block via `BlockPlanner.createBlock` (Mon/Wed/Fri, starting the day
    /// after `referenceDate`), dated to start on `referenceDate` itself so it runs right away (the
    /// athlete shouldn't wait for a block they never asked for), and plans the same full-body
    /// template onto every materialized day. No `LoggedSet`s are pre-created — the athlete logs
    /// their own sets when they train.
    ///
    /// - Parameter name: The block's display name. The package carries no localization
    ///   resources (issue #321), so the default is a plain, non-localized fallback that
    ///   production code never relies on — the app shell always passes its own localized
    ///   `String(localized: "Starter block")`.
    @discardableResult
    public static func seed(
        profile: AthleteProfile,
        context: ModelContext,
        referenceDate: Date,
        calendar: Calendar = .current,
        name: String = "Starter block"
    ) -> TrainingBlock? {
        let startDate = calendar.date(
            byAdding: .day, value: 1, to: calendar.startOfDay(for: referenceDate)
        ) ?? calendar.startOfDay(for: referenceDate)

        let spec = BlockPlanner.NewBlockSpec(
            name: name,
            startDate: startDate,
            weekdays: TrainingWeekdaySchedule.defaultWeekdays,
            iterations: 1
        )
        // Fetch-and-pass rather than hard-coding `[]`: at first launch (the only production
        // caller) nothing has created a `StrengthSnapshot` yet, so this resolves to no snapshots
        // and the block freezes an empty plan — the right behaviour for a block seeded before the
        // athlete has any 1RMs, whose suggestions should resolve live against maxes entered
        // afterwards. Fetching keeps this seeder correct if a future seeding path ever creates
        // snapshots before calling it.
        let snapshots = ((try? context.fetch(FetchDescriptor<StrengthSnapshot>())) ?? [])
            .filter { $0.profile?.id == profile.id }
        let block = BlockPlanner.createBlock(
            spec, profile: profile, context: context, snapshots: snapshots, calendar: calendar
        )
        // Issue #515: a block runs from its first day. The sessions start tomorrow, but the block
        // itself starts today, so it is the running block from the first launch.
        block.startDate = calendar.startOfDay(for: referenceDate)
        // Issue #574: the form creates drafts, but the starter block is scheduled right away.
        block.schedule()

        let owned = ((try? context.fetch(FetchDescriptor<Exercise>())) ?? [])
            .filter { $0.profile?.id == profile.id }
        func exercise(_ slug: String) -> Exercise? {
            owned.first { $0.catalogKey == ExerciseCatalog.importKey(for: slug) }
        }

        for day in block.allDays {
            var order = 0
            for row in template {
                guard let resolved = exercise(row.slug) else { continue }
                let planned = PlannedExercise()
                planned.exercise = resolved
                planned.plannedSets = row.sets
                planned.plannedReps = row.reps
                planned.targetRPE = row.rpe
                planned.sortOrder = order
                planned.day = day
                context.insert(planned)
                order += 1
            }
        }

        context.saveChanges()
        return block
    }
}
