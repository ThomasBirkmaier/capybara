import SwiftUI
import CapybaraTraining

/// What a Claude plan changes in an existing block, old → new: per week the days that come, go or
/// change, and per day the exercises added, removed or changed (a day that goes is one line with
/// the number of its exercises). Shared by a plan that replaces an unstarted block (issue #720)
/// and a revision of a running block (issue #762), where a day may also move ("Wed 2 Dec → Thu 3 Dec").
struct ClaudeBlockChangesSections: View {
    let diff: InterchangeBlockDiff
    /// "3 × 5 @ 8 · 1 × 5+ @ 9" for one exercise, as the weeks list shows it.
    let setsText: (InterchangePlanSummary.ExerciseLine) -> String
    let weightText: (Double) -> String
    /// Said when nothing differs.
    var unchangedText: LocalizedStringKey = "The plan is the same as the block."

    var body: some View {
        changesSections(diff)
    }

    // MARK: - Changes

    @ViewBuilder
    private func changesSections(_ diff: InterchangeBlockDiff) -> some View {
        if !diff.hasChanges {
            Section("Changes") {
                Text(unchangedText)
                    .font(.callout)
                    .foregroundStyle(CapyTheme.muted)
                    .capyListRow()
            }
        } else {
            if !diff.oneRepMaxChanges.isEmpty {
                Section("Changed start 1RMs") {
                    ForEach(Array(diff.oneRepMaxChanges.enumerated()), id: \.offset) { _, change in
                        LabeledContent {
                            Text(verbatim: oneRepMaxText(change))
                                .monospacedDigit()
                        } label: {
                            Text(verbatim: change.name)
                        }
                        .capyListRow()
                    }
                }
            }
            Section("Changes") {
                ForEach(Array(diff.weeks.enumerated()), id: \.offset) { _, week in
                    if week.change != .unchanged {
                        weekRow(week)
                            .capyListRow()
                    }
                }
            }
        }
    }

    /// "175 kg → 182.5 kg"; a 1RM the block no longer freezes ends in "–".
    private func oneRepMaxText(_ change: InterchangeBlockDiff.OneRepMaxChange) -> String {
        let new = change.newKg.map(weightText) ?? "–"
        guard let old = change.oldKg else { return new }
        return "\(weightText(old)) → \(new)"
    }

    private func weekRow(_ week: InterchangeBlockDiff.WeekChange) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            HStack {
                Text(verbatim: weekTitle(week))
                    .font(.capyCardTitle)
                Spacer(minLength: 0)
                if let label = changeLabel(week.change) {
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(changeColor(week.change))
                }
            }
            ForEach(Array(week.changedDays.enumerated()), id: \.offset) { _, day in
                dayRow(day)
            }
        }
        .padding(.vertical, CapyTheme.space4)
    }

    private func weekTitle(_ week: InterchangeBlockDiff.WeekChange) -> String {
        guard let oldName = week.oldName else { return week.name }
        return "\(oldName) → \(week.name)"
    }

    private func dayRow(_ day: InterchangeBlockDiff.DayChange) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: CapyTheme.space4) {
                if day.isRide {
                    Image(systemName: "bicycle")
                        .font(.caption)
                        .foregroundStyle(CapyTheme.ride)
                        .accessibilityHidden(true)
                }
                Text(verbatim: dateText(day))
                    .font(.subheadline.weight(.semibold))
                if let label = changeLabel(day.change) {
                    Text(label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(changeColor(day.change))
                }
            }
            if day.rideChanged || (day.isRide && day.change != .changed) {
                rideLine(day)
            }
            if day.change == .removed {
                // A day that goes is one line: its exercises all go with it.
                if !day.exercises.isEmpty {
                    Text(verbatim: CountText.exercises(day.exercises.count))
                        .font(.caption)
                        .foregroundStyle(CapyTheme.muted)
                }
            } else {
                ForEach(Array(day.exercises.enumerated()), id: \.offset) { _, exercise in
                    exerciseRow(exercise)
                }
            }
            if day.orderChanged {
                Text("Order changed")
                    .font(.caption)
                    .foregroundStyle(CapyTheme.muted)
            }
            // Review import 3: the note the day gets, not only that it changes; a new day's too.
            if day.noteChanged || (day.change == .added && !(day.newNote ?? "").isEmpty) {
                noteLine(day.newNote ?? "")
            }
            if day.startChanged {
                startLine(day.newStartMinute)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Issue #942: the start time a revision gives the day, or that it takes it away.
    private func startLine(_ minute: Int?) -> some View {
        Group {
            if let minute {
                Text("Starts at \(PlannedStartTime.label(minute))")
            } else {
                Text("Start time removed")
            }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(CapyTheme.muted)
    }

    /// The day's date; a moved day (issue #762) shows where it comes from.
    private func dateText(_ day: InterchangeBlockDiff.DayChange) -> String {
        let format = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
        guard let old = day.oldDate else { return day.date.formatted(format) }
        return "\(old.formatted(format)) → \(day.date.formatted(format))"
    }

    /// Review import 3: name, length and peak watts old → new (`InterchangeBlockDiff.rideChangeText`),
    /// so an eased or harder ride never reads like an unchanged one.
    private func rideLine(_ day: InterchangeBlockDiff.DayChange) -> some View {
        let text = InterchangeBlockDiff.rideChangeText(
            old: day.oldRide, new: day.newRide, unnamed: String(localized: "Ride"),
            minutes: { RideFormat.minutes($0) }
        )
        return Text(verbatim: text)
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(CapyTheme.muted)
    }

    /// The day's new note, or that it goes.
    private func noteLine(_ note: String) -> some View {
        Group {
            if note.isEmpty {
                Text("Note removed")
            } else {
                Text("Note: \(note)")
            }
        }
        .font(.caption)
        .foregroundStyle(CapyTheme.muted)
    }

    private func exerciseRow(_ exercise: InterchangeBlockDiff.ExerciseChange) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: CapyTheme.space4) {
                Text(verbatim: exercise.name)
                    .font(.callout)
                if let label = changeLabel(exercise.change) {
                    Text(label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(changeColor(exercise.change))
                }
            }
            if let old = exercise.old, exercise.change != .added {
                Text(verbatim: setsText(old))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.muted)
                    .strikethrough(exercise.change == .removed)
            }
            if let new = exercise.new, exercise.change != .removed {
                Text(verbatim: exercise.change == .changed ? "→ \(setsText(new))" : setsText(new))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(exercise.change == .changed ? CapyTheme.accentText : CapyTheme.muted)
            }
            if exercise.change == .changed, let old = exercise.old, let new = exercise.new,
               old.note != new.note {
                noteLine(new.note)
            }
        }
    }

    /// Issue #1099: only what comes or goes is labelled. Everything listed under "Changes" has
    /// changed, so "Changed" on every row said nothing and hid the "New" and "Removed" among them;
    /// a changed value shows as "→ new" anyway.
    private func changeLabel(_ change: InterchangeBlockDiff.Change) -> LocalizedStringKey? {
        switch change {
        case .added: "New"
        case .removed: "Removed"
        case .changed, .unchanged: nil
        }
    }

    private func changeColor(_ change: InterchangeBlockDiff.Change) -> Color {
        switch change {
        case .added: CapyTheme.accentText
        case .removed: CapyTheme.cautionText
        case .changed, .unchanged: CapyTheme.muted
        }
    }
}
