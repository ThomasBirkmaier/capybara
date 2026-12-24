import Foundation

/// The long-term weekly series in the Claude exchange's context file (issue #540, the last part of
/// stage 0c, #507): per main lift and for the rides, one row per week across every block, so
/// Claude sees years of progress without reading the history file.
///
/// Computed only through the package's own statistics so the app and Claude never show
/// different numbers: the e1RM is `LiftProgression.points`' `estimatedOneRM` (reliable sets only,
/// `OneRepMax.isReliableEstimate`), hard sets are `TonnageDistribution.distribution(measure:
/// .hardSets)`, and a week is one cycle — exactly as the Statistics screen counts them. A change to
/// any of these rules bumps `rulesVersion`.
nonisolated public struct InterchangeWeeklySeries: Codable, Equatable, Sendable {
    /// 1: e1RM and hard sets as of issues #503–#506; deload = cycle named "Deload" or under 60 %
    /// of the block's median planned hard sets. 2 (#516): a week's own deload mark wins; the name
    /// and volume rule only applies to unmarked weeks. 3: the median of an even number of weeks is
    /// the mean of the two middle ones, not the upper one. 4 (#734): e1RM and plan weights read
    /// the lift's personal load curve (`profile.loadCurves`) once it has one. 5 (#746): a past
    /// day's estimated FTP and MAP hold the rides of the year before, fading after 90 days, and
    /// its estimated maximum heart rate reads two years back, so ride load and IF of easy phases
    /// change. 6 (#745): the focus section's `best` of a main lift with a running estimate is
    /// the estimate's highest state, not the highest day value. 7 (#748): the focus section's
    /// `now` of the bike is the running FTP estimate's 20-minute equivalent with `nowBand` and
    /// `nowSessions` once the heart rate places it, not the best 20 minutes of six weeks. 8 (#756):
    /// a past day's estimated LTHR holds a hard ride for a year and fades by a beat a year over the
    /// next, so heart-rate zones and load of rides more than a year after a hard one change. 9
    /// (#758): a past day's estimated FTP and MAP keep 90 % of a ride's figure until it is a year
    /// old, then fade on until two years; its LTHR and maximum heart rate hold the rides of five
    /// years, each fading by a beat a year after the first; the running FTP estimate's carried
    /// value lasts two years, fading the same way, and also stands in for a line too wide. 10
    /// (#862): the catalog's strain factors are the systemic load from the rubric, so the
    /// `strain` of strength sessions changes. 11 (#1091): a later set at the same RPE carries less
    /// (the load curve's `fatigue` per set before it that day): planned weights of later rows fall,
    /// a day rated set by set measures the running estimate with every rated set (its sets
    /// together weighing about one), and the load curves learn the fatigue. A reader rereads an
    /// export of an older version with fatigue 0 and one measurement per group of equal sets.
    /// 12 (review import 5): the free rides from the Bike tab count one row per calendar week, not
    /// one row for all of them.
    /// 13 (review 56): a week's `deload: false` is kept, and a block that marks any week is no
    /// longer guessed by volume.
    public static let currentRulesVersion = 13
    /// The first rules version whose weights and estimates know the fatigue per set (#1091).
    public static let setFatigueRulesVersion = 11
    /// A week whose planned hard sets fall below this share of its block's median counts as a
    /// deload.
    public static let deloadShare = 0.6

    public var rulesVersion: Int = InterchangeWeeklySeries.currentRulesVersion
    public var columns: Columns = Columns()
    /// Main-lift exercise id → rows as in `columns.lifts`, oldest week first.
    public var lifts: [String: [[InterchangeCompactExport.Cell]]]
    /// Rows as in `columns.rides`, oldest week first; only weeks with a ridden day.
    public var rides: [[InterchangeCompactExport.Cell]]

    nonisolated public struct Columns: Codable, Equatable, Sendable {
        /// `e1rmKg`: best reliable estimate of the week (null without one); `hardSets` /
        /// `plannedHardSets`: performed and planned hard sets (RPE ≥ 7); `firstSetRpe` /
        /// `plannedRpe`: mean RPE of the first working set and of the planned top set.
        public var lifts = [
            "weekStart", "blockId", "cycleId", "deload", "e1rmKg", "hardSets", "plannedHardSets",
            "firstSetRpe", "plannedRpe"
        ]
        /// `rides`: ridden days; `minutes`, `kilojoules`: sums; `avgPower`: time-weighted mean.
        public var rides = [
            "weekStart", "blockId", "cycleId", "deload", "rides", "minutes", "kilojoules", "avgPower"
        ]

        public init() {}
    }
}

// MARK: - Splitting (issue #649)

nonisolated extension InterchangeWeeklySeries {
    /// The rows whose week starts on a date that passes `keep`; lifts left without a row drop out.
    public func weeks(where keep: (Date) -> Bool) -> InterchangeWeeklySeries {
        var copy = self
        let liftWeek = columns.lifts.firstIndex(of: "weekStart")
        copy.lifts = lifts
            .mapValues { InterchangeTrainingLoad.rows($0, dateColumn: liftWeek, keep: keep) }
            .filter { !$0.value.isEmpty }
        copy.rides = InterchangeTrainingLoad.rows(
            rides, dateColumn: columns.rides.firstIndex(of: "weekStart"), keep: keep
        )
        return copy
    }
}

// MARK: - Building

/// Reads the SwiftData graph, so main-actor like `LiftProgression` and `TonnageDistribution`.
@MainActor extension InterchangeWeeklySeries {

    /// The profile's library and 1RM snapshots, as the Statistics screen passes them.
    struct Inputs {
        let exercises: [Exercise]
        let snapshots: [StrengthSnapshot]
    }

    /// One cycle of a block — a week, as the statistics count it.
    struct Week {
        let cycle: TrainingCycle
        let days: [TrainingDay]
        let start: Date
        let blockId: UUID
        var isDeload = false
    }

    private struct Row {
        let start: Date
        let blockId: UUID
        let cells: [InterchangeCompactExport.Cell]
    }

    /// The series over `blocks` (already filtered to one profile), oldest week first. `curves`
    /// are the athlete's `LoadCurves` (issue #734).
    public static func build(
        blocks: [TrainingBlock], exercises: [Exercise], snapshots: [StrengthSnapshot],
        curves: LoadCurves = .standard
    ) -> InterchangeWeeklySeries {
        let inputs = Inputs(exercises: exercises, snapshots: snapshots)
        // Issue #702: what the record test reads is worked out once for every block and lift.
        let sources = RecordSources(snapshots: snapshots, curves: curves, testsRecords: false)
        var lifts: [String: [Row]] = [:]
        var rides: [Row] = []
        for block in blocks {
            let weeks = markDeloads(cycleWeeks(of: block), inputs: inputs)
            // Issue #702: a week's hard sets are counted once for all its lifts (by cycle id),
            // not once per lift; the count of a week reads every set of the week.
            var counts: [UUID: HardSets] = [:]
            for option in LiftProgression.oneRMOptions(in: block) {
                let points = LiftProgression.points(
                    in: block, exerciseID: option.id, allMetrics: exercises, sources: sources
                )
                for week in weeks {
                    let weekPoints = points.filter { $0.cycleID == week.cycle.id }
                    // A lift neither planned nor performed that week has no row.
                    guard !weekPoints.isEmpty else { continue }
                    let counted = counts[week.cycle.id] ?? hardSets(days: week.days, inputs: inputs)
                    counts[week.cycle.id] = counted
                    lifts[option.id.uuidString, default: []].append(
                        liftRow(option.id, week: week, points: weekPoints, hardSets: counted)
                    )
                }
            }
            rides += weeks.compactMap { rideRow($0) }
        }
        return InterchangeWeeklySeries(lifts: lifts.mapValues { sortedCells($0) }, rides: sortedCells(rides))
    }

    static func cycleWeeks(of block: TrainingBlock) -> [Week] {
        // Review import 5: the free-rides container is one cycle over any dates; its rides count
        // per calendar week (Monday first), each such week starting on its first ride.
        if block.holdsFreeRides {
            return block.sortedCycles.flatMap { cycle in
                Dictionary(grouping: cycle.sortedDays) { WeekPlan.weekStart(of: $0.date) }
                    .values
                    .compactMap { days -> Week? in
                        guard let start = days.map(\.date).min() else { return nil }
                        return Week(cycle: cycle, days: days, start: start, blockId: block.id)
                    }
                    .sorted { $0.start < $1.start }
            }
        }
        return block.sortedCycles.compactMap { cycle in
            let days = cycle.sortedDays
            guard let start = days.map(\.date).min() else { return nil }
            return Week(cycle: cycle, days: days, start: start, blockId: block.id)
        }
    }

    private static func sortedCells(_ rows: [Row]) -> [[InterchangeCompactExport.Cell]] {
        rows.sorted { ($0.start, $0.blockId.uuidString) < ($1.start, $1.blockId.uuidString) }.map(\.cells)
    }

    private static func header(_ week: Week) -> [InterchangeCompactExport.Cell] {
        [
            .string(InterchangeExportEncoder.formatDate(week.start)),
            .string(week.blockId.uuidString),
            .string(week.cycle.id.uuidString),
            .flag(week.isDeload)
        ]
    }

    /// One lift's week from its points of that week (`weekPoints`, not empty).
    private static func liftRow(
        _ exerciseId: UUID, week: Week, points weekPoints: [LiftProgression.LiftPoint], hardSets: HardSets
    ) -> Row {
        let cells = header(week) + [
            .number(weekPoints.compactMap(\.estimatedOneRM).max()),
            .number(hardSets.actual[exerciseId] ?? 0),
            .number(hardSets.planned[exerciseId] ?? 0),
            .number(mean(weekPoints.compactMap(\.firstWorkingSetRPE))),
            .number(mean(weekPoints.compactMap(\.plannedRPE)))
        ]
        return Row(start: week.start, blockId: week.blockId, cells: cells)
    }

    /// A week's performed and planned hard sets per exercise; an exercise without any has no entry.
    private struct HardSets {
        let actual: [UUID: Double]
        let planned: [UUID: Double]
    }

    /// The hard sets of every exercise over `days`, one week — the Statistics screen's hard-set
    /// distribution over just these days (one cycle = one week, so its weekly mean is the week's
    /// count).
    private static func hardSets(days: [TrainingDay], inputs: Inputs) -> HardSets {
        HardSets(
            actual: hardSets(days: days, values: .actual, inputs: inputs),
            planned: hardSets(days: days, values: .planned, inputs: inputs)
        )
    }

    private static func hardSets(
        days: [TrainingDay], values: TonnageDistribution.Values, inputs: Inputs
    ) -> [UUID: Double] {
        let result = TonnageDistribution.distribution(
            days: days, allMetrics: inputs.exercises, snapshots: inputs.snapshots,
            values: values, measure: .hardSets
        )
        // The first slice of an exercise counts, as the search through the slices found it.
        return Dictionary(
            result.exercises.map { ($0.exerciseId, $0.tonnage) }, uniquingKeysWith: { first, _ in first }
        )
    }

    /// Marks cycles flagged as deload (issue #516); unflagged ones when named like a deload, or with
    /// planned hard sets under `deloadShare` of the block's median week (among the weeks that plan
    /// any hard set; a week without one is never a deload by volume).
    static func markDeloads(_ weeks: [Week], inputs: Inputs) -> [Week] {
        let planned = weeks.map { week in
            TonnageDistribution.distribution(
                days: week.days, allMetrics: inputs.exercises, snapshots: inputs.snapshots,
                values: .planned, measure: .hardSets
            ).total
        }
        let median = Self.median(planned.filter { $0 > 0 })
        // Review 56: a block whose plan marks any week says which weeks are deloads; its unmarked
        // weeks (appended later) are guessed by name only, never by a light volume.
        let isMarkedBlock = weeks.contains { $0.cycle.isDeload != nil }
        return zip(weeks, planned).map { week, hard in
            var marked = week
            // Issue #516: a week marked in the plan says so itself; only unmarked (older) weeks
            // are guessed from their name or their light volume.
            if let flagged = week.cycle.isDeload {
                marked.isDeload = flagged
                return marked
            }
            let named = week.cycle.name.localizedCaseInsensitiveContains("deload")
            let light = !isMarkedBlock && median > 0 && hard > 0 && hard < median * deloadShare
            marked.isDeload = named || light
            return marked
        }
    }

    /// The median of `values`, for an even count the mean of the two middle ones; 0 without any.
    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// The week's ridden days; nil without one. Read from the stored results, which carry the
    /// same duration, work and average power as the exported ones (`InterchangeRidePlan.result`)
    /// without unpacking and analysing each recording a second time per export (issue #678).
    private static func rideRow(_ week: Week) -> Row? {
        let results = week.days
            .filter { $0.isCycling && $0.status == .completed }
            .compactMap(\.rideResult)
        guard !results.isEmpty else { return nil }
        let seconds = results.reduce(0) { $0 + $1.durationSeconds }
        let kilojoules = results.compactMap(\.kilojoules)
        let powered = results.filter { $0.avgPower != nil }
        let poweredSeconds = powered.reduce(0) { $0 + $1.durationSeconds }
        let avgPower = poweredSeconds > 0
            ? powered.reduce(0) { $0 + ($1.avgPower ?? 0) * $1.durationSeconds } / poweredSeconds
            : nil
        let cells = header(week) + [
            .int(results.count),
            .number((seconds / 60).rounded()),
            .number(kilojoules.isEmpty ? nil : kilojoules.reduce(0, +).rounded()),
            .number(avgPower?.rounded())
        ]
        return Row(start: week.start, blockId: week.blockId, cells: cells)
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}
