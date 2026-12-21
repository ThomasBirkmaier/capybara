import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// What the simulation itself knows to be true, kept apart from the store: every set it logged,
/// every day it finished or skipped, every ride, the tracked 1RMs and each block's frozen 1RMs.
/// The store is checked against it week after week, so anything that goes missing or changes
/// months later shows up in the week it happens.
nonisolated struct SimulationLedger {
    struct LoggedSetEntry: Equatable {
        var dayID: UUID
        var exerciseID: UUID?
        var weight: Double
        var reps: Int
        var rpe: Double?
        var durationSeconds: Double?
        var completedAt: Date?
    }

    struct RideEntry: Equatable {
        var durationSeconds: Double
        var sampleCount: Int?
        var averagePower: Double?
        var startedAt: Date?
    }

    var sets: [UUID: LoggedSetEntry] = [:]
    var days: [UUID: TrainingDayStatus] = [:]
    var rides: [UUID: RideEntry] = [:]
    /// The ridden days, oldest first.
    var rideOrder: [UUID] = []
    /// Days moved off their planned weekday (week plan, "Move to today").
    var movedDays: Set<UUID> = []
    /// Main lift → the 1RM the athlete tracks right now.
    var trackedOneRepMaxes: [UUID: Double] = [:]
    /// Block → the 1RMs frozen when it was created.
    var pins: [UUID: [UUID: Double]] = [:]
    /// The training blocks in the order they were planned.
    var blockIDs: [UUID] = []
    var activityIDs: Set<UUID> = []
    /// How often each kind of event happened, for the report.
    var events: [String: Int] = [:]
    var eventOrder: [String] = []

    mutating func count(_ event: String) {
        if events[event] == nil { eventOrder.append(event) }
        events[event, default: 0] += 1
    }
}

/// Issue #660: an invented athlete trains week after week through the package's real code —
/// plans blocks on every path the app offers, logs sets and rides, moves days, imports
/// activities — and after every week backs the store up and restores it, then trains on with
/// the restored data. Nothing here is a mock: only the clock and the dice are the simulation's.
///
/// The athlete lives in Europe/Berlin and starts in March 2025, so a 52-week run crosses both
/// clock changes and New Year. Expectations are recorded with the week they failed in.
@MainActor
final class TrainingYearSimulation {
    struct Options {
        var weeks = 52
        var seed: UInt64 = 660
        /// The Monday the first block starts on.
        var start = SimulationCalendar.day(2025, 3, 3)
        /// Back up and restore after every n-th week.
        var restoreEvery = 1
        /// Run the whole-history checks (export, training load, histories) after every n-th week.
        var analyticsEvery = 1
        /// A store file like the app's, instead of a store in memory.
        var store: URL?
    }

    /// One row of the report: the state of the store and what the work cost after `week` weeks.
    struct Checkpoint {
        var week: Int
        var blocks: Int
        var days: Int
        var sets: Int
        var activities: Int
        var snapshots: Int
        var bytes: [(label: String, count: Int)]
        var timings: [(label: String, milliseconds: Double)]
    }

    enum BlockSource {
        case form, claude, repeatForm, repeatClaude
    }

    static let weeksPerBlock = 4
    /// Every way the app has of creating a block, in turn. The repeats chain ("· 2", "· 3").
    static let rotation: [BlockSource] = [.form, .claude, .repeatForm, .repeatClaude, .repeatForm, .repeatClaude]

    let options: Options
    let profileID: UUID
    var random: SimulationRandom
    var clock: Date
    var container: ModelContainer
    var week = 0
    var ledger = SimulationLedger()
    var timings = SimulationTimings()
    var sizes: [String: Int] = [:]
    var checkpoints: [Checkpoint] = []
    /// The newest block of each lineage, the source of the next "Repeat block".
    var formLineage: UUID?
    var claudeLineage: UUID?
    /// The backup files in the athlete's folder, pruned like the app prunes them.
    var backupNames: [String] = []
    /// Every activity file in the athlete's import folder so far.
    var importFolder: [ParsedActivity] = []
    var restoreCount = 0
    /// What the athlete can really lift on day one, per main lift; it grows slowly from there.
    var capacityAtStart: [UUID: Double] = [:]
    /// Expectations that failed so far, and how often each of them (by its line) did.
    var failureCount = 0
    var failuresBySite: [String: Int] = [:]

    var context: ModelContext { container.mainContext }

    /// The default options are built here rather than as a default argument, which Swift would
    /// evaluate outside the main actor.
    convenience init() throws {
        try self.init(Options())
    }

    init(_ options: Options) throws {
        self.options = options
        random = SimulationRandom(seed: options.seed)
        clock = SimulationCalendar.at(7, on: SimulationCalendar.adding(days: -1, to: options.start))
        if let store = options.store {
            let configuration = ModelConfiguration(schema: TestSchema.all, url: store, cloudKitDatabase: .none)
            container = try ModelContainer(for: TestSchema.all, configurations: [configuration])
        } else {
            container = try TestSchema.makeContainer()
        }
        let profile = AthleteProfile()
        profile.name = "Simulated athlete"
        profile.createdAt = SimulationCalendar.adding(days: -30, to: options.start)
        profileID = profile.id
        container.mainContext.insert(profile)
        container.mainContext.saveChanges()
    }

    // MARK: - Expectations

    /// How often one expectation is written out; a broken invariant fails again every week, and
    /// the first weeks say everything. The report names how often each one failed in all.
    static let reportedFailuresPerSite = 3

    /// Records a failed expectation with the week it failed in.
    func check(
        _ condition: Bool, _ message: @autoclosure () -> String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard !condition else { return }
        failureCount += 1
        let site = "\(sourceLocation.fileID):\(sourceLocation.line)"
        failuresBySite[site, default: 0] += 1
        guard failuresBySite[site, default: 0] <= Self.reportedFailuresPerSite else { return }
        Issue.record("week \(week + 1): \(message())", sourceLocation: sourceLocation)
    }

    // MARK: - Store access

    func all<Model: PersistentModel>(_ type: Model.Type) -> [Model] {
        do {
            return try context.fetch(FetchDescriptor<Model>())
        } catch {
            check(false, "fetching \(type) failed: \(error)")
            return []
        }
    }

    var profile: AthleteProfile? { all(AthleteProfile.self).first { $0.id == profileID } }
    var exercises: [Exercise] { all(Exercise.self).filter { $0.profile?.id == profileID } }
    var snapshots: [StrengthSnapshot] { all(StrengthSnapshot.self).filter { $0.profile?.id == profileID } }
    var blocks: [TrainingBlock] { all(TrainingBlock.self).filter { $0.profile?.id == profileID } }
    /// The athlete's blocks without the "Free rides" container.
    var trainingBlocks: [TrainingBlock] { blocks.filter { !$0.holdsFreeRides } }

    /// A built-in exercise by its catalog slug.
    func exercise(_ slug: String) -> Exercise? {
        let key = ExerciseCatalog.importKey(for: slug)
        return exercises.first { $0.catalogKey == key }
    }

    var runningBlock: TrainingBlock? {
        PlanOverview.runningBlock(
            in: blocks, profileID: profileID, today: clock, calendar: SimulationCalendar.local
        )
    }

    /// What the session screen hands the store: the library and the 1RM history as they are now.
    func makeSessionContext() -> SessionContext {
        SessionContext(context: context, allMetrics: exercises, snapshots: snapshots, increment: 2.5)
    }

    // MARK: - Run

    func run() throws {
        try prepareAthlete()
        for index in 0..<options.weeks {
            week = index
            try simulateWeek()
        }
    }

    /// First launch: the built-in library, the three 1RMs and a power profile entered by hand.
    func prepareAthlete() throws {
        let athlete = try #require(profile)
        ExerciseCatalog.seedDefaults(profile: athlete, context: context)
        context.saveChanges()
        for (slug, kilograms) in [("squat", 140.0), ("bench", 100.0), ("deadlift", 180.0)] {
            let lift = try #require(exercise(slug), "the catalog has no \(slug)")
            OneRepMax.record(
                kilograms, for: lift.id, profile: athlete, snapshots: snapshots, context: context,
                calendar: SimulationCalendar.local, now: clock
            )
            ledger.trackedOneRepMaxes[lift.id] = kilograms
            // A little more than the athlete believes: the first good sets are new records.
            capacityAtStart[lift.id] = kilograms * 1.03
        }
        athlete.savePowerProfile(
            PowerProfile(
                sprintWatts: 900, anaerobicWatts: 450, mapWatts: 320, thresholdWatts: 250,
                maxHeartRate: 185, testedAt: clock, thresholdHeartRate: 168
            ),
            now: clock, calendar: SimulationCalendar.local
        )
        context.saveChanges()
        // No block exists yet: this ride lands in the "Free rides" container.
        try rideFree(name: "First spin")
    }

    func simulateWeek() throws {
        let monday = SimulationCalendar.adding(days: 7 * week, to: options.start)
        clock = SimulationCalendar.at(7, on: monday)
        if week.isMultiple(of: Self.weeksPerBlock) { try planNextBlock(startingOn: monday) }
        if week % 12 == 6 { retestThreshold() }
        if week % 5 == 2 { try moveADayWithAWeekPlan() }
        for offset in 0..<7 {
            let today = SimulationCalendar.adding(days: offset, to: monday)
            clock = SimulationCalendar.at(18, random.int(0...45), on: today)
            try trainToday()
            if offset == 2, week % 7 == 3 { try rideFree(name: "Easy spin") }
            if offset == 6 { try importWeekendRide(on: today) }
        }
        clock = SimulationCalendar.at(22, on: SimulationCalendar.adding(days: 6, to: monday))
        tidyWeek()
        try checkWeek()
    }

    /// A new FTP every twelve weeks, entered in Settings.
    func retestThreshold() {
        guard let athlete = profile, var power = athlete.powerProfile else { return }
        power.thresholdWatts = (power.thresholdWatts ?? 250) + 5
        power.testedAt = clock
        athlete.savePowerProfile(power, now: clock, calendar: SimulationCalendar.local)
        context.saveChanges()
        ledger.count("FTP retested")
    }

    /// Sunday evening: whatever of this week is still open in the running block was missed.
    func tidyWeek() {
        for block in trainingBlocks where BlockLifecycle.isOpen(block.lifecycleCandidate) {
            for day in block.allDays where day.status == .planned && day.date <= clock {
                skip(day)
            }
        }
    }

    func checkWeek() throws {
        verifyLedger()
        verifyStructure()
        let isAnalyticsWeek = (week + 1).isMultiple(of: options.analyticsEvery) || week == options.weeks - 1
        // The analytics week's export doubles as the "before" of the restore's comparison:
        // nothing changes in between, and an export build is the dearest step of the run.
        let export = isAnalyticsWeek ? try verifyAnalytics() : nil
        if (week + 1).isMultiple(of: options.restoreEvery) || week == options.weeks - 1 {
            try backUpAndRestore(exportBefore: export)
        }
        if isCheckpointWeek { checkpoints.append(makeCheckpoint()) }
    }

    /// The report gets a column after every year and after the last week.
    var isCheckpointWeek: Bool { (week + 1).isMultiple(of: 52) || week == options.weeks - 1 }

    func makeCheckpoint() -> Checkpoint {
        Checkpoint(
            week: week + 1,
            blocks: trainingBlocks.count,
            days: all(TrainingDay.self).count,
            sets: all(LoggedSet.self).count,
            activities: all(ExternalActivity.self).count,
            snapshots: snapshots.count,
            bytes: sizes.sorted { $0.key < $1.key }.map { (label: $0.key, count: $0.value) },
            timings: timings.latest
        )
    }

    // MARK: - Report

    /// How the tests were compiled. The timings of a debug build are several times those of the
    /// optimized build the app ships as, so the report says which one it measured.
    static var build: String {
        #if DEBUG
        return "debug"
        #else
        return "release"
        #endif
    }

    /// The run as Markdown: what happened, and per checkpoint how much data there was and what
    /// each kind of work cost.
    var report: String {
        var lines = ["## Simulated training: \(options.weeks) weeks, seed \(options.seed), \(Self.build) build", ""]
        lines.append("Events: " + ledger.eventOrder.map { "\($0) \(ledger.events[$0] ?? 0)" }.joined(separator: ", "))
        lines.append("Restores: \(restoreCount), failed expectations: \(failureCount)")
        for (site, count) in failuresBySite.sorted(by: { $0.key < $1.key }) {
            lines.append("- failed \(count)×: \(site)")
        }
        lines.append("")
        guard let last = checkpoints.last else { return lines.joined(separator: "\n") }
        let header = ["after week"] + checkpoints.map { String($0.week) }
        lines.append("| " + header.joined(separator: " | ") + " |")
        lines.append("|" + header.map { _ in "---" }.joined(separator: "|") + "|")
        func row(_ label: String, _ value: (Checkpoint) -> String) {
            lines.append("| " + ([label] + checkpoints.map(value)).joined(separator: " | ") + " |")
        }
        row("blocks") { String($0.blocks) }
        row("days") { String($0.days) }
        row("set rows") { String($0.sets) }
        row("imported activities") { String($0.activities) }
        row("1RM snapshots") { String($0.snapshots) }
        for (label, _) in last.bytes {
            row("\(label) (kB)") { checkpoint in
                checkpoint.bytes.first { $0.label == label }.map { String($0.count / 1_000) } ?? "–"
            }
        }
        for (label, _) in last.timings {
            row("\(label) (ms)") { checkpoint in
                checkpoint.timings.first { $0.label == label }
                    .map { String(format: "%.1f", $0.milliseconds) } ?? "–"
            }
        }
        return lines.joined(separator: "\n")
    }
}
