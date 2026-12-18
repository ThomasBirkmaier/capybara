import SwiftUI
import CapybaraTraining

// MARK: - Plan tab row

/// The way into the page from the Plan tab (and a coached athlete's screen): one row saying what
/// is current. Shows nothing while there is no notebook.
struct CoachNotesRow: View {
    let profileID: UUID?
    /// False inside the Plan tab's Claude group (issue #947), which brings the card.
    var card = true

    @Environment(CoachNotesStore.self) private var store
    @Environment(AppRouter.self) private var router

    var body: some View {
        if let notes = store.notes(for: profileID) {
            Button {
                router.planningPath.append(.coachNotes(profileID))
            } label: {
                PlanBlockRowLabel(
                    title: String(localized: "Coach notes"),
                    caption: CoachNotesFormat.headline(notes.headline(lastSeen: store.lastSeen(for: profileID))),
                    systemImage: "book.closed",
                    iconTint: CapyTheme.accentText,
                    card: card
                )
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Words

/// Turns the notebook's plain days and keys into what the page prints.
enum CoachNotesFormat {
    /// "12 Nov", with the year when it isn't this one.
    static func day(_ day: String, now: Date = Date()) -> String? {
        guard let date = CoachNotes.date(fromDay: day) else { return nil }
        let calendar = Calendar.current
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    /// "12 Nov · 2 weeks ago".
    static func dayWithDistance(_ day: String, now: Date = Date()) -> String? {
        guard let date = CoachNotes.date(fromDay: day), let printed = self.day(day, now: now) else {
            return nil
        }
        guard date < now, !Calendar.current.isDate(date, inSameDayAs: now) else { return printed }
        let distance = date.formatted(.relative(presentation: .numeric, unitsStyle: .wide))
        return "\(printed) · \(distance)"
    }

    /// "1 Mar – 10 May 2026" for a resolved complaint; whichever end is known when one is missing.
    static func span(from start: String?, to end: String?) -> String? {
        let first = start.flatMap { CoachNotes.date(fromDay: $0) }
        let last = end.flatMap { CoachNotes.date(fromDay: $0) }
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated).year()
        switch (first, last) {
        case (let from?, let until?) where from <= until:
            return (from..<until).formatted(.interval.day().month(.abbreviated).year())
        case (_, let until?):
            return String(localized: "Resolved \(until.formatted(style))")
        case (let from?, nil):
            return String(localized: "Since \(from.formatted(style))")
        case (nil, nil):
            return nil
        }
    }

    static func weekdayName(_ key: String, wide: Bool) -> String {
        // `dayKeys` starts on Monday, the calendar's symbols on Sunday.
        guard let index = CoachNotes.Week.dayKeys.firstIndex(of: key) else { return key }
        let calendar = Calendar.current
        let symbols = wide ? calendar.standaloneWeekdaySymbols : calendar.shortStandaloneWeekdaySymbols
        let symbolIndex = (index + 1) % 7
        return symbols.indices.contains(symbolIndex) ? symbols[symbolIndex] : key
    }

    static func kindName(_ kind: CoachNotes.DayKind?) -> String {
        switch kind {
        case .office: String(localized: "Office")
        case .home: String(localized: "Home")
        case .free: String(localized: "Free")
        case .other: String(localized: "Other")
        case nil: "–"
        }
    }

    /// The Plan tab row's caption: the restriction that matters most, then what's new.
    static func headline(_ headline: CoachNotes.Headline) -> String {
        var parts: [String] = []
        if let first = headline.limited.first {
            let more = headline.limited.count - 1
            parts.append(
                more > 0
                    ? String(localized: "\(first) limited, \(more) more")
                    : String(localized: "\(first) limited")
            )
        } else if headline.watching > 0 {
            parts.append(
                headline.watching == 1
                    ? String(localized: "Watching 1 issue")
                    : String(localized: "Watching \(headline.watching) issues")
            )
        } else {
            parts.append(String(localized: "Nothing holding you back"))
        }
        if headline.changes > 0 {
            parts.append(
                headline.changes == 1
                    ? String(localized: "1 change")
                    : String(localized: "\(headline.changes) changes")
            )
        }
        return parts.joined(separator: " · ")
    }
}
