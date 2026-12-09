import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Compares two JSON documents as `JSONSerialization` reads them.
nonisolated enum SimulationJSON {
    /// The first place the two differ, or nil when they agree. Numbers may differ by rounding:
    /// sums over the same values come out a last digit apart when their order changes.
    static func firstDifference(_ lhs: Any, _ rhs: Any, path: String = "") -> String? {
        switch (lhs, rhs) {
        case let (left as [String: Any], right as [String: Any]):
            for key in Set(left.keys).union(right.keys).sorted() {
                guard let leftValue = left[key], let rightValue = right[key] else {
                    return "\(path)/\(key) is on one side only"
                }
                if let difference = firstDifference(leftValue, rightValue, path: "\(path)/\(key)") {
                    return difference
                }
            }
            return nil
        case let (left as [Any], right as [Any]):
            guard left.count == right.count else {
                return "\(path) has \(left.count) and \(right.count) entries"
            }
            for (index, pair) in zip(left, right).enumerated() {
                if let difference = firstDifference(pair.0, pair.1, path: "\(path)[\(index)]") {
                    return difference
                }
            }
            return nil
        case let (left as NSNumber, right as NSNumber):
            let first = left.doubleValue
            let second = right.doubleValue
            let tolerance = 1e-9 * max(1, abs(first), abs(second))
            return abs(first - second) <= tolerance ? nil : "\(path): \(first) and \(second)"
        case let (left as String, right as String):
            return left == right ? nil : "\(path): “\(left)” and “\(right)”"
        case (is NSNull, is NSNull):
            return nil
        default:
            return "\(path) differs in kind"
        }
    }
}

extension SimulationJSON {
    /// Where two files first differ, with a little of each around it.
    static func firstByteDifference(_ lhs: Data, _ rhs: Data) -> String {
        let left = [UInt8](lhs)
        let right = [UInt8](rhs)
        let shared = min(left.count, right.count)
        let first = (0..<shared).first { left[$0] != right[$0] } ?? shared
        func excerpt(_ bytes: [UInt8]) -> String {
            let range = max(0, first - 80)..<min(bytes.count, first + 40)
            return String(decoding: bytes[range], as: UTF8.self)
        }
        return "byte \(first): “…\(excerpt(left))…” and “…\(excerpt(right))…”"
    }
}

// MARK: - The ledger against the store

extension TrainingYearSimulation {
    /// Nothing the athlete did is gone or changed, and nothing appeared that the athlete didn't do.
    func verifyLedger() {
        timings.measure("ledger check") {
            verifySets()
            let days = all(TrainingDay.self)
            let daysByID = Dictionary(days.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            check(daysByID.count == days.count, "two days share an id")
            verifyDays(days, byID: daysByID)
            verifyRides(daysByID)
            verifyOneRepMaxes()
            let activities = all(ExternalActivity.self)
            check(
                Set(activities.map(\.id)) == ledger.activityIDs && activities.count == ledger.activityIDs.count,
                "the store holds \(activities.count) imported rides, the athlete imported \(ledger.activityIDs.count)"
            )
            check(activities.allSatisfy(\.hasSeries), "an imported ride lost its data points")
        }
    }

    private func verifySets() {
        let sets = all(LoggedSet.self)
        let setsByID = Dictionary(sets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        check(setsByID.count == sets.count, "two set rows share an id")
        var lost = 0
        var changed = 0
        var example = ""
        for (id, entry) in ledger.sets {
            guard let set = setsByID[id] else {
                lost += 1
                continue
            }
            let stored = SimulationLedger.LoggedSetEntry(
                dayID: set.exercise?.day?.id ?? UUID(), exerciseID: set.exercise?.effectiveExercise?.id,
                weight: set.weight, reps: set.reps, rpe: set.rpe, durationSeconds: set.durationSeconds,
                completedAt: set.completedAt
            )
            if stored != entry {
                changed += 1
                if example.isEmpty { example = "\(entry) is now \(stored)" }
            }
        }
        check(lost == 0, "\(lost) of \(ledger.sets.count) logged sets are gone")
        check(changed == 0, "\(changed) logged sets changed: \(example)")
        let stamped = sets.count { $0.completedAt != nil }
        check(
            stamped == ledger.sets.count,
            "the store holds \(stamped) logged sets, the athlete logged \(ledger.sets.count)"
        )
    }

    private func verifyDays(_ days: [TrainingDay], byID daysByID: [UUID: TrainingDay]) {
        var lost = 0
        var changed = 0
        for (id, status) in ledger.days {
            guard let day = daysByID[id] else {
                lost += 1
                continue
            }
            if day.status != status { changed += 1 }
        }
        check(lost == 0, "\(lost) finished or skipped days are gone")
        check(changed == 0, "\(changed) days are no longer finished or skipped as the athlete left them")
        let resolved = days.count { $0.status != .planned }
        check(
            resolved == ledger.days.count,
            "\(resolved) days are finished or skipped, the athlete finished or skipped \(ledger.days.count)"
        )
    }

    /// Every ride's result; the recorded seconds of the newest rides every week, and of all of
    /// them once a quarter (decoding every recording every week would be most of the run).
    private func verifyRides(_ daysByID: [UUID: TrainingDay]) {
        let isFullCheck = (week + 1).isMultiple(of: 13) || week == options.weeks - 1
        let withSamples = Set(isFullCheck ? ledger.rideOrder : Array(ledger.rideOrder.suffix(8)))
        var changed = 0
        var example = ""
        for (id, entry) in ledger.rides {
            guard let day = daysByID[id] else { continue }
            let result = day.rideResult
            let stored = SimulationLedger.RideEntry(
                durationSeconds: result?.durationSeconds ?? -1,
                sampleCount: withSamples.contains(id) ? day.rideSamples?.count : entry.sampleCount,
                averagePower: result?.avgPower, startedAt: result?.startedAt
            )
            if stored != entry {
                changed += 1
                if example.isEmpty { example = "\(entry) is now \(stored)" }
            }
        }
        check(changed == 0, "\(changed) rides changed: \(example)")
    }

    private func verifyOneRepMaxes() {
        let history = snapshots
        let current = PhysiologyResolver.snapshot(for: clock, in: history, calendar: SimulationCalendar.local)
        for (lift, value) in ledger.trackedOneRepMaxes {
            let stored = current?.oneRepMaxes[lift]
            check(stored == value, "a tracked 1RM reads \(stored ?? -1) kg, the athlete tracks \(value) kg")
        }
        let perDay = Dictionary(grouping: history) { SimulationCalendar.local.startOfDay(for: $0.effectiveDate) }
        check(perDay.values.allSatisfy { $0.count == 1 }, "one day carries two 1RM entries")
        let blocksByID = Dictionary(blocks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, pins) in ledger.pins {
            let stored = blocksByID[id]?.plannedOneRepMaxes
            let name = blocksByID[id]?.name ?? "a lost block"
            check(stored == pins, "“\(name)” no longer plans against its frozen 1RMs")
        }
    }
}

// MARK: - The shape of the store

extension TrainingYearSimulation {
    /// The tree is whole: one profile, one running block, weeks seven calendar days apart with
    /// every day at local midnight inside its week, rows numbered without gaps, nothing orphaned.
    func verifyStructure() {
        timings.measure("structure check") {
            check(all(AthleteProfile.self).count == 1, "the store holds \(all(AthleteProfile.self).count) profiles")
            verifyBlocks()
            var counts = TreeCounts()
            for block in blocks { verifyTree(of: block, counting: &counts) }
            check(all(TrainingCycle.self).count == counts.cycles, "a week belongs to no block")
            check(all(TrainingDay.self).count == counts.days, "a day belongs to no week")
            check(all(PlannedExercise.self).count == counts.slots, "a planned exercise belongs to no day")
            check(all(LoggedSet.self).count == counts.sets, "a set row belongs to no exercise")
            let library = exercises
            check(Set(library.map(\.name)).count == library.count, "two exercises share a name")
            check(all(Exercise.self).count == library.count, "an exercise belongs to no profile")
        }
    }

    struct TreeCounts {
        var cycles = 0
        var days = 0
        var slots = 0
        var sets = 0
    }

    private func verifyBlocks() {
        let training = trainingBlocks
        check(
            Set(training.map(\.id)) == Set(ledger.blockIDs) && training.count == ledger.blockIDs.count,
            "the store holds \(training.count) blocks, the athlete planned \(ledger.blockIDs.count)"
        )
        let containers = blocks.filter(\.holdsFreeRides)
        check(containers.count <= 1, "there are \(containers.count) “Free rides” containers")
        check(containers.allSatisfy { $0.isClosed == true }, "the “Free rides” container is open")
        let open = training.filter { BlockLifecycle.isOpen($0.lifecycleCandidate) }
        if (week + 1).isMultiple(of: Self.weeksPerBlock) {
            check(open.isEmpty, "\(open.map(\.name)) still open after the block's last week")
        } else {
            check(
                open.map(\.id) == Array(ledger.blockIDs.suffix(1)),
                "\(open.map(\.name)) are open in the middle of a block"
            )
            check(runningBlock?.id == ledger.blockIDs.last, "“\(runningBlock?.name ?? "nothing")” runs")
        }
    }

    private func verifyTree(of block: TrainingBlock, counting counts: inout TreeCounts) {
        let calendar = SimulationCalendar.local
        let cycles = block.sortedCycles
        counts.cycles += cycles.count
        let name = block.name
        if !block.holdsFreeRides {
            check(cycles.map(\.sortOrder) == Array(0..<cycles.count), "“\(name)” numbers its weeks with gaps")
        }
        for (index, cycle) in cycles.enumerated() {
            let days = cycle.sortedDays
            counts.days += days.count
            check(Set(days.map(\.sortOrder)).count == days.count, "two days of “\(name)” share a place")
            for day in days {
                let label = "“\(name)” \(cycle.name), \(SimulationCalendar.iso(day.date))"
                check(calendar.startOfDay(for: day.date) == day.date, "\(label) isn't at midnight")
                if !block.holdsFreeRides {
                    let offset = SimulationCalendar.days(from: block.startDate, to: day.date)
                    check((7 * index..<7 * index + 7).contains(offset), "\(label) lies outside its week")
                }
                if day.isCycling {
                    check(day.exercises.isEmpty, "\(label) is a ride with exercises")
                    check(day.hasRidePlan || day.rideResult != nil, "\(label) is a ride with nothing to ride")
                }
                for slot in day.sortedExercises {
                    counts.slots += 1
                    check(slot.effectiveExercise != nil, "\(label) plans an exercise that is gone")
                    let rows = slot.sortedLoggedSets
                    counts.sets += rows.count
                    check(rows.map(\.setIndex) == Array(0..<rows.count), "\(label) numbers its sets with gaps")
                }
            }
        }
    }
}

// MARK: - Everything computed from the whole history

extension TrainingYearSimulation {
    /// Returns the export it checked, for the restore's before-and-after comparison.
    @discardableResult
    func verifyAnalytics() throws -> Data {
        let athlete = try #require(profile)
        let library = exercises
        let history = snapshots
        let allBlocks = blocks
        let activities = all(ExternalActivity.self)
        let now = clock
        let overview = timings.measure("training load") {
            TrainingLoad.overview(
                profile: athlete, blocks: allBlocks, activities: activities, exercises: library,
                snapshots: history, now: now, calendar: SimulationCalendar.weeks
            )
        }
        verify(overview)

        for slug in ["squat", "bench", "deadlift"] {
            guard let lift = exercise(slug) else { continue }
            let points = timings.measure("lift history") {
                ExerciseHistory.points(
                    for: lift, allMetrics: library, snapshots: history, calendar: SimulationCalendar.local
                )
            }
            let trained = Set(
                ledger.sets.values
                    .filter { $0.exerciseID == lift.id && ledger.days[$0.dayID] == .completed }
                    .map(\.dayID)
            )
            let shown = Set(points.flatMap(\.dayIDs))
            check(shown == trained, "\(lift.name)'s history shows \(shown.count) of \(trained.count) trained days")
            let isAscending = zip(points, points.dropFirst()).allSatisfy { $0.date < $1.date }
            check(isAscending, "\(lift.name)'s history isn't in date order")
        }

        if let block = trainingBlocks.first(where: { $0.id == ledger.blockIDs.last }) {
            _ = timings.measure("block review") {
                BlockReview.review(
                    of: block, blocks: allBlocks, allMetrics: library, snapshots: history,
                    profile: athlete.powerProfile, calendar: SimulationCalendar.local
                )
            }
            if let completion = PlanAdherence.summary(days: block.allDays).planCompletion {
                check((0...1).contains(completion), "“\(block.name)” was completed to \(completion * 100) %")
            }
        }
        if isCheckpointWeek { try measureExportParts() }
        return try verifyExport()
    }

    /// The load curve has one entry per calendar day up to today, its weeks start on Mondays seven
    /// days apart (across both clock changes), and days, weeks and sessions add up to the same.
    private func verify(_ overview: TrainingLoad.Overview) {
        let days = overview.days
        check(
            days.last?.date == SimulationCalendar.weeks.startOfDay(for: clock),
            "the load curve ends on \(days.last.map { SimulationCalendar.iso($0.date) } ?? "nothing")"
        )
        let dayGaps = zip(days, days.dropFirst())
            .count { SimulationCalendar.days(from: $0.date, to: $1.date) != 1 }
        check(dayGaps == 0, "the load curve skips or repeats a day \(dayGaps) times")
        let isSane = days.allSatisfy { day in
            day.fitness.isFinite && day.fatigue.isFinite && day.fitness >= 0 && day.fatigue >= 0
        }
        check(isSane, "fitness or fatigue left the numbers")

        let weeks = overview.weeks
        let weekGaps = zip(weeks, weeks.dropFirst())
            .count { SimulationCalendar.days(from: $0.start, to: $1.start) != 7 }
        check(weekGaps == 0, "\(weekGaps) load weeks aren't seven days after the one before")
        let startOnMonday = weeks.allSatisfy { week in
            SimulationCalendar.local.component(.weekday, from: week.start) == 2
                && SimulationCalendar.local.startOfDay(for: week.start) == week.start
        }
        check(startOnMonday, "a load week doesn't start on Monday at midnight")
        let dayTotal = days.reduce(0) { $0 + $1.total }
        let weekTotal = weeks.reduce(0) { $0 + $1.total }
        check(abs(dayTotal - weekTotal) <= 1e-6 * max(1, dayTotal), "days carry \(dayTotal) load, weeks \(weekTotal)")

        let rides = overview.sessions.count { $0.kind == .ride }
        let ridesInWeeks = weeks.reduce(0) { $0 + $1.rideSessions }
        check(ridesInWeeks == rides, "the load weeks count \(ridesInWeeks) of \(rides) rides")
        let ridden = ledger.rides.count + ledger.activityIDs.count
        check(rides == ridden, "the load counts \(rides) rides, the athlete rode \(ridden)")
    }

    /// The export reads back to the same file, and the two files Claude gets are written from it.
    /// Returns the export.
    private func verifyExport() throws -> Data {
        let data = try exportData()
        let export = try InterchangeExportEncoder.decode(data)
        let again = try InterchangeExportEncoder.encode(export, timeZone: SimulationCalendar.timeZone)
        check(
            again == data,
            "the export changes when read and written again (\(data.count) → \(again.count) bytes): "
                + SimulationJSON.firstByteDifference(data, again)
        )

        let history = InterchangeCompactExport.history(from: export, generation: 1)
        let historyFile = try timings.measure("history file") {
            try InterchangeExportEncoder.encodeCompact(history, timeZone: SimulationCalendar.timeZone)
        }
        sizes["history file"] = historyFile.count
        let reread = try InterchangeExportEncoder.decodeCompact(
            InterchangeCompactExport.History.self, from: historyFile
        )
        let rewritten = try InterchangeExportEncoder.encodeCompact(reread, timeZone: SimulationCalendar.timeZone)
        check(rewritten == historyFile, "the history file changes when read and written again")

        let contextFile = try InterchangeExportEncoder.encodeCompact(
            InterchangeCompactExport.context(from: export, generation: 1, historyGeneration: 1, historyCurrent: true),
            timeZone: SimulationCalendar.timeZone
        )
        sizes["context file"] = contextFile.count
        try handOnToRecalc(context: contextFile, history: historyFile)
        return data
    }

    /// Code review L47: with `CAPYBARA_SIM_EXPORT` set (Mac checks sets it), the two files Claude
    /// gets are left in that folder, each check overwriting the last, so `tools/recalc` can
    /// recalculate the run's final export from the docs alone. Made-up data only.
    private func handOnToRecalc(context: Data, history: Data) throws {
        guard let path = ProcessInfo.processInfo.environment["CAPYBARA_SIM_EXPORT"], !path.isEmpty else { return }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try context.write(to: folder.appendingPathComponent("capybara-context.json"), options: .atomic)
        try history.write(to: folder.appendingPathComponent("capybara-history.json"), options: .atomic)
    }
}

// MARK: - Backup and restore

extension TrainingYearSimulation {
    /// The athlete's backup folder after another backup: the app's pruning never takes the file
    /// just written, and the folder stays small.
    func recordBackupFile() {
        let name = TrainingBackupPolicy.fileName(for: clock)
        if !backupNames.contains(name) { backupNames.append(name) }
        let doomed = Set(
            TrainingBackupPolicy.filesToDelete(backupNames, now: clock, calendar: SimulationCalendar.local)
        )
        check(!doomed.contains(name), "the backup just written is pruned at once")
        backupNames.removeAll { doomed.contains($0) }
        let limit = TrainingBackupPolicy.keepNewest + TrainingBackupPolicy.keepDays
        check(backupNames.count <= limit, "\(backupNames.count) backup files pile up in the folder")
        let newest = backupNames.compactMap { TrainingBackupPolicy.date(fromFileName: $0) }.max()
        check(newest == clock, "the newest backup file is from \(newest.map { SimulationCalendar.iso($0) } ?? "never")")
        ledger.count("Backup file written")
    }

    /// Sunday night: a full backup, written and read back, then restored. By turns onto a new
    /// phone (an empty store, with the activity files beside the backup) and over the store it
    /// came from. The athlete trains on with whatever the restore left. With `before`, the
    /// export of the store as it is now, the export after the restore is compared with it.
    func backUpAndRestore(exportBefore before: Data?) throws {
        let source = context
        let createdAt = clock
        let backup = try timings.measure("backup build") {
            try TrainingBackupBuilder.build(context: source, createdAt: createdAt, appVersion: "simulation")
        }
        // The file as the app writes it: compressed JSON.
        let file = try timings.measure("backup encode") { try backup.fileData() }
        sizes["backup file"] = file.count
        let series = try TrainingBackupActivityFiles.series(ids: backup.activityIDsWithSeries, in: source)
        sizes["activity files"] = series.values.reduce(0) { $0 + $1.count }
        recordBackupFile()

        let decoded = try timings.measure("backup decode") { try TrainingBackup.decode(file) }
        let original = TrainingBackupFixture.normalized(backup)
        check(TrainingBackupFixture.normalized(decoded) == original, "the backup file reads back differently")

        let withoutSeries: Set<UUID>
        if restoreCount.isMultiple(of: 2) {
            let fresh = try TestSchema.makeContainer()
            let target = fresh.mainContext
            withoutSeries = try timings.measure("restore") {
                try TrainingBackupRestorer.restore(decoded, into: target, activitySeries: series)
            }
            container = fresh
        } else {
            withoutSeries = try timings.measure("restore") {
                try TrainingBackupRestorer.restore(decoded, into: source)
            }
        }
        restoreCount += 1
        check(withoutSeries.isEmpty, "\(withoutSeries.count) imported rides came back without their curves")

        verifyLedger()
        verifyStructure()
        let restored = try TrainingBackupBuilder.build(context: context, createdAt: createdAt, appVersion: "simulation")
        check(
            TrainingBackupFixture.normalized(restored) == original,
            "a backup of the restored store differs from the backup that was restored"
        )
        guard let before else { return }
        let after = try exportData()
        guard after != before else { return }
        let difference = try SimulationJSON.firstDifference(
            JSONSerialization.jsonObject(with: before), JSONSerialization.jsonObject(with: after)
        )
        check(difference == nil, "the export differs after the restore at \(difference ?? "")")
    }
}
