import SwiftUI
import CapybaraTraining

/// "This week" on the Today tab (issue #512): Monday to Sunday as one row, each day showing its
/// sessions as fine circles in their data color (issue #956, `CapyWeekMark`): done lightly
/// filled, planned as a ring, missed ringed in the caution yellow, skipped with an ✕; over them
/// the weekday and the date, today's in a small dark circle, as in Plan (issue #1034). Each session is a button; what a tap does is the
/// caller's (`onSelect` gets that session).
struct TodayWeekRow: View {
    let week: [TodayOverview.WeekDay]
    let onSelect: (TodayOverview.Session) -> Void

    /// Review L43: with "Differentiate Without Color" a done session shows a check, not only a fill.
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        CapyCard(padding: CapyTheme.space12) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(week, id: \.weekday) { day in
                    dayCell(day)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// The weekday label over one mark per session; each session is its own button, so a day
    /// with a strength and a ride session reaches both.
    private func dayCell(_ day: TodayOverview.WeekDay) -> some View {
        VStack(spacing: CapyTheme.space4) {
            // Issue #1034: the weekday over the date, the same head as the strip in Plan.
            CapyWeekDayHeader(weekdaySymbol: weekdaySymbol(day.weekday), date: day.date, isToday: day.isToday)
            VStack(spacing: 3) {
                if day.sessions.isEmpty {
                    CapyWeekStrip.emptyDay
                        .frame(minHeight: 36)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(accessibilityLabel(day, session: nil))
                } else {
                    ForEach(day.sessions, id: \.id) { session in
                        Button { onSelect(session) } label: {
                            mark(session)
                                .frame(minWidth: CapyTheme.minTarget, minHeight: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.capyPress)
                        .accessibilityLabel(accessibilityLabel(day, session: session))
                    }
                }
            }
        }
    }

    private func mark(_ session: TodayOverview.Session) -> some View {
        let kind = session.isCycling ? "bicycle" : "dumbbell.fill"
        let symbol = differentiateWithoutColor && session.state == .completed ? "checkmark" : kind
        return CapyWeekMark(
            systemImage: symbol,
            color: session.isCycling ? CapyTheme.ride : CapyTheme.strength,
            state: markState(session.state)
        )
    }

    private func markState(_ state: TodayOverview.SessionState) -> CapyWeekMark.Status {
        switch state {
        case .completed: .done
        case .today: .today
        case .missed: .missed
        case .upcoming: .planned
        case .skipped: .skipped
        }
    }

    private func weekdaySymbol(_ weekday: Int) -> String {
        let symbols = BlockProgress.mondayFirstVeryShortWeekdaySymbols()
        return symbols.indices.contains(weekday) ? symbols[weekday] : ""
    }

    /// "Monday, strength missed" / "Friday, ride planned" / "Thursday, rest day".
    private func accessibilityLabel(_ day: TodayOverview.WeekDay, session: TodayOverview.Session?) -> String {
        let symbols = BlockProgress.mondayFirstWeekdaySymbols()
        let name = symbols.indices.contains(day.weekday) ? symbols[day.weekday] : ""
        guard let session else { return String(localized: "\(name), rest day") }
        let kind = session.isCycling ? String(localized: "ride") : String(localized: "strength")
        let state = switch session.state {
        case .completed: String(localized: "\(kind) done")
        case .today: String(localized: "\(kind) today")
        case .missed: String(localized: "\(kind) missed")
        case .upcoming: String(localized: "\(kind) planned")
        case .skipped: String(localized: "\(kind) skipped")
        }
        return "\(name), \(state)"
    }
}
