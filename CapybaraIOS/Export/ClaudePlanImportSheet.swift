import SwiftUI
import UIKit
import CapybaraTraining

/// The import preview for a plan Claude wrote (issue #442), presented app-wide from `RootTabView`
/// for `ClaudeExchangeController.pendingPlan`. `OptionPickerSheet` chrome at `.large`.
///
/// A valid plan shows its summary (period, weeks × days, sets, start 1RMs), the new exercises,
/// the warnings, the block note and every week (expandable) — then "Create block" or "Discard".
/// A plan that replaces a block that hasn't begun (issue #720) shows that block and what changes,
/// old → new — then "Update block"; one that only matches such a block offers "Update existing
/// block instead" next to "Create block".
/// A week plan (issue #518) shows every day before and after — then "Apply" or "Discard".
/// A revision of the running block (issue #762) shows what changes per week and day, old → new,
/// and that every trained day stays — then "Apply" (the block's screens close first) or "Discard".
/// A history file (issue #590) shows its past blocks and heaviest sets — then "Import" or "Discard".
/// A hand-filled weekly sheet (issue #589) shows its days and sets, uncertain values marked and
/// correctable, and possible new 1RMs — then "Log sheet" or "Discard".
/// A focus (issue #658) shows per lift, the bike and each weekly goal what it was and what it
/// becomes — then "Apply" or "Discard".
/// A rejected plan shows the error list instead, with "Copy errors" to hand it back to Claude.
/// A coached athlete's plan (issue #579) names that athlete on top.
struct ClaudePlanImportSheet: View {
    let pending: PendingClaudePlan
    /// Called with the new block's id after a successful import (the sheet dismisses itself).
    let onImported: (UUID) -> Void
    /// Issue #720: called with the block a plan is about to replace, so its screens close first.
    var onWillReplace: (UUID) -> Void = { _ in }
    /// Issue #762: called with the block a revision is about to change and the days it touches, so
    /// the block's screens and those days' close first — but not a session running on another day.
    var onWillRevise: (UUID, Set<UUID>) -> Void = { _, _ in }
    /// Issue #919: called with the days a weekly sheet is about to fill, so their screens close
    /// first: the import removes the empty set rows an opened session laid out.
    var onWillLog: (Set<UUID>) -> Void = { _ in }

    @Environment(ClaudeExchangeController.self) private var exchange
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    /// Issue #589: the training log with the athlete's corrections, validated again after each.
    @State private var correctedLog: InterchangeValidatedTrainingLog?
    @State private var correctionError: String?
    @State private var editingSet: ClaudeTrainingLogPreview.EditTarget?
    @State private var recordOffers: [SessionLogStore.OneRepMaxPR] = []
    @State private var adoptedRecords: Set<UUID> = []
    /// Issue #720: the block's screens are closing before its days are replaced.
    @State private var isReplacing = false
    /// Issue #720: "Update block" asks first, since the block's current days go.
    @State private var confirmsReplacing = false
    var prefs = WeightUnitPreference()

    var body: some View {
        NavigationStack {
            List {
                // Issue #579: a coached athlete's plan says whose it is before anything else.
                if let name = pending.target?.coachedName {
                    Section {
                        Label("For \(name)", systemImage: "person.fill")
                            .font(.subheadline.weight(.semibold))
                            .capyListRow()
                    }
                }
                // Review M4: the same file came in again (opened, pasted or left in the folder).
                if let importedAt = pending.importedBefore {
                    let when = importedAt.formatted(date: .abbreviated, time: .shortened)
                    let text = String(localized: "This exact file was already imported on \(when).")
                    Section {
                        issueLabel(text, severity: .warning)
                            .capyListRow()
                    }
                }
                switch pending.verdict {
                case .ready(_, let summary):
                    readyContent(summary)
                case .weekReady(let week):
                    ClaudeWeekPlanPreview(plan: week, importError: exchange.importError)
                case .historyReady(_, let summary):
                    ClaudeHistoryPreview(summary: summary, importError: exchange.importError)
                case .logReady(let original):
                    ClaudeTrainingLogPreview(
                        log: correctedLog ?? original, records: recordOffers, adoptedRecords: $adoptedRecords,
                        importError: exchange.importError, correctionError: correctionError, editing: $editingSet
                    )
                case .focusReady(let focus):
                    ClaudeFocusPreview(focus: focus, unit: prefs.unit, importError: exchange.importError)
                case .revisionReady(let revision):
                    ClaudeBlockRevisionPreview(
                        revision: revision, importError: exchange.importError, setsText: setsText,
                        weightText: weightText
                    )
                case .rejected(let errors, let warnings):
                    rejectedContent(errors: errors, warnings: warnings)
                }
            }
            .textCase(nil)
            .capyListBackground()
            .sheet(item: $editingSet) { target in
                ClaudeLoggedSetEditor(target: target, unit: prefs.unit) { values in
                    correct(target, with: values)
                }
            }
            .task(id: currentLog?.log) { refreshRecordOffers() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Between "Discard" and "Update block" the title has little room: it shrinks
                // before it is cut off.
                ToolbarItem(placement: .principal) {
                    Text(verbatim: title)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                toolbar
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isReplacing)
    }

    private var title: String {
        switch pending.verdict {
        case .rejected: return String(localized: "Plan rejected")
        case .weekReady: return String(localized: "Week from Claude")
        case .historyReady: return String(localized: "Past training")
        case .logReady: return String(localized: "Training sheet")
        case .focusReady: return String(localized: "Focus from Claude")
        case .revisionReady: return String(localized: "Block update from Claude")
        case .ready: break
        }
        return String(localized: "Plan from Claude")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        switch pending.verdict {
        case .ready(_, let summary):
            ToolbarItem(placement: .cancellationAction) {
                Button("Discard") { dismiss() }
                    .disabled(isReplacing)
            }
            ToolbarItem(placement: .confirmationAction) {
                if summary.replacement?.isExplicit == true {
                    Button("Update block") { confirmsReplacing = true }
                        .disabled(isReplacing)
                        .replaceBlockQuestion(
                            isPresented: $confirmsReplacing, name: replacedBlockName, onReplace: replaceBlock
                        )
                } else {
                    Button("Create block") {
                        if let blockID = exchange.importPendingPlan() {
                            onImported(blockID)
                            dismiss()
                        }
                    }
                    .disabled(isReplacing)
                }
            }
        case .weekReady:
            ToolbarItem(placement: .cancellationAction) {
                Button("Discard") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Apply") {
                    if let blockID = exchange.applyPendingWeekPlan() {
                        onImported(blockID)
                        dismiss()
                    }
                }
            }
        case .historyReady:
            ToolbarItem(placement: .cancellationAction) {
                Button("Discard") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                // The blocks land among the earlier blocks of the Plan tab; nothing to open.
                Button("Import") {
                    if exchange.importPendingHistory() { dismiss() }
                }
            }
        case .logReady:
            ToolbarItem(placement: .cancellationAction) {
                // The log goes ahead once the day screens closed; Discard can't stop it then.
                Button("Discard") { dismiss() }
                    .disabled(isReplacing)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Log sheet") { logSheet() }
                    .disabled(isReplacing)
            }
        case .focusReady:
            ToolbarItem(placement: .cancellationAction) {
                Button("Discard") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                // The focus shows in Progress (the "Focus" card); nothing to open.
                Button("Apply") {
                    if exchange.applyPendingFocus() { dismiss() }
                }
            }
        case .revisionReady:
            ToolbarItem(placement: .cancellationAction) {
                Button("Discard") { dismiss() }
                    .disabled(isReplacing)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Apply") { applyRevision() }
                    .disabled(isReplacing)
            }
        case .rejected:
            ToolbarItem(placement: .confirmationAction) {
                Button("Close") { dismiss() }
            }
        }
    }

    // MARK: - Valid plan

    @ViewBuilder
    private func readyContent(_ summary: InterchangePlanSummary) -> some View {
        overviewSection(summary)
        if let error = exchange.importError {
            Section {
                issueLabel(error, severity: .error)
                    .capyListRow()
            }
        }
        if let replacement = summary.replacement {
            ClaudeBlockReplacementSection(
                replacement: replacement, diff: summary.replacementDiff,
                setsText: setsText, weightText: weightText,
                confirmsUpdate: replacement.isExplicit ? nil : $confirmsReplacing,
                onUpdate: replaceBlock,
                isUpdating: isReplacing
            )
        }
        if !summary.warnings.isEmpty {
            Section("Warnings") {
                ForEach(Array(summary.warnings.enumerated()), id: \.offset) { _, warning in
                    issueLabel(warning.line, severity: .warning)
                        .capyListRow()
                }
            }
        }
        if !summary.blockNote.isEmpty {
            Section("Note") {
                Text(verbatim: summary.blockNote)
                    .font(.callout)
                    .capyListRow()
            }
        }
        if !summary.startOneRepMaxes.isEmpty {
            oneRepMaxSection(summary.startOneRepMaxes)
        }
        ClaudeFactorChangesSection(changes: summary.factorChanges)
        ClaudeTemplateReplacementsSection(replacements: summary.templateReplacements)
        if !summary.newExercises.isEmpty {
            Section {
                ForEach(Array(summary.newExercises.enumerated()), id: \.offset) { _, line in
                    newExerciseRow(line)
                        .capyListRow()
                }
            } header: {
                Text("New exercises")
            } footer: {
                Text("Added to your exercise library together with the block.")
            }
        }
        weeksSection(summary.weeks)
    }

    private func overviewSection(_ summary: InterchangePlanSummary) -> some View {
        Section {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                Text(verbatim: summary.blockName)
                    .font(.capyCardTitle)
                if let period = period(summary) {
                    Text(verbatim: period)
                        .font(.subheadline)
                        .foregroundStyle(CapyTheme.muted)
                }
                Text(verbatim: overviewLine(summary))
                    .font(.subheadline)
                    .foregroundStyle(CapyTheme.muted)
                if let createdBy = summary.createdBy, !createdBy.isEmpty {
                    Text("Planned by \(createdBy)")
                        .font(.caption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            .capyListRow()
        } footer: {
            if summary.replacement?.isExplicit == true {
                Text("The block keeps its place in the Plan tab, where you can adjust it any time.")
            } else {
                Text("""
                    The block is created in the Plan tab, where you can adjust it any time. It runs from its \
                    first day.
                    """)
            }
        }
    }

    private func oneRepMaxSection(_ lines: [InterchangePlanSummary.OneRepMaxLine]) -> some View {
        Section {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                LabeledContent {
                    Text(verbatim: weightText(line.valueKg))
                        .monospacedDigit()
                } label: {
                    Text(verbatim: line.name)
                }
                .capyListRow()
            }
        } header: {
            Text("Start 1RMs")
        } footer: {
            Text("Apply to this block only — your 1RM history in Progress stays unchanged.")
        }
    }

    private func weeksSection(_ weeks: [InterchangePlanSummary.WeekLine]) -> some View {
        Section("Weeks") {
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                DisclosureGroup {
                    ForEach(Array(week.days.enumerated()), id: \.offset) { _, day in
                        dayRow(day)
                    }
                } label: {
                    HStack {
                        Text(verbatim: week.name)
                            .font(.capyCardTitle)
                        Spacer(minLength: 0)
                        Text(verbatim: CountText.days(week.days.count))
                            .font(.caption)
                            .foregroundStyle(CapyTheme.muted)
                    }
                }
                .capyListRow()
            }
        }
    }

    /// "3 weeks · 6 days · 43 sets"; with ride days (issue #446) "3 weeks · 6 strength days ·
    /// 2 rides · 43 sets".
    private func overviewLine(_ summary: InterchangePlanSummary) -> String {
        let strengthDays = summary.dayCount - summary.rideCount
        var parts = [CountText.weeks(summary.weekCount)]
        if summary.rideCount == 0 {
            parts.append(CountText.days(strengthDays))
        } else {
            parts.append(strengthDays == 1
                ? String(localized: "1 strength day") : String(localized: "\(strengthDays) strength days"))
            parts.append(CountText.rides(summary.rideCount))
        }
        parts.append(CountText.sets(summary.setCount))
        return parts.joined(separator: " · ")
    }

    private func period(_ summary: InterchangePlanSummary) -> String? {
        guard let first = summary.firstDate, let last = summary.lastDate else { return nil }
        let start = first.formatted(date: .abbreviated, time: .omitted)
        let end = last.formatted(date: .abbreviated, time: .omitted)
        return start == end ? start : "\(start) – \(end)"
    }

    /// "Tue, 15 Dec", with the planned start time when the plan gives one (issue #942).
    private func dayTitle(_ day: InterchangePlanSummary.DayLine) -> String {
        let date = day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return day.startMinute.map { "\(date) · \(PlannedStartTime.label($0))" } ?? date
    }

    private func dayRow(_ day: InterchangePlanSummary.DayLine) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            Text(verbatim: dayTitle(day))
                .font(.subheadline.weight(.semibold))
            if !day.note.isEmpty {
                Text(verbatim: day.note)
                    .font(.caption)
                    .foregroundStyle(CapyTheme.muted)
            }
            if let ride = day.ride {
                rideRows(ride)
            } else if day.exercises.isEmpty {
                Text("No exercises")
                    .font(.caption)
                    .foregroundStyle(CapyTheme.muted)
            }
            ForEach(Array(day.exercises.enumerated()), id: \.offset) { _, exercise in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: CapyTheme.space4) {
                        Text(verbatim: exercise.name)
                            .font(.callout)
                        if exercise.isNew {
                            Text("New")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(CapyTheme.accentText)
                        }
                    }
                    Text(verbatim: setsText(exercise))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CapyTheme.muted)
                    // Review import 9: the exercise's note goes into the block too.
                    if !exercise.note.isEmpty {
                        Text(verbatim: exercise.note)
                            .font(.caption)
                            .foregroundStyle(CapyTheme.muted)
                    }
                }
            }
        }
        .padding(.vertical, CapyTheme.space4)
    }

    /// A ride day (issue #446): "Ride · Threshold 3 × 8 · 53 min", then one line per segment.
    private func rideRows(_ ride: InterchangePlanSummary.RideLine) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: CapyTheme.space4) {
                Image(systemName: "bicycle")
                    .font(.caption)
                    .foregroundStyle(CapyTheme.ride)
                    .accessibilityHidden(true)
                Text(verbatim: ride.name.isEmpty ? String(localized: "Ride") : ride.name)
                    .font(.callout)
                Text(verbatim: RideFormat.minutes(ride.totalSeconds))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.muted)
            }
            ForEach(Array(ride.segments.enumerated()), id: \.offset) { _, segment in
                Text(verbatim: "\(segment.name) · \(RideFormat.segmentLine(segment))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.muted)
            }
        }
    }
}

// MARK: - Set and weight text

extension ClaudePlanImportSheet {
    /// "3 × 5 @ 8 · 1 × 5+ @ 9" — the weight joins the line where one is planned in kg (loaded
    /// accessories, added weight, a lighter main-lift row without RPE, issue #1117); main lifts
    /// derive theirs from the block 1RM.
    private func setsText(_ exercise: InterchangePlanSummary.ExerciseLine) -> String {
        exercise.setGroups.map { group in
            let set = group.set
            var text: String
            if exercise.target == .time {
                text = "\(group.count) × \(IOSFormat.hold(set.durationSeconds ?? 0))"
            } else {
                text = "\(group.count) × \(set.reps)\(set.isAMRAP ? "+" : "")"
            }
            if set.rpe > 0 { text += " @ \(IOSFormat.rpe(set.rpe))" }
            if let weight = set.weight, !exercise.plansAgainstOneRepMax || set.rpe == 0 {
                switch exercise.load {
                case .loaded:
                    text += " · \(weightText(weight))"
                case .bodyweightPlus where weight > 0:
                    text += " · \(IOSFormat.addedWeight(weight, unit: prefs.unit)) \(prefs.unit.unitLabel)"
                case .bodyweightPlus, .bodyweight:
                    break
                }
            }
            return text
        }
        .joined(separator: " · ")
    }

    private func weightText(_ kilograms: Double) -> String {
        "\(IOSFormat.weight(kilograms, unit: prefs.unit)) \(prefs.unit.unitLabel)"
    }
}

// MARK: - Rejected plan

extension ClaudePlanImportSheet {
    @ViewBuilder
    private func rejectedContent(errors: [InterchangePlanIssue], warnings: [InterchangePlanIssue]) -> some View {
        Section {
            Text("Capybara can't create this plan. Nothing was changed.")
                .capyListRow()
            Button {
                UIPasteboard.general.string = pending.report
                copied = true
            } label: {
                if copied {
                    Label("Copied", systemImage: "checkmark")
                } else {
                    Label("Copy errors", systemImage: "doc.on.doc")
                }
            }
            .capyListRow()
        } footer: {
            if case .folder = pending.source {
                Text("The file was moved to Plans/Rejected/ in the exchange folder, with the errors next to it.")
            } else {
                Text("Hand the errors back to Claude to get a corrected plan.")
            }
        }
        Section("Errors") {
            ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                issueLabel(error.line, severity: .error)
                    .capyListRow()
            }
        }
        if !warnings.isEmpty {
            Section("Warnings") {
                ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
                    issueLabel(warning.line, severity: .warning)
                        .capyListRow()
                }
            }
        }
    }

    private func issueLabel(_ text: String, severity: InterchangePlanIssue.Severity) -> some View {
        Label {
            Text(verbatim: text)
                .font(.footnote)
        } icon: {
            Image(systemName: severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(severity == .error ? CapyTheme.destructive : CapyTheme.cautionText)
        }
    }
}

// MARK: - Training sheet (issue #589)

extension ClaudePlanImportSheet {
    /// The training log as shown: the corrected one, else the one Claude wrote.
    private var currentLog: InterchangeValidatedTrainingLog? {
        if let correctedLog { return correctedLog }
        if case .logReady(let original) = pending.verdict { return original }
        return nil
    }

    /// Applies a correction from the set editor and validates the whole log again; a correction
    /// that would make it invalid is not applied and says why.
    private func correct(
        _ target: ClaudeTrainingLogPreview.EditTarget, with values: InterchangeTrainingLog.LoggedValues
    ) {
        guard let log = currentLog else { return }
        let edited = log.log.correcting(day: target.day, exercise: target.exercise, set: target.set, with: values)
        switch exchange.revalidatePendingLog(edited) {
        case .valid(let validated)?:
            correctedLog = validated
            correctionError = nil
            exchange.importError = nil
        case .invalid(let errors, _)?:
            exchange.importError = nil
            correctionError = errors.first?.line ?? String(localized: "The correction doesn't fit the sheet.")
        case nil:
            correctionError = String(localized: "The correction couldn't be checked.")
        }
    }

    /// The new 1RMs the shown sets imply; a lift no longer offered drops out of the choice.
    private func refreshRecordOffers() {
        guard let log = currentLog else {
            recordOffers = []
            return
        }
        recordOffers = exchange.recordCandidates(
            for: log, incrementKg: prefs.effectiveStepKg, oneRMIncrementKg: prefs.unit.oneRMIncrementKg
        )
        adoptedRecords.formIntersection(recordOffers.map(\.id))
    }
}

// MARK: - Replacing a block (issue #720)

extension ClaudePlanImportSheet {
    /// Issue #720: the name of the block the pending plan would replace.
    private var replacedBlockName: String {
        guard case .ready(let validated, _) = pending.verdict else { return "" }
        return validated.replacement?.blockName ?? ""
    }

    /// Issue #762, "Apply" on a revision: as for "Update block", the revision is checked against the
    /// store first, then the block's screens and those of the touched days close, since the revision
    /// may remove days or replace their exercises; a moment later it is applied. A session running on
    /// a day the revision leaves alone stays open.
    private func applyRevision() {
        guard case .revisionReady(let revision) = pending.verdict, !isReplacing,
              exchange.pendingRevisionIsPossible(pending.id) else { return }
        isReplacing = true
        onWillRevise(revision.blockId, Set(revision.operations.compactMap(\.dayId)))
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            isReplacing = false
            if let blockID = exchange.applyPendingRevision(pending.id) {
                onImported(blockID)
                dismiss()
            }
        }
    }

    /// "Log sheet" (issue #589). Issue #919: as for "Apply", the screens of the days the sheet fills
    /// close first, since the import removes the empty set rows a session opened there laid out and
    /// a screen still showing them would read deleted rows; a moment later the sheet is logged.
    private func logSheet() {
        guard let log = currentLog, !isReplacing else { return }
        let records = recordOffers.filter { adoptedRecords.contains($0.id) }
        isReplacing = true
        onWillLog(Set(log.days.map(\.dayId)))
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            isReplacing = false
            if let blockID = exchange.logPendingSheet(log, adopting: records, incrementKg: prefs.effectiveStepKg) {
                onImported(blockID)
                dismiss()
            }
        }
    }

    /// Issue #720, "Update block": the block's screens close first; a moment later, once no view
    /// reads its days any more, the plan replaces them.
    private func replaceBlock() {
        guard case .ready(let validated, _) = pending.verdict, let replacement = validated.replacement,
              !isReplacing, exchange.pendingReplacementIsPossible(pending.id) else { return }
        isReplacing = true
        onWillReplace(replacement.blockId)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            isReplacing = false
            if let blockID = exchange.replaceWithPendingPlan(pending.id) {
                onImported(blockID)
                dismiss()
            }
        }
    }
}

// MARK: - New exercises

extension ClaudePlanImportSheet {
    private func newExerciseRow(_ line: InterchangePlanSummary.NewExerciseLine) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: line.name)
                .font(.body.weight(.semibold))
            Text(verbatim: [line.kind.displayName, line.target.displayName, line.load.displayName]
                .joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(CapyTheme.muted)
            if let base = line.baseName, let factor = line.factor {
                Text("Base: \(base) × \(IOSFormat.weight(factor))")
                    .font(.caption)
                    .foregroundStyle(CapyTheme.muted)
            }
            if let category = line.categoryName {
                Text("Category: \(category)")
                    .font(.caption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
    }
}

extension View {
    /// Issue #720: "Update block" asks first, since the block's current days go. Issue #1098: at
    /// the button that asked, the one in the bar or the one in the preview.
    func replaceBlockQuestion(isPresented: Binding<Bool>, name: String, onReplace: @escaping () -> Void) -> some View {
        confirmationDialog(
            Text("Update “\(name)”?"), isPresented: isPresented, titleVisibility: .visible
        ) {
            Button("Update block", role: .destructive, action: onReplace)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its weeks, days and notes are replaced for good.")
        }
    }
}
