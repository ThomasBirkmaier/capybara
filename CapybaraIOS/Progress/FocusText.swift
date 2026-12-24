import SwiftUI
import CapybaraTraining

/// The focus card's and the import preview's wording.
enum FocusText {
    /// "Set 25 Nov with Claude", since #1146 with " · applies from 4 Jan" when it has a start day.
    static func applied(_ version: AthleteFocusHistory.Version) -> String {
        let day = version.appliedAt.formatted(.dateTime.day().month(.abbreviated))
        var text: String
        if let author = version.createdBy?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
            text = String(localized: "Set \(day) with \(author)")
        } else {
            text = String(localized: "Set \(day)")
        }
        if let from = version.focus.from {
            text += " · " + String(localized: "applies from \(Self.day(from))")
        }
        return text
    }

    /// "4 Jan": a focus's start day (#1146).
    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated))
    }

    /// "Strength ≥ 2 / week: reached in 8 of the last 12 weeks", the weekly goal's tally behind the
    /// card's info button (#1146).
    static func weeklyTally(_ row: FocusStanding.WeeklyRow) -> String {
        let title = weeklyShortTitle(row.goal)
        return String(localized: "\(title): reached in \(row.metCount) of the last \(row.weeks.count) weeks")
    }

    static func stance(_ stance: AthleteFocus.Stance) -> String {
        switch stance {
        case .build: return String(localized: "build")
        case .maintain: return String(localized: "maintain")
        case .limited: return String(localized: "limited")
        }
    }

    /// The tag of an item: its stance, "below floor" when it is, the note for a limited one.
    static func stance(_ item: FocusStanding.Item) -> String {
        var label = stance(item.entry.stance)
        if item.isLimited, let note = item.entry.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            label += " · " + note
        } else if item.isBelowFloor {
            label += " · " + String(localized: "below floor")
        }
        return label
    }

    /// The stance tag's color (#957): build in `success`, below the floor in `cautionText`, the
    /// rest the neutral tag (nil).
    static func tint(_ item: FocusStanding.Item) -> Color? {
        if item.isLimited { return nil }
        if item.isBelowFloor { return CapyTheme.cautionText }
        return item.entry.stance == .build ? CapyTheme.success : nil
    }

    /// "142.5", "180": a value without its unit, under a tick of the bar (#978).
    static func number(_ value: Double, isRide: Bool, unit: UnitSystem) -> String {
        if isRide { return "\(Int(value.rounded()))" }
        return ProgressText.weightValue(value, unit: unit)
    }

    /// What VoiceOver reads for an item of the card (#978), everything its bar and marks show:
    /// "build, 42.9 kg, last value 2 Nov 2026 · estimate ± 1.7 kg · best … · goal … · floor …".
    static func spoken(_ item: FocusStanding.Item, isRide: Bool, unit: UnitSystem) -> String {
        var parts = [stance(item)]
        if let current = item.current {
            parts.append(value(current.value, isRide: isRide, unit: unit))
        }
        parts.append(details(item, isRide: isRide, unit: unit))
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// "142.5 kg", "180 W"
    static func value(_ value: Double, isRide: Bool, unit: UnitSystem) -> String {
        if isRide { return String(localized: "\(Int(value.rounded())) W") }
        return "\(ProgressText.weightValue(value, unit: unit)) \(unit.unitLabel)"
    }

    /// "estimate ± 3 kg · best 173 kg · Feb 2026 · goal 175 kg by 31 Mar · floor 160 kg", for a limited one
    /// "since 25 Nov · best 173 kg · Feb 2026", and "last value 12 Sep" when now is older.
    static func details(_ item: FocusStanding.Item, isRide: Bool, unit: UnitSystem) -> String {
        var parts: [String] = []
        if item.isLimited {
            parts.append(String(localized: "since \(item.since.formatted(.dateTime.day().month(.abbreviated)))"))
        }
        if let current = item.current, !item.currentIsRecent {
            let when = current.date.formatted(.dateTime.day().month(.abbreviated).year())
            parts.append(String(localized: "last value \(when)"))
        }
        if item.current == nil {
            parts.append(String(localized: "No value yet"))
        }
        if let band = item.currentBand {
            parts.append(String(localized: "estimate ± \(value(band, isRide: isRide, unit: unit))"))
        }
        if let best = item.best {
            let when = best.date.formatted(.dateTime.month(.abbreviated).year())
            parts.append(String(localized: "best \(value(best.value, isRide: isRide, unit: unit)) · \(when)"))
        }
        if let goal = item.entry.goal {
            let amount = value(goal.value, isRide: isRide, unit: unit)
            if let deadline = goal.by {
                let day = deadline.formatted(.dateTime.day().month(.abbreviated))
                parts.append(String(localized: "goal \(amount) by \(day)"))
            } else {
                parts.append(String(localized: "goal \(amount)"))
            }
        }
        if let floor = item.entry.floor {
            parts.append(String(localized: "floor \(value(floor, isRide: isRide, unit: unit))"))
        }
        return parts.joined(separator: " · ")
    }

    /// "Bike ≥ 3 h / week", the weekly goal's short title on the card (#978).
    static func weeklyShortTitle(_ goal: AthleteFocus.WeeklyGoal) -> String {
        let amount = weeklyValue(goal.minimum, goal.measure)
        switch goal.measure {
        case .rideHours: return String(localized: "Bike ≥ \(amount) / week")
        case .rideSessions: return String(localized: "Rides ≥ \(amount) / week")
        case .strengthSessions: return String(localized: "Strength ≥ \(amount) / week")
        }
    }

    /// "Bike every week ≥ 3 h"
    static func weeklyTitle(_ goal: AthleteFocus.WeeklyGoal) -> String {
        let amount = weeklyValue(goal.minimum, goal.measure)
        switch goal.measure {
        case .rideHours: return String(localized: "Bike every week ≥ \(amount)")
        case .rideSessions: return String(localized: "Rides every week ≥ \(amount)")
        case .strengthSessions: return String(localized: "Strength sessions every week ≥ \(amount)")
        }
    }

    /// "3 h", "1:02 h", "2"
    static func weeklyValue(_ value: Double, _ measure: AthleteFocus.WeeklyMeasure) -> String {
        switch measure {
        case .rideHours:
            let minutes = Int((value * 60).rounded())
            if minutes % 60 == 0 { return "\(minutes / 60) h" }
            return String(format: "%d:%02d h", minutes / 60, minutes % 60)
        case .rideSessions, .strengthSessions:
            return "\(Int(value.rounded()))"
        }
    }

    /// One entry for the import preview: "build · goal 115 kg by 31 Mar · floor 100 kg".
    static func entry(_ entry: AthleteFocus.Entry, isRide: Bool, unit: UnitSystem) -> String {
        var parts = [stance(entry.stance)]
        if let note = entry.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            parts.append(note)
        }
        if let since = entry.since {
            parts.append(String(localized: "since \(since.formatted(.dateTime.day().month(.abbreviated)))"))
        }
        if let goal = entry.goal {
            let amount = value(goal.value, isRide: isRide, unit: unit)
            if let deadline = goal.by {
                let day = deadline.formatted(.dateTime.day().month(.abbreviated).year())
                parts.append(String(localized: "goal \(amount) by \(day)"))
            } else {
                parts.append(String(localized: "goal \(amount)"))
            }
        }
        if let floor = entry.floor {
            parts.append(String(localized: "floor \(value(floor, isRide: isRide, unit: unit))"))
        }
        return parts.joined(separator: " · ")
    }
}
