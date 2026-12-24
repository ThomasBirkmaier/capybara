import Foundation
import SwiftData

/// An activity already in the app, as the duplicate check sees it (issue #592): an imported one,
/// or a session trained in Capybara (which may have gone to Strava as a FIT file and now comes
/// back in the archive).
nonisolated public struct KnownActivity: Equatable, Sendable {
    public var start: Date
    /// nil when unknown; then the start alone decides.
    public var durationSeconds: Double?
    /// Strava's id for an imported activity; empty otherwise.
    public var externalID: String
    /// The `ExternalActivity` it is, for an imported one (issue #593: a second import can add
    /// its left/right balance); nil for a session trained in Capybara.
    public var activityID: UUID?
    /// nil when unknown; then any sport matches.
    public var sport: ActivitySport?
    /// Issue #1116: a ride ticked off by hand without a recording (`TrainingDay.isHandLoggedRide`),
    /// whose time is only its day: an imported ride of that day is it (`HandLoggedRide`).
    public var isHandLoggedRide: Bool

    public init(
        start: Date, durationSeconds: Double?, externalID: String = "", activityID: UUID? = nil,
        sport: ActivitySport? = nil, isHandLoggedRide: Bool = false
    ) {
        self.start = start
        self.durationSeconds = durationSeconds
        self.externalID = externalID
        self.activityID = activityID
        self.sport = sport
        self.isHandLoggedRide = isHandLoggedRide
    }
}

/// What a second import adds to an activity already imported, read again from the same file:
/// the left/right balance the first import didn't read (issue #593, the whole series is
/// replaced), and the name and description from Strava's `activities.csv` when the first import
/// didn't have it (issue #622). nil leaves a field as it is.
nonisolated public struct ActivityRefresh: Equatable, Sendable {
    public var activityID: UUID
    public var seriesData: Data?
    public var name: String?
    public var notes: String?
    /// The sport of the file the name comes from; a name only goes to an activity of that sport.
    public var sport: ActivitySport?

    public init(
        activityID: UUID, seriesData: Data? = nil, name: String? = nil, notes: String? = nil,
        sport: ActivitySport? = nil
    ) {
        self.activityID = activityID
        self.seriesData = seriesData
        self.name = name
        self.notes = notes
        self.sport = sport
    }

    /// Whether it changes nothing.
    public var isEmpty: Bool { seriesData == nil && name == nil && notes == nil }

    /// Takes over what `other` has and this one lacks.
    mutating func fillGaps(from other: ActivityRefresh) {
        seriesData = seriesData ?? other.seriesData
        if name == nil, notes == nil {
            name = other.name
            notes = other.notes
            sport = other.sport
        }
    }
}

/// A file the import couldn't read, and why.
nonisolated public struct ActivityImportFailure: Equatable, Sendable {
    public var fileName: String
    public var reason: String

    public init(fileName: String, reason: String) {
        self.fileName = fileName
        self.reason = reason
    }
}

/// What an import would do (issue #592), shown before anything is saved.
nonisolated public struct ActivityImportPreview: Equatable, Sendable {
    /// The activities to add, oldest first.
    public var toImport: [ParsedActivity]
    /// Found, but already in the app (or twice in the files).
    public var duplicateCount: Int
    public var failures: [ActivityImportFailure]
    /// Rows of Strava's `activities.csv` without a file (entered by hand on Strava).
    public var withoutFileCount: Int
    /// Among the duplicates: imported activities whose file has a left/right balance (issue
    /// #593) or a name or description (issue #622). `ActivityImport.preview` lists every such
    /// match; `neededRefreshes` keeps only what the stored activity lacks.
    public var toRefresh: [ActivityRefresh] = []
    /// A folder was read that has no Strava `activities.csv`, so names and descriptions are
    /// missing (issue #622): most likely the archive's `activities` subfolder was chosen.
    public var lacksArchiveIndex = false

    /// How many of `toRefresh` get their left/right balance.
    public var balanceRefreshCount: Int { toRefresh.filter { $0.seriesData != nil }.count }
    /// How many of `toRefresh` get their name or description.
    public var nameRefreshCount: Int { toRefresh.filter { $0.name != nil || $0.notes != nil }.count }

    /// Whether confirming would change anything.
    public var hasChanges: Bool { !toImport.isEmpty || !toRefresh.isEmpty }

    /// How many of `toImport` each sport has, most first.
    public var countsBySport: [(sport: ActivitySport, count: Int)] {
        Dictionary(grouping: toImport, by: \.sport)
            .map { (sport: $0.key, count: $0.value.count) }
            .sorted { ($0.count, $1.sport.rawValue) > ($1.count, $0.sport.rawValue) }
    }

    public var firstStart: Date? { toImport.first?.start }
    public var lastStart: Date? { toImport.last?.start }
}

/// Decides what to import and puts it into the store (issue #592).
///
/// Duplicates: an activity of a matching sport (`isSameSport`) and a similar duration
/// (`isSimilarDuration`) is the same activity when its start lies within `startTolerance` of a
/// known one, or when the two overlap for at least `minimumOverlapShare` of the shorter one and
/// both sports are known, as is one with the same Strava id. That catches a second import of the
/// same archive, an activity in two files, a Capybara session that went to Strava and comes back
/// in the archive, and a ride recorded twice side by side (the KICKR in Capybara, the Edge
/// started a few minutes earlier). Without a duration on either side only the start decides.
public enum ActivityImport {
    /// Devices and Strava round start times differently; two minutes covers that.
    nonisolated public static let startTolerance: TimeInterval = 120

    /// Two recordings of a similar length that share this much of the shorter one's time are one
    /// activity: one athlete can't do two sessions at once.
    nonisolated public static let minimumOverlapShare = 0.5

    /// Durations within 10 minutes or 20 % of the longer one: a recording started late or
    /// stopped early still matches, a different session on the same morning doesn't.
    nonisolated public static func isSimilarDuration(_ first: Double?, _ second: Double?) -> Bool {
        guard let first, let second, first > 0, second > 0 else { return true }
        return abs(first - second) <= max(600, 0.2 * max(first, second))
    }

    /// Whether two sports can be the same activity: equal, both cycling (an indoor ride Strava
    /// calls a ride), or, unless `strict`, one of them unknown or `.other`.
    nonisolated public static func isSameSport(
        _ first: ActivitySport?, _ second: ActivitySport?, strict: Bool = false
    ) -> Bool {
        guard let first, let second, first != .other, second != .other else { return !strict }
        return first == second || (first.isCycling && second.isCycling)
    }

    nonisolated public static func isSame(_ activity: ParsedActivity, as known: KnownActivity) -> Bool {
        // Issue #1116: a ride logged by hand is the imported ride of its day.
        if known.isHandLoggedRide {
            return HandLoggedRide.isSame(
                known, start: activity.start, seconds: activity.elapsedSeconds, sport: activity.sport
            )
        }
        if isSameRecording(activity, as: known) { return true }
        // Overlap only between known sports: an untyped "workout" during a ride stays its own.
        return isSameSport(activity.sport, known.sport, strict: true)
            && isSimilarDuration(activity.elapsedSeconds, known.durationSeconds)
            && overlaps(
                start: activity.start, seconds: activity.elapsedSeconds,
                otherStart: known.start, otherSeconds: known.durationSeconds
            )
    }

    /// The same Strava id, or the same start (within `startTolerance`) of a similar activity:
    /// a copy of the very recording, whose series lines up with the known one's start.
    nonisolated static func isSameRecording(_ activity: ParsedActivity, as known: KnownActivity) -> Bool {
        if !activity.externalID.isEmpty, activity.externalID == known.externalID { return true }
        return isSameSport(activity.sport, known.sport)
            && isSimilarDuration(activity.elapsedSeconds, known.durationSeconds)
            && abs(activity.start.timeIntervalSince(known.start)) <= startTolerance
    }

    /// Whether the two windows share at least `minimumOverlapShare` of the shorter one; false
    /// without both lengths.
    nonisolated static func overlaps(start: Date, seconds: Double?, otherStart: Date, otherSeconds: Double?) -> Bool {
        guard let seconds, let otherSeconds, seconds > 0, otherSeconds > 0 else { return false }
        let end = start.addingTimeInterval(seconds)
        let otherEnd = otherStart.addingTimeInterval(otherSeconds)
        let shared = min(end, otherEnd).timeIntervalSince(max(start, otherStart))
        return shared >= minimumOverlapShare * min(seconds, otherSeconds)
    }

    /// The preview for `parsed` against what the app already has.
    nonisolated public static func preview(
        _ parsed: [ParsedActivity], failures: [ActivityImportFailure] = [], withoutFileCount: Int = 0,
        known: [KnownActivity]
    ) -> ActivityImportPreview {
        // Issue #1116: rides logged by hand are matched by their day, apart from the others.
        var logged = known.filter(\.isHandLoggedRide)
        var known = known.filter { !$0.isHandLoggedRide }.sorted { $0.start < $1.start }
        var longest = known.compactMap(\.durationSeconds).max() ?? 0
        var toImport: [ParsedActivity] = []
        var toRefresh: [ActivityRefresh] = []
        var duplicates = 0
        for activity in parsed.sorted(by: { $0.start < $1.start }) {
            if let match = knownMatch(activity, in: known, logged: logged, longest: longest) {
                duplicates += 1
                // Issue #1116: a ride logged by hand is one ride: a second import that day is new.
                if match.isHandLoggedRide, let index = logged.firstIndex(of: match) { logged.remove(at: index) }
                // Only a copy of the same recording can refresh it: a parallel one (another device,
                // started minutes apart) has its series on another clock.
                if let id = match.activityID, isSameRecording(activity, as: match) {
                    let refresh = refreshCandidate(activity, for: id)
                    if let index = toRefresh.firstIndex(where: { $0.activityID == id }) {
                        toRefresh[index].fillGaps(from: refresh)
                    } else if !refresh.isEmpty {
                        toRefresh.append(refresh)
                    }
                }
                continue
            }
            toImport.append(activity)
            let entry = KnownActivity(
                start: activity.start, durationSeconds: activity.elapsedSeconds, externalID: activity.externalID,
                sport: activity.sport
            )
            known.insert(entry, at: known.firstIndex { $0.start > activity.start } ?? known.count)
            longest = max(longest, activity.elapsedSeconds)
        }
        return ActivityImportPreview(
            toImport: toImport, duplicateCount: duplicates,
            failures: failures.sorted { $0.fileName < $1.fileName }, withoutFileCount: withoutFileCount,
            toRefresh: toRefresh
        )
    }

    /// What `activity`, a duplicate of the imported activity `id`, could add to it.
    nonisolated private static func refreshCandidate(_ activity: ParsedActivity, for id: UUID) -> ActivityRefresh {
        let name = activity.name.isEmpty ? nil : activity.name
        let notes = activity.notes.isEmpty ? nil : activity.notes
        return ActivityRefresh(
            activityID: id, seriesData: activity.hasBalance ? activity.seriesData : nil, name: name, notes: notes,
            sport: name == nil && notes == nil ? nil : activity.sport
        )
    }

    /// The one of `known` (sorted by start) that `activity` matches: by Strava id anywhere, else
    /// by time, the one starting nearest to it first; nil when it is new. Only those starting
    /// between `longest` (the longest known duration) before it and its end can overlap it, so
    /// the search stays within that window.
    ///
    /// Issue #1116: `logged` are the rides logged by hand, which lie anywhere on their day.
    nonisolated private static func knownMatch(
        _ activity: ParsedActivity, in known: [KnownActivity], logged: [KnownActivity], longest: Double
    ) -> KnownActivity? {
        if !activity.externalID.isEmpty, let match = known.first(where: { $0.externalID == activity.externalID }) {
            return match
        }
        // Issue #1116: a ride logged by hand lies anywhere on its day, outside the window below.
        let gap = { (known: KnownActivity) in abs((known.durationSeconds ?? 0) - activity.elapsedSeconds) }
        if let logged = logged.filter({ isSame(activity, as: $0) }).min(by: { gap($0) < gap($1) }) {
            return logged
        }
        let earliest = activity.start.addingTimeInterval(-(max(longest, 0) + startTolerance))
        let latest = activity.start.addingTimeInterval(max(activity.elapsedSeconds, 0) + startTolerance)
        let begin = known.partitioningIndex { $0.start >= earliest }
        let end = known.partitioningIndex { $0.start > latest }
        guard begin < end else { return nil }
        return known[begin..<end]
            .filter { isSame(activity, as: $0) }
            .min { abs($0.start.timeIntervalSince(activity.start)) < abs($1.start.timeIntervalSince(activity.start)) }
    }

    /// The refreshes of `candidates` (`ActivityImportPreview.toRefresh`) still needed, cut down
    /// to what the stored activity lacks: a series only for a ride whose series has no balance
    /// yet, a name or description only where the stored one is empty (one typed in the app is
    /// never overwritten; issue #622). A match by time can be another sport on the same
    /// morning; that one keeps what it has. A series written before #593 (version 1) can't hold
    /// a balance and isn't decoded; a newer one is decoded without filling the model's cache, so
    /// importing a whole archive again doesn't keep every ride decoded.
    public static func neededRefreshes(
        _ candidates: [ActivityRefresh], in context: ModelContext
    ) throws -> [ActivityRefresh] {
        guard !candidates.isEmpty else { return [] }
        let ids = Set(candidates.map(\.activityID))
        let stored = try context.fetch(FetchDescriptor<ExternalActivity>()).filter { ids.contains($0.id) }
        let activities = Dictionary(stored.map { ($0.id, $0) }) { first, _ in first }
        return candidates.compactMap { candidate in
            guard let activity = activities[candidate.activityID] else { return nil }
            var needed = ActivityRefresh(activityID: candidate.activityID)
            if candidate.seriesData != nil, lacksBalance(activity) { needed.seriesData = candidate.seriesData }
            if candidate.sport == nil || candidate.sport == activity.sport {
                if activity.name.isEmpty { needed.name = candidate.name }
                if activity.notes.isEmpty { needed.notes = candidate.notes }
            }
            return needed.isEmpty ? nil : needed
        }
    }

    /// Whether `activity` is a ride whose stored series has no left/right balance.
    private static func lacksBalance(_ activity: ExternalActivity) -> Bool {
        guard activity.sport.isCycling else { return false }
        guard let data = activity.seriesData, let version = data.first, version >= ActivitySeries.version else {
            return true
        }
        return ActivitySeries(data: data)?.hasBalance != true
    }

    /// What the app already holds: every imported activity, and every finished session of the
    /// athlete's own training with a known start (coached athletes' sessions never count, even
    /// when trained side by side).
    public static func knownActivities(in context: ModelContext) throws -> [KnownActivity] {
        let imported = try context.fetch(FetchDescriptor<ExternalActivity>()).map {
            KnownActivity(
                start: $0.startDate, durationSeconds: $0.elapsedSeconds, externalID: $0.externalID, activityID: $0.id,
                sport: $0.sport
            )
        }
        let trained = try context.fetch(FetchDescriptor<TrainingDay>())
            .filter { $0.status == .completed && RideHistory.isOwnTraining($0) }
            .compactMap { knownActivity($0) }
        return imported + trained
    }

    /// A finished day's start and length: the ride's own window, else the session's start
    /// (`CalendarEventWindow.resolvedStart`) to its last logged set or its duration.
    static func knownActivity(_ day: TrainingDay) -> KnownActivity? {
        if let result = day.rideResult {
            return KnownActivity(
                start: result.startedAt,
                durationSeconds: max(result.durationSeconds, result.finishedAt.timeIntervalSince(result.startedAt)),
                sport: .indoorRide, isHandLoggedRide: day.isHandLoggedRide
            )
        }
        guard let start = CalendarEventWindow.resolvedStart(
            startedAt: day.startedAt, latestCompletedAt: day.latestCompletedAt, durationSeconds: day.durationSeconds
        ) else { return nil }
        let duration = day.latestCompletedAt.map { $0.timeIntervalSince(start) } ?? day.durationSeconds
        return KnownActivity(start: start, durationSeconds: duration, sport: day.isCycling ? .indoorRide : .strength)
    }

    /// Inserts `activities`, gives the activities of `refreshes` their new series (issue #593)
    /// and names and descriptions (issue #622), and saves once: all of it or, when the save
    /// fails, nothing (rolled back, the error rethrown); what was still waiting to be saved stays.
    /// A refresh for an activity no longer in the store is skipped.
    @discardableResult
    public static func insert(
        _ activities: [ParsedActivity], refreshing refreshes: [ActivityRefresh] = [],
        into context: ModelContext, importedAt: Date = Date()
    ) throws -> [ExternalActivity] {
        try insert(activities, refreshing: refreshes, into: context, importedAt: importedAt) { try $0.save() }
    }

    static func insert(
        _ activities: [ParsedActivity], refreshing refreshes: [ActivityRefresh] = [],
        into context: ModelContext, importedAt: Date = Date(), save: (ModelContext) throws -> Void
    ) throws -> [ExternalActivity] {
        try context.allOrNothing(save: save) {
            try add(activities, refreshing: refreshes, into: context, importedAt: importedAt)
        }
    }

    private static func add(
        _ activities: [ParsedActivity], refreshing refreshes: [ActivityRefresh],
        into context: ModelContext, importedAt: Date
    ) throws -> [ExternalActivity] {
        if !refreshes.isEmpty {
            let byID = Dictionary(refreshes.map { ($0.activityID, $0) }) { first, _ in first }
            for activity in try context.fetch(FetchDescriptor<ExternalActivity>()) {
                guard let refresh = byID[activity.id] else { continue }
                if let data = refresh.seriesData {
                    activity.replaceSeries(data)
                    activity.seriesMissing = false
                }
                if let name = refresh.name { activity.name = name }
                if let notes = refresh.notes { activity.notes = notes }
            }
        }
        let models = activities.map { activity -> ExternalActivity in
            let model = ExternalActivity()
            model.source = activity.source
            model.fileFormat = activity.fileFormat
            model.sport = activity.sport
            model.name = activity.name
            model.notes = activity.notes
            model.startDate = activity.start
            model.elapsedSeconds = activity.elapsedSeconds
            model.movingSeconds = activity.movingSeconds
            model.distanceMeters = activity.distanceMeters
            model.ascentMeters = activity.ascentMeters
            model.averagePower = activity.averagePower
            model.maxPower = activity.maxPower
            model.averageHeartRate = activity.averageHeartRate
            model.maxHeartRate = activity.maxHeartRate
            model.averageCadence = activity.averageCadence
            model.calories = activity.calories
            model.sourceFileName = activity.sourceFileName
            model.externalID = activity.externalID
            model.importedAt = importedAt
            model.replaceSeries(activity.seriesData)
            context.insert(model)
            return model
        }
        return models
    }
}

extension Array {
    /// The first index whose element satisfies `belongs`, for an array partitioned so that all
    /// elements that don't come first (binary search); `count` when none does.
    nonisolated func partitioningIndex(where belongs: (Element) -> Bool) -> Int {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if belongs(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
