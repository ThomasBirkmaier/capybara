import Foundation
import CapybaraTraining

/// Reads the coach notebooks (issue #662) Claude keeps in the exchange folder —
/// `Coach/coach-notes.json` for the own profile and for each coached athlete — and holds them for
/// the "Coach notes" page and its card on the Plan tab. The app never writes that file.
///
/// The folder is the truth; the last copy read is kept in Application Support so the page still
/// shows when the folder can't be reached (iCloud not synced, bookmark stale). A notebook only
/// goes away when the folder is readable and the file is gone. Refreshed at launch and whenever
/// the app returns to the foreground. When the athlete last opened a page is remembered per
/// athlete (`UserDefaults`), which is what "Changed" is measured against.
///
/// Lives in the environment (created by `RootTabView`) for the app's whole lifetime.
@Observable @MainActor final class CoachNotesStore {
    /// The own profile's key; a coached athlete's is their profile id.
    static let ownKey = "own"
    static let lastSeenKeyPrefix = "coachNotes.lastSeen."

    private(set) var notebooks: [String: CoachNotes] = [:]
    /// Bumped by `markSeen`, so views that read `lastSeen` update.
    private var seenRevision = 0
    /// Keys whose file in the folder has a newer format than this build reads.
    private var newerFormat: Set<String> = []
    @ObservationIgnored private var isRefreshing = false
    /// A refresh asked for while one was running; done right after it.
    @ObservationIgnored private var pendingRefresh: (folder: URL, sources: [String: Source])?

    init() {
        #if DEBUG
        if CommandLine.arguments.contains("-seedCoachNotes") {
            notebooks = [Self.ownKey: CoachNotesSample.notes(now: Date())]
            return
        }
        #endif
        notebooks = Self.loadCache()
    }

    static func key(for profileID: UUID?) -> String {
        profileID?.uuidString ?? ownKey
    }

    /// The notebook of the own profile (`nil`) or a coached athlete; nil when there is none or it
    /// is empty.
    func notes(for profileID: UUID?) -> CoachNotes? {
        guard let notes = notebooks[Self.key(for: profileID)], !notes.isEmpty else { return nil }
        return notes
    }

    /// The folder holds a notebook of a newer format than this build reads; what `notes(for:)`
    /// returns is then the last copy this build could read, if any.
    func needsAppUpdate(for profileID: UUID?) -> Bool {
        newerFormat.contains(Self.key(for: profileID))
    }

    // MARK: - Seen

    /// The notebook's `latestChange` when its page was last opened; "Changed" is everything
    /// stamped later. A time from the file itself, never the phone's clock, so an edit that syncs
    /// in late still counts.
    func lastSeen(for profileID: UUID?) -> Date? {
        _ = seenRevision
        return UserDefaults.standard.object(forKey: Self.lastSeenKeyPrefix + Self.key(for: profileID)) as? Date
    }

    /// Remembers the notebook as it is shown now as seen. Does nothing without a notebook, so a
    /// first one that arrives later starts unmarked.
    func markSeen(for profileID: UUID?) {
        guard let notes = notes(for: profileID) else { return }
        UserDefaults.standard.set(notes.latestChange, forKey: Self.lastSeenKeyPrefix + Self.key(for: profileID))
        seenRevision += 1
    }

    // MARK: - Reading

    /// Reads every notebook from the exchange folder, off the main actor. `athleteFolders` are the
    /// coached athletes' folder names by profile id, as the last export left them; a notebook that
    /// names another athlete than the folder's (`athleteId`) is not shown. A request while a read
    /// runs is caught up right after it.
    func refresh(folder: URL, ownProfileID: UUID?, athleteFolders: [UUID: String]) {
        #if DEBUG
        if CommandLine.arguments.contains("-seedCoachNotes") { return }
        #endif
        var sources: [String: Source] = [Self.ownKey: Source(relativePath: "", athleteID: ownProfileID)]
        for (id, name) in athleteFolders {
            sources[id.uuidString] = Source(
                relativePath: InterchangeAthlete.relativePath(ofFolder: name), athleteID: id
            )
        }
        guard !isRefreshing else {
            pendingRefresh = (folder, sources)
            return
        }
        startRead(sources, in: folder)
    }

    private func startRead(_ sources: [String: Source], in folder: URL) {
        isRefreshing = true
        Task.detached(priority: .utility) { [weak self] in
            let outcomes = CoachNotesStore.read(sources, in: folder)
            await self?.apply(outcomes)
        }
    }

    /// No exchange folder is set any more: nothing to show, and no copy is kept.
    func clear() {
        #if DEBUG
        if CommandLine.arguments.contains("-seedCoachNotes") { return }
        #endif
        pendingRefresh = nil
        for key in notebooks.keys { Self.removeCache(key: key) }
        if !notebooks.isEmpty { notebooks = [:] }
        if !newerFormat.isEmpty { newerFormat = [] }
    }

    private func apply(_ outcomes: [String: ReadOutcome]) {
        isRefreshing = false
        var updated = notebooks
        var newer: Set<String> = []
        for (key, outcome) in outcomes {
            switch outcome {
            case .notes(let notes, let data):
                guard updated[key] != notes else { continue }
                updated[key] = notes
                Self.writeCache(data, key: key)
            case .missing:
                guard updated[key] != nil else { continue }
                updated[key] = nil
                Self.removeCache(key: key)
            case .newerFormat:
                newer.insert(key)
            case .unreachable:
                continue
            }
        }
        // An athlete who was deleted has no folder any more: their copy goes too.
        for key in updated.keys where outcomes[key] == nil {
            updated[key] = nil
            Self.removeCache(key: key)
            UserDefaults.standard.removeObject(forKey: Self.lastSeenKeyPrefix + key)
        }
        publish(updated, newer: newer)
    }

    /// Sets what changed and catches up on a refresh that was asked for meanwhile.
    private func publish(_ updated: [String: CoachNotes], newer: Set<String>) {
        if updated != notebooks { notebooks = updated }
        if newer != newerFormat { newerFormat = newer }
        if let (folder, sources) = pendingRefresh {
            pendingRefresh = nil
            startRead(sources, in: folder)
        }
    }

    /// Where one athlete's notebook lies and whose it has to be.
    private nonisolated struct Source: Sendable {
        var relativePath: String
        var athleteID: UUID?
    }

    private nonisolated enum ReadOutcome: Sendable {
        case notes(CoachNotes, Data)
        /// The athlete's folder is readable and holds no notebook (or one of somebody else).
        case missing
        /// A notebook of a newer format: the copy stays, the page asks for an app update.
        case newerFormat
        /// Not downloaded yet, the folder not there or not readable, or a file that isn't valid
        /// (possibly half synced): keep the copy and try again next time.
        case unreachable
    }

    private nonisolated static func read(_ sources: [String: Source], in folder: URL) -> [String: ReadOutcome] {
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        var outcomes: [String: ReadOutcome] = [:]
        for (key, source) in sources {
            let athleteFolder = source.relativePath.isEmpty
                ? folder : folder.appending(path: source.relativePath, directoryHint: .isDirectory)
            // A folder that can't be listed (not synced, renamed elsewhere, no access) says
            // nothing about the notebook in it.
            guard (try? manager.contentsOfDirectory(atPath: athleteFolder.path(percentEncoded: false))) != nil else {
                outcomes[key] = .unreachable
                continue
            }
            let file = InterchangeFolderLayout.coachNotesFile(in: athleteFolder)
            if manager.fileExists(atPath: file.path(percentEncoded: false)) {
                outcomes[key] = readFile(file, scope: folder, athleteID: source.athleteID)
                continue
            }
            // iCloud lists a file it hasn't downloaded as `.<name>.icloud`: ask for it and keep
            // the copy until the next refresh finds the real file.
            let placeholder = file.deletingLastPathComponent().appending(path: ".\(CoachNotes.fileName).icloud")
            if manager.fileExists(atPath: placeholder.path(percentEncoded: false)) {
                try? manager.startDownloadingUbiquitousItem(at: file)
                outcomes[key] = .unreachable
            } else {
                outcomes[key] = .missing
            }
        }
        return outcomes
    }

    private nonisolated static func readFile(_ file: URL, scope: URL, athleteID: UUID?) -> ReadOutcome {
        guard let data = try? ClaudeExchangeFiles.readPlan(file, scope: scope, limit: FileLimits.coachNotesBytes)
        else { return .unreachable }
        do {
            let notes = try CoachNotes.decode(data).boundedForDisplay()
            // A notebook left in a folder a new athlete of the same name took over isn't theirs.
            if let owner = notes.athleteId, let athleteID, owner != athleteID { return .missing }
            return .notes(notes, data)
        } catch CoachNotes.ReadError.unsupported {
            return .newerFormat
        } catch {
            return .unreachable
        }
    }

    // MARK: - Cache

    private nonisolated static var cacheDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "CoachNotes", directoryHint: .isDirectory)
    }

    private static func loadCache() -> [String: CoachNotes] {
        guard let directory = cacheDirectory,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
        else { return [:] }
        var notebooks: [String: CoachNotes] = [:]
        for name in names where name.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: directory.appending(path: name)),
                  let notes = try? CoachNotes.decode(data).boundedForDisplay() else { continue }
            notebooks[String(name.dropLast(".json".count))] = notes
        }
        return notebooks
    }

    private static func writeCache(_ data: Data, key: String) {
        guard let directory = cacheDirectory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appending(path: "\(key).json"), options: .atomic)
    }

    private static func removeCache(key: String) {
        guard let directory = cacheDirectory else { return }
        try? FileManager.default.removeItem(at: directory.appending(path: "\(key).json"))
    }
}

#if DEBUG
/// The notebook the DEBUG launch argument `-seedCoachNotes` shows, for simulator screenshots:
/// every section filled, with a few entries edited "today" so the "Changed" marks appear once the
/// page was opened before.
enum CoachNotesSample {
    static func notes(now: Date) -> CoachNotes {
        let earlier = now.addingTimeInterval(-30 * 86_400)
        return CoachNotes(
            updatedAt: now,
            issues: issues(now: now, earlier: earlier),
            week: CoachNotes.Week(
                days: [
                    "mon": .home, "tue": .office, "wed": .home, "thu": .office, "fri": .home,
                    "sat": .free, "sun": .free
                ],
                note: "Office days stay free or under 45 minutes.", updatedAt: now
            ),
            agreements: agreements(now: now, earlier: earlier),
            decisions: decisions(now: now, earlier: earlier),
            preferences: CoachNotes.Preferences(
                likes: ["Pause bench", "Front squat", "Long Z2 rides on Saturday"],
                avoids: ["Dips", "Good mornings"], updatedAt: earlier
            ),
            journal: journal(now: now, earlier: earlier)
        )
    }

    private static func day(_ daysAgo: Int, from now: Date) -> String {
        CoachNotes.day(from: now.addingTimeInterval(Double(-daysAgo) * 86_400))
    }

    private static func issues(now: Date, earlier: Date) -> [CoachNotes.Issue] {
        [
            CoachNotes.Issue(
                id: "left-knee", title: "Left knee", status: .limited,
                summary: "Squats up to RPE 7, no pause squats. Leg press is pain-free.",
                since: day(13, from: now), helps: "Long warm-up, slower lowering",
                check: "Again at the end of this block", recheckOn: day(-21, from: now), updatedAt: now
            ),
            CoachNotes.Issue(
                id: "right-shoulder", title: "Right shoulder", status: .watch,
                summary: "Fine at the moment. Dips stay out until it has been quiet for a full block.",
                since: day(120, from: now), updatedAt: earlier
            ),
            CoachNotes.Issue(
                id: "lower-back", title: "Lower back", status: .resolved,
                summary: "Tight after two deadlift sessions a week. Gone with one session.",
                since: day(200, from: now), resolvedOn: day(150, from: now), updatedAt: earlier
            )
        ]
    }

    /// Issue #1073: a week of the coach's journal.
    private static func journal(now: Date, earlier: Date) -> [CoachNotes.JournalEntry] {
        [
            CoachNotes.JournalEntry(
                id: "week-review", date: day(6, from: now), kind: "week",
                text: "Busy week at work, slept well. Drive is back after two flat weeks.",
                values: ["sleep": 4, "stress": 3], updatedAt: earlier
            ),
            CoachNotes.JournalEntry(
                id: "missed-tuesday", date: day(4, from: now), kind: "missed",
                text: "Tuesday's ride skipped for a late meeting, not for tiredness. Moved to Thursday.",
                updatedAt: earlier
            ),
            CoachNotes.JournalEntry(
                id: "squat-day", date: day(1, from: now), kind: "session",
                text: """
                    Squats at RPE 7 felt easy, the knee stayed quiet during and the day after. Bench top set \
                    moved faster than last week. Leg press went up 10 kg without trouble.
                    """,
                issueId: "left-knee", values: ["pain": 1], updatedAt: now
            )
        ]
    }

    private static func agreements(now: Date, earlier: Date) -> [CoachNotes.Agreement] {
        [
            CoachNotes.Agreement(
                id: "session-length", text: "Strength sessions take 60 minutes at most.", updatedAt: earlier
            ),
            CoachNotes.Agreement(
                id: "tight-weeks",
                text: "When a week gets tight, accessories go first, then the second easy ride.",
                since: day(53, from: now), updatedAt: earlier
            ),
            CoachNotes.Agreement(
                id: "no-max-tests", text: "No all-out tests. The 1RM comes from normal training sets.",
                updatedAt: earlier
            )
        ]
    }

    private static func decisions(now: Date, earlier: Date) -> [CoachNotes.Decision] {
        [
            CoachNotes.Decision(
                id: "bike-focus", date: day(0, from: now), title: "Next block builds the bike, strength holds.",
                reason: "Only 1.5 ride hours a week in the last block, bench still rising.", updatedAt: now
            ),
            CoachNotes.Decision(
                id: "two-strength-days", date: day(39, from: now), title: "Two strength days instead of three.",
                reason: "Three were planned in the last two blocks, two were done.", updatedAt: earlier
            ),
            CoachNotes.Decision(
                id: "deadlift-once", date: day(82, from: now),
                title: "Deadlift once a week, as top set plus one back-off.",
                reason: "Back was tired on ride days after two deadlift sessions.", updatedAt: earlier
            ),
            CoachNotes.Decision(
                id: "bench-twice", date: day(130, from: now), title: "Bench twice a week.",
                reason: "It moved most with two exposures.", updatedAt: earlier
            )
        ]
    }
}
#endif
