import CryptoKit
import Foundation
import SwiftData
import UIKit
import UniformTypeIdentifiers
import CapybaraTraining

extension UTType {
    /// The exported `.capyplan` document type (issue #442) — a `capybara.plan` JSON file. Declared
    /// in `CapybaraIOS-Support/Info.plist` (`UTExportedTypeDeclarations`), which also registers
    /// Capybara as its owner so "Open in Capybara" appears in the Claude app, Files and AirDrop.
    static let capybaraPlan = UTType(exportedAs: "com.thomasbirkmaier.capybara-ios.plan", conformingTo: .json)
}

/// One plan offered for import (issue #442): where it came from and the validator's verdict.
struct PendingClaudePlan: Identifiable {
    enum Source: Equatable {
        /// A file in the exchange folder, by its path relative to it (`Plans/…`, or
        /// `Athletes/<folder>/Plans/…` for a coached athlete, issue #579) — moved to `Imported/` or
        /// `Rejected/` next to it afterwards.
        case folder(path: String)
        /// A file opened in Capybara or picked with "Import plan…" — never moved.
        case file
        case clipboard
    }

    enum Verdict {
        case ready(InterchangeValidatedPlan, InterchangePlanSummary)
        /// Issue #518: a week plan for the running block — moves days and sets notes.
        case weekReady(InterchangeValidatedWeekPlan)
        /// Issue #590: past training from the athlete's old records — becomes closed blocks.
        case historyReady(InterchangeValidatedHistory, InterchangeHistorySummary)
        /// Issue #589: the sets of a hand-filled weekly sheet — fills open days of one week.
        case logReady(InterchangeValidatedTrainingLog)
        /// Issue #658: the athlete's focus per main lift and the bike — becomes the current focus.
        case focusReady(InterchangeValidatedFocus)
        /// Issue #762: a revision of the running block — changes only its open days.
        case revisionReady(InterchangeValidatedBlockRevision)
        case rejected(errors: [InterchangePlanIssue], warnings: [InterchangePlanIssue])
    }

    /// Issue #579: whose plan it was checked as and is imported for.
    struct Target: Equatable {
        var profileID: UUID
        /// The coached athlete's name; nil for the own profile.
        var coachedName: String?

        /// The coached athlete's profile id; nil for the own profile.
        var coachedAthleteID: UUID? { coachedName == nil ? nil : profileID }

        @MainActor
        init(_ profile: AthleteProfile) {
            profileID = profile.id
            coachedName = profile.isCoachedAthlete ? profile.name : nil
        }
    }

    let id = UUID()
    let fileName: String
    let source: Source
    /// nil only when no profile could be found at all (the plan is rejected then).
    let target: Target?
    let verdict: Verdict
    /// Review M4: SHA-256 of the file's bytes, remembered once it is imported.
    var contentHash = ""
    /// Review M4: when this exact file was imported before, if it was.
    var importedBefore: Date?

    /// The error report handed back to Claude ("Copy errors", `<file>.errors.txt`).
    var report: String {
        switch verdict {
        case .ready(let validated, _):
            InterchangePlanIssue.report(errors: [], warnings: validated.warnings)
        case .weekReady(let validated):
            InterchangePlanIssue.report(errors: [], warnings: validated.warnings)
        case .historyReady(let validated, _):
            InterchangePlanIssue.report(errors: [], warnings: validated.warnings)
        case .logReady(let validated):
            InterchangePlanIssue.report(errors: [], warnings: validated.warnings)
        case .focusReady(let validated):
            InterchangePlanIssue.report(errors: [], warnings: validated.warnings)
        case .revisionReady(let validated):
            InterchangePlanIssue.report(errors: [], warnings: validated.warnings)
        case .rejected(let errors, let warnings):
            InterchangePlanIssue.report(errors: errors, warnings: warnings)
        }
    }
}

/// Plan import (issue #442): three ways in — the exchange folder (scanned on foreground, when
/// Settings › Claude exchange appears and when Today is pulled down, #729), a `.capyplan` opened
/// in Capybara, and the clipboard — all ending in the same `ClaudePlanImportSheet`. One plan is
/// offered at a time. Validation and the import itself are the package's
/// `InterchangePlanValidator`/`InterchangePlanImporter`; this extension only moves bytes and
/// files. Issue #579: a plan in a coached athlete's folder `Athletes/<folder>/Plans/` is checked
/// against and imported for that athlete; an opened or pasted plan for the athlete its
/// `athleteId` names (the own profile without one).
extension ClaudeExchangeController {
    // MARK: - Ways in

    /// Looks for `*.capyplan` / `*.capyplan.json` in the exchange folder and offers the first one
    /// (by name) that reads and parses. Listing and reading run off the main actor
    /// (`ClaudeExchangeFiles`). A file that can't be read or isn't (complete) JSON — e.g. still
    /// being written or synced — is skipped for now, not rejected, and never blocks later files.
    /// `returningToForeground` (a real return from the background) retries skipped files and
    /// re-offers plans discarded earlier in this run. Returns the running scan (also one already
    /// under way), so `refreshPlans` can wait for it.
    @discardableResult
    func scanForPlans(returningToForeground: Bool = false) -> Task<Void, Never>? {
        guard isEnabled else { return nil }
        if returningToForeground {
            planFiles.returnToForeground()
        }
        if isScanningForPlans { return planScan }
        guard pendingPlan == nil, let folder = resolveFolder(),
              let targets = try? planFolderTargets() else { return nil }
        isScanningForPlans = true
        let directories = targets.map(\.directory)
        let scan = Task { [weak self] in
            let paths = await Task.detached(priority: .utility) {
                (try? ClaudeExchangeFiles.planFilePaths(in: folder, directories: directories)) ?? []
            }.value
            await self?.offerFirstReadablePlan(of: paths, in: folder, targets: targets)
        }
        planScan = scan
        return scan
    }

    /// Issue #729, pulling down on Today: looks into the exchange folder right now, as on a return
    /// from the background (plans set aside earlier and files that were still syncing count
    /// again), and returns once the scan is done — with the first new plan's import sheet up, or
    /// with nothing new. The rest of a batch follows one by one through `offerNextPlanIfWaiting`.
    func refreshPlans() async {
        await scanForPlans(returningToForeground: true)?.value
    }

    /// The folders plans are looked for in (relative to the exchange folder) and whose plans they
    /// hold: `Plans/` for the own profile, `Athletes/<folder>/Plans` for each coached athlete.
    private func planFolderTargets() throws -> [(directory: String, target: PendingClaudePlan.Target)] {
        let profiles = try container.mainContext.fetch(FetchDescriptor<AthleteProfile>())
        guard let own = profiles.ownProfile else { throw ExchangeError.noProfile }
        let coached = profiles.coachedAthletes
        let folders = InterchangeAthlete.folderNames(for: coached.map { InterchangeAthlete($0) })
        let plans = InterchangeFolderLayout.plansDirectory
        return [(directory: plans, target: PendingClaudePlan.Target(own))] + coached.compactMap { profile in
            folders[profile.id].map {
                (
                    directory: "\(InterchangeAthlete.relativePath(ofFolder: $0))/\(plans)",
                    target: PendingClaudePlan.Target(profile)
                )
            }
        }
    }

    /// Reads the candidates one by one (off the main actor) until one parses; offers it.
    private func offerFirstReadablePlan(
        of paths: [String], in folder: URL, targets: [(directory: String, target: PendingClaudePlan.Target)]
    ) async {
        defer {
            isScanningForPlans = false
            planScan = nil
        }
        for path in paths {
            guard pendingPlan == nil else { return }
            guard planFiles.mayRead(path) else { continue }
            let directory = (path as NSString).deletingLastPathComponent
            guard let target = targets.first(where: { $0.directory == directory })?.target else { continue }
            let outcome = await Task.detached(priority: .utility) {
                Result { try ClaudeExchangeFiles.readPlanFile(folder.appending(path: path), scope: folder) }
            }.value
            if case .failure(let error as FileLimits.TooLarge) = outcome {
                // Issue #892: never read; set aside with the reason, so it isn't tried at every launch.
                planFiles.settle(path, contentHash: nil)
                lastError = error.localizedDescription
                moveFolderPlan(at: path, to: InterchangeFolderLayout.rejectedDirectory, errorsReport: lastError)
                continue
            }
            guard case .success(let data) = outcome else {
                planFiles.markUnreadable(path)
                continue
            }
            // Review import 1: a file of the same name with other content is a new plan.
            guard planFiles.offers(path, contentHash: Self.contentHash(of: data)) else { continue }
            let name = (path as NSString).lastPathComponent
            let pending = evaluate(data, fileName: name, source: .folder(path: path), target: target)
            if case .rejected(let errors, _) = pending.verdict {
                // Not (complete) JSON: maybe mid-sync — retry later instead of rejecting.
                if errors.contains(where: { $0.code == .unreadableFile }) {
                    planFiles.markUnreadable(path)
                    continue
                }
                planFiles.settle(path, contentHash: pending.contentHash)
                moveFolderPlan(at: path, to: InterchangeFolderLayout.rejectedDirectory, errorsReport: pending.report)
            }
            guard pendingPlan == nil else { return }
            pendingPlan = pending
            return
        }
    }

    /// Called once the import sheet is gone: after an import or a rejected plan, offers the next
    /// plan file waiting in the folder (a batch comes in one after another). After a discard the
    /// remaining files wait for the next foreground, as before.
    func offerNextPlanIfWaiting() {
        guard offersNextPlan else { return }
        offersNextPlan = false
        scanForPlans()
    }

    /// A `.capyplan` handed to the app ("Open in Capybara", `.onOpenURL`) or picked with
    /// "Import plan…". Replaces a plan currently on offer — the athlete asked for this one.
    func openPlanFile(_ url: URL) {
        guard isEnabled else { return }
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try ClaudeExchangeFiles.readPlanFile(url, scope: nil) }
            }.value
            self?.offerOpenedPlan(outcome, url: url)
        }
    }

    /// "Paste from clipboard" — on iPhone Claude can simply print the plan as text. Read only on
    /// this explicit tap.
    func pastePlanFromClipboard() {
        guard isEnabled else { return }
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            lastError = ExchangeError.emptyClipboard.errorDescription
            return
        }
        importError = nil
        lastError = nil
        pendingPlan = evaluate(
            Data(text.utf8), fileName: String(localized: "Clipboard"), source: .clipboard, target: nil
        )
    }

    private func offerOpenedPlan(_ outcome: Result<Data, any Error>, url: URL) {
        switch outcome {
        case .failure(let error):
            lastError = String(localized: "The plan couldn't be read: \(error.localizedDescription)")
        case .success(let data):
            importError = nil
            pendingPlan = evaluate(data, fileName: url.lastPathComponent, source: .file, target: nil)
        }
        InboxCopies.remove(url)
    }

    // MARK: - Decisions

    /// "Create block": imports the pending plan in one save. Returns the new block's id, or `nil`
    /// (with `importError` set) when nothing was created.
    func importPendingPlan() -> UUID? {
        guard let pending = pendingPlan, case .ready(let validated, _) = pending.verdict else { return nil }
        let blockID: UUID
        do {
            // The import builds and saves in its own context (never rolling back the main one);
            // the Planning tab's `@Query` picks the block up, and navigation goes by id.
            let profile = try importProfile(for: pending)
            blockID = try InterchangePlanImporter.importPlan(validated, profileID: profile.id, container: container)
        } catch {
            importError = error.localizedDescription
            return nil
        }
        settle(pending)
        return blockID
    }

    /// Issue #720, "Update block": writes the pending plan into the block it replaces, in one save.
    /// The importer checks again that the block hasn't begun and that none of its sessions holds
    /// the stopwatch or the ride slot; otherwise nothing changes (`importError`). Returns the
    /// block's id, or `nil`.
    func replaceWithPendingPlan(_ planID: PendingClaudePlan.ID) -> UUID? {
        guard let pending = pendingPlan, pending.id == planID, case .ready(let validated, _) = pending.verdict,
              let replacement = validated.replacement else { return nil }
        let replaced: InterchangePlanImporter.Replaced
        do {
            let profile = try importProfile(for: pending)
            replaced = try InterchangePlanImporter.replaceBlock(
                replacement.blockId, with: validated, profileID: profile.id, sessionDayIDs: Self.sessionDayIDs(),
                container: container
            )
        } catch {
            importError = error.localizedDescription
            return nil
        }
        calendarEventsToRemove += replaced.removedCalendarEvents
        settle(pending)
        return replaced.blockID
    }

    /// Issue #720: whether the pending plan may still replace its block, checked before the
    /// block's screens close; otherwise `importError` says why and nothing happens.
    func pendingReplacementIsPossible(_ planID: PendingClaudePlan.ID) -> Bool {
        guard let pending = pendingPlan, pending.id == planID, case .ready(let validated, _) = pending.verdict,
              let replacement = validated.replacement else { return false }
        do {
            let blockID = replacement.blockId
            let descriptor = FetchDescriptor<TrainingBlock>(predicate: #Predicate { $0.id == blockID })
            guard let block = try container.mainContext.fetch(descriptor).first else {
                throw InterchangePlanImporter.ImportError.blockMissing
            }
            try InterchangePlanImporter.requireReplaceable(block, sessionDayIDs: Self.sessionDayIDs())
            importError = nil
            return true
        } catch {
            importError = error.localizedDescription
            return false
        }
    }

    /// Issue #762, "Apply": writes the pending revision into the running block. The importer checks
    /// the whole revision again against the store first, so a day trained, edited or started since
    /// the preview rejects it (`importError`) and nothing is written. The calendar events of removed
    /// days are handed to the caller like a replaced block's. Returns the block's id, or `nil`.
    func applyPendingRevision(_ planID: PendingClaudePlan.ID) -> UUID? {
        guard let pending = pendingPlan, pending.id == planID, case .revisionReady(let validated) = pending.verdict
        else { return nil }
        let applied: InterchangeBlockRevisionImporter.Applied
        do {
            let profile = try importProfile(for: pending)
            applied = try InterchangeBlockRevisionImporter.apply(
                validated, profileID: profile.id, runningDayIDs: Set(Self.sessionDayIDs().compactMap { $0 }),
                container: container
            )
        } catch {
            importError = error.localizedDescription
            return nil
        }
        calendarEventsToRemove += applied.removedCalendarEvents
        settle(pending)
        return applied.blockID
    }

    /// The days the stopwatch and the ride slot belong to, if any.
    static func sessionDayIDs() -> [UUID?] {
        let defaults = UserDefaults.standard
        return [
            ActiveWorkoutState.decode(defaults.string(forKey: ActiveWorkoutState.storageKey) ?? "")?.dayId,
            ActiveRideState.decode(defaults.string(forKey: ActiveRideState.storageKey) ?? "")?.dayId
        ]
    }

    /// Hands the calendar events a replaced block dropped to the caller, once.
    func takeCalendarEventsToRemove() -> [String] {
        defer { calendarEventsToRemove = [] }
        return calendarEventsToRemove
    }

    /// Issue #518, "Apply": writes the pending week plan's dates and notes into the running block.
    /// The importer checks the whole plan again against the store first, so a day trained or
    /// edited since the preview rejects it (`importError`) and nothing is written. Returns the
    /// block's id, or `nil`.
    func applyPendingWeekPlan() -> UUID? {
        guard let pending = pendingPlan, case .weekReady(let validated) = pending.verdict else { return nil }
        let blockID: UUID
        do {
            let profile = try importProfile(for: pending)
            blockID = try InterchangeWeekPlanImporter.apply(
                validated, profileID: profile.id, container: container
            )
        } catch {
            importError = error.localizedDescription
            return nil
        }
        settle(pending)
        return blockID
    }

    /// Issue #590, "Import history": creates the pending history file's past blocks in one save.
    /// The validator runs again against the store first, so a block created since the preview that
    /// now overlaps rejects the file (`importError`) and nothing is written. Returns whether it
    /// imported.
    func importPendingHistory() -> Bool {
        guard let pending = pendingPlan, case .historyReady(let previewed, _) = pending.verdict else { return false }
        do {
            let profile = try importProfile(for: pending)
            let library = try planLibrary(for: profile)
            let validation = InterchangeHistoryValidator.validate(previewed.plan, library: library, now: Date())
            guard let validated = validation.validatedHistory else {
                importError = validation.errors.first?.line ?? String(localized: "The history no longer fits.")
                return false
            }
            try InterchangeHistoryImporter.importHistory(validated, profileID: profile.id, container: container)
        } catch {
            importError = error.localizedDescription
            return false
        }
        settle(pending)
        return true
    }

    /// Issue #658, "Apply": stores the pending focus as the athlete's newest one. The importer
    /// validates it again against the store first (`importError` when it no longer fits) and
    /// never overwrites a stored history it can't read. Returns whether it applied.
    func applyPendingFocus() -> Bool {
        guard let pending = pendingPlan, case .focusReady(let validated) = pending.verdict else { return false }
        do {
            let profile = try importProfile(for: pending)
            try InterchangeFocusImporter.apply(validated, profileID: profile.id, container: container)
        } catch {
            importError = error.localizedDescription
            return false
        }
        settle(pending)
        return true
    }

    /// Issue #589: checks the preview's corrected copy of the pending training log against the
    /// store as it is now — what the preview shows after each correction.
    func revalidatePendingLog(_ log: InterchangeTrainingLog) -> InterchangeTrainingLogValidation? {
        guard let pending = pendingPlan, case .logReady = pending.verdict,
              let profile = try? importProfile(for: pending),
              let inputs = try? InterchangeTrainingLogImporter.inputs(for: profile, context: container.mainContext)
        else { return nil }
        return InterchangeTrainingLogValidator.validate(
            log, state: inputs.state, library: inputs.library, now: Date()
        )
    }

    /// Issue #589: the new 1RMs the pending sheet's best main-lift sets imply, for the preview to
    /// offer.
    func recordCandidates(
        for validated: InterchangeValidatedTrainingLog, incrementKg: Double, oneRMIncrementKg: Double
    ) -> [SessionLogStore.OneRepMaxPR] {
        guard let pending = pendingPlan, let profile = try? importProfile(for: pending) else { return [] }
        return InterchangeTrainingLogImporter.recordCandidates(
            validated, profile: profile, context: container.mainContext,
            increment: incrementKg, oneRMIncrement: oneRMIncrementKg
        )
    }

    /// Issue #589, "Log sheet": logs the (possibly corrected) training log into its open days in
    /// one save, then adopts the 1RMs the athlete ticked. The importer validates everything again
    /// first, so a day trained since the preview rejects the log (`importError`) and nothing is
    /// written. Once logged, the offer ends even if adopting a 1RM fails (that only sets
    /// `lastError`). Returns the block's id, or `nil`.
    func logPendingSheet(
        _ validated: InterchangeValidatedTrainingLog, adopting records: [SessionLogStore.OneRepMaxPR],
        incrementKg: Double
    ) -> UUID? {
        guard let pending = pendingPlan, case .logReady = pending.verdict else { return nil }
        let blockID: UUID
        let profile: AthleteProfile
        do {
            profile = try importProfile(for: pending)
            blockID = try InterchangeTrainingLogImporter.apply(validated, profileID: profile.id, container: container)
        } catch {
            importError = error.localizedDescription
            return nil
        }
        settle(pending)
        if !records.isEmpty {
            do {
                try adopt(records, for: profile, incrementKg: incrementKg)
            } catch {
                let reason = error.localizedDescription
                lastError = String(localized: "The sheet was logged, but the new 1RM wasn't saved: \(reason)")
            }
        }
        return blockID
    }

    /// The 1RMs ticked in the sheet's preview, recorded on the day of their set (review N3).
    private func adopt(
        _ records: [SessionLogStore.OneRepMaxPR], for profile: AthleteProfile, incrementKg: Double
    ) throws {
        let context = container.mainContext
        let session = SessionContext(
            context: context,
            allMetrics: try context.fetch(FetchDescriptor<Exercise>()).filter { $0.profile?.id == profile.id },
            snapshots: try context.fetch(FetchDescriptor<StrengthSnapshot>()).filter { $0.profile?.id == profile.id },
            increment: incrementKg
        )
        let store = SessionLogStore()
        for record in records {
            store.adoptRecord(record, profile: profile, in: session)
        }
        context.saveChanges()
    }

    /// The plan validators' view of `profile`'s library and blocks.
    private func planLibrary(for profile: AthleteProfile) throws -> InterchangePlanLibrary {
        let context = container.mainContext
        return InterchangePlanLibrary.make(
            profile: profile,
            exercises: try context.fetch(FetchDescriptor<Exercise>()),
            categories: try context.fetch(FetchDescriptor<ExerciseCategory>()),
            blocks: try context.fetch(FetchDescriptor<TrainingBlock>()),
            snapshots: try context.fetch(FetchDescriptor<StrengthSnapshot>())
        )
    }

    /// The profile the pending plan was checked for (issue #579), as long as it still exists.
    func importProfile(for pending: PendingClaudePlan) throws -> AthleteProfile {
        let profiles = try container.mainContext.fetch(FetchDescriptor<AthleteProfile>())
        guard let target = pending.target,
              let profile = profiles.first(where: { $0.id == target.profileID }),
              profile.isCoachedAthlete == (target.coachedAthleteID != nil)
        else { throw ExchangeError.athleteGone }
        return profile
    }

    /// After a successful import: a folder file moves to `Plans/Imported/`, the offer ends.
    private func settle(_ pending: PendingClaudePlan) {
        Self.rememberImported(pending.contentHash)
        if case .folder(let path) = pending.source {
            planFiles.settle(path, contentHash: pending.contentHash)
            offersNextPlan = true
            moveFolderPlan(at: path, to: InterchangeFolderLayout.importedDirectory, errorsReport: nil)
        }
        importError = nil
        pendingPlan = nil
    }

    /// "Discard" (or swiping the sheet away): nothing changes; a folder file stays where it is and
    /// is offered again the next time the app comes to the foreground. Closing a rejected file's
    /// report goes on to the next waiting file.
    func discardPendingPlan() {
        guard let pending = pendingPlan else { return }
        if case .folder(let path) = pending.source {
            planFiles.discard(path, contentHash: pending.contentHash)
            // A rejected file already moved to `Plans/Rejected/`; closing its report moves on.
            if case .rejected = pending.verdict { offersNextPlan = true }
        }
        importError = nil
        pendingPlan = nil
    }

    // MARK: - Evaluation

    /// Checks `data` as a plan for `target`, or (nil, an opened or pasted plan) for the athlete
    /// its `athleteId` names: the own profile without one, and also for an id no profile has, so
    /// the validator reports it as another athlete's plan.
    func evaluate(
        _ data: Data, fileName: String, source: PendingClaudePlan.Source, target: PendingClaudePlan.Target?
    ) -> PendingClaudePlan {
        var pending = evaluateVerdict(data, fileName: fileName, source: source, target: target)
        pending.contentHash = Self.contentHash(of: data)
        pending.importedBefore = Self.importedPlans()[pending.contentHash]
        return pending
    }

    private func evaluateVerdict(
        _ data: Data, fileName: String, source: PendingClaudePlan.Source, target: PendingClaudePlan.Target?
    ) -> PendingClaudePlan {
        var resolved = target
        do {
            let profile = try evaluationProfile(for: data, target: target)
            if target == nil { resolved = PendingClaudePlan.Target(profile) }
            let verdict = try verdict(for: data, profile: profile)
            return PendingClaudePlan(fileName: fileName, source: source, target: resolved, verdict: verdict)
        } catch {
            let issue = InterchangePlanIssue.error(.unreadableFile, path: "", error.localizedDescription)
            return PendingClaudePlan(
                fileName: fileName, source: source, target: resolved,
                verdict: .rejected(errors: [issue], warnings: [])
            )
        }
    }

    /// The profile `target` names, or without one the profile the plan's `athleteId` names, else
    /// the own profile.
    private func evaluationProfile(for data: Data, target: PendingClaudePlan.Target?) throws -> AthleteProfile {
        let profiles = try container.mainContext.fetch(FetchDescriptor<AthleteProfile>())
        if let target {
            guard let match = profiles.first(where: { $0.id == target.profileID }) else {
                throw ExchangeError.athleteGone
            }
            return match
        }
        guard let match = profiles.profile(id: InterchangeAthlete.peekAthleteID(in: data))
            ?? profiles.ownProfile else { throw ExchangeError.noProfile }
        return match
    }

    /// Validates `data` by its kind (block, week, revision, history plan, training log or focus) against
    /// `profile`'s store.
    private func verdict(for data: Data, profile: AthleteProfile) throws -> PendingClaudePlan.Verdict {
        switch InterchangePlanKind.detect(data) {
        case .week:
            return try weekVerdict(for: data, profile: profile)
        case .log:
            return try logVerdict(for: data, profile: profile)
        case .focus:
            return try focusVerdict(for: data, profile: profile)
        case .revision:
            return try revisionVerdict(for: data, profile: profile)
        case .history:
            let library = try planLibrary(for: profile)
            return switch InterchangeHistoryValidator.validate(data: data, library: library, now: Date()) {
            case .valid(let validated):
                .historyReady(validated, InterchangeHistorySummary(validated, library: library))
            case .invalid(let errors, let warnings):
                .rejected(errors: errors, warnings: warnings)
            }
        case .block:
            return try blockVerdict(for: data, profile: profile)
        }
    }

    /// Validates a block plan against `profile`'s library and blocks. Issue #658: with a focus,
    /// the summary also lists where the block doesn't fit it (hints, never errors).
    private func blockVerdict(for data: Data, profile: AthleteProfile) throws -> PendingClaudePlan.Verdict {
        let library = try planLibrary(for: profile)
        switch InterchangePlanValidator.validate(data: data, library: library, now: Date()) {
        case .valid(let validated):
            var summary = InterchangePlanSummary(validated, library: library)
            if let focus = profile.currentFocus?.focus {
                summary.warnings += FocusPlanCheck.hints(for: validated.plan, focus: focus, library: library)
            }
            return .ready(validated, summary)
        case .invalid(let errors, let warnings):
            return .rejected(errors: errors, warnings: warnings)
        }
    }

    /// Issue #658: validates a focus file against `profile`'s main lifts and current focus.
    private func focusVerdict(for data: Data, profile: AthleteProfile) throws -> PendingClaudePlan.Verdict {
        let library = try InterchangeFocusImporter.library(for: profile, context: container.mainContext)
        return switch InterchangeFocusValidator.validate(
            data: data, library: library, current: profile.currentFocus?.focus, now: Date()
        ) {
        case .valid(let validated): .focusReady(validated)
        case .invalid(let errors, let warnings): .rejected(errors: errors, warnings: warnings)
        }
    }

    /// Validates a week plan against the blocks of `profile`.
    private func weekVerdict(for data: Data, profile: AthleteProfile) throws -> PendingClaudePlan.Verdict {
        let state = InterchangeWeekPlanImporter.state(
            blocks: try container.mainContext.fetch(FetchDescriptor<TrainingBlock>()), profileID: profile.id,
            athlete: InterchangeAthlete(profile),
            exercises: try container.mainContext.fetch(FetchDescriptor<Exercise>())
        )
        return switch InterchangeWeekPlanValidator.validate(data: data, state: state, now: Date()) {
        case .valid(let validated): .weekReady(validated)
        case .invalid(let errors, let warnings): .rejected(errors: errors, warnings: warnings)
        }
    }

    /// Issue #762: validates a revision against `profile`'s running block and library.
    private func revisionVerdict(for data: Data, profile: AthleteProfile) throws -> PendingClaudePlan.Verdict {
        let inputs = try InterchangeBlockRevisionImporter.inputs(for: profile, context: container.mainContext)
        return switch InterchangeBlockRevisionValidator.validate(
            data: data, state: inputs.state, library: inputs.library,
            runningDayIDs: Set(Self.sessionDayIDs().compactMap { $0 }), now: Date()
        ) {
        case .valid(let validated): .revisionReady(validated)
        case .invalid(let errors, let warnings): .rejected(errors: errors, warnings: warnings)
        }
    }

    /// Validates a training log of a hand-filled sheet against the open days of `profile`'s week.
    private func logVerdict(for data: Data, profile: AthleteProfile) throws -> PendingClaudePlan.Verdict {
        let inputs = try InterchangeTrainingLogImporter.inputs(for: profile, context: container.mainContext)
        return switch InterchangeTrainingLogValidator.validate(
            data: data, state: inputs.state, library: inputs.library, now: Date()
        ) {
        case .valid(let validated): .logReady(validated)
        case .invalid(let errors, let warnings): .rejected(errors: errors, warnings: warnings)
        }
    }

    // MARK: - Imported plans (review M4)

    /// How many imported files are remembered; the oldest are forgotten first.
    private static let importedPlansLimit = 300

    static func contentHash(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func importedPlans() -> [String: Date] {
        UserDefaults.standard.dictionary(forKey: importedPlansKey) as? [String: Date] ?? [:]
    }

    private static func rememberImported(_ hash: String, at date: Date = Date()) {
        guard !hash.isEmpty else { return }
        var plans = importedPlans()
        plans[hash] = date
        if plans.count > importedPlansLimit {
            let oldest = plans.sorted { $0.value < $1.value }.prefix(plans.count - importedPlansLimit)
            for (key, _) in oldest { plans[key] = nil }
        }
        UserDefaults.standard.set(plans, forKey: importedPlansKey)
    }

    // MARK: - Files

    /// Moves a settled folder file to `Plans/Imported/` or `Plans/Rejected/` off the main actor. A failed move
    /// only means the file stays; `planFiles` already keeps this run from offering it again.
    private func moveFolderPlan(at path: String, to subfolder: String, errorsReport: String?) {
        guard let folder = resolveFolder() else { return }
        Task { [weak self] in
            let outcome = await Task.detached(priority: .utility) {
                Result {
                    try ClaudeExchangeFiles.movePlan(
                        at: path, to: subfolder, in: folder, errorsReport: errorsReport
                    )
                }
            }.value
            guard case .failure(let error) = outcome else {
                self?.planFiles.movedOut(path)
                return
            }
            self?.lastError = String(
                localized: "The plan \(path) couldn't be moved to \(subfolder)/: \(error.localizedDescription)"
            )
        }
    }
}
