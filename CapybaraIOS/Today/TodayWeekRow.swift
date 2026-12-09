import SwiftUI
import CapybaraTraining

/// "This week" on the Today tab (issue #512): Monday to Sunday as one row, each day showing its
/// sessions as small kind glyphs (dumbbell / bicycle) in their state — done filled, today white,
/// missed ringed in the caution yellow, upcoming outlined. Each session is a button; what a tap does is the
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

    /// The weekday label over one glyph per session; each session is its own button, so a day
    /// with a strength and a ride session reaches both.
    private func dayCell(_ day: TodayOverview.WeekDay) -> some View {
        VStack(spacing: CapyTheme.space4) {
            Text(verbatim: weekdaySymbol(day.weekday))
                .font(.caption.weight(.bold))
                .foregroundStyle(day.isToday ? Color.primary : Color.secondary)
                .accessibilityHidden(true)
            VStack(spacing: 3) {
                if day.sessions.isEmpty {
                    Circle()
                        .fill(CapyTheme.surfaceRaised)
                        .frame(width: 32, height: 32)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(accessibilityLabel(day, session: nil))
                } else {
                    ForEach(day.sessions, id: \.id) { session in
                        Button { onSelect(session) } label: {
                            glyph(session)
                                .frame(minWidth: CapyTheme.minTarget, minHeight: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(accessibilityLabel(day, session: session))
                    }
                }
            }
        }
    }

    private func glyph(_ session: TodayOverview.Session) -> some View {
        let kind = session.isCycling ? "bicycle" : "dumbbell.fill"
        let symbol = differentiateWithoutColor && session.state == .completed ? "checkmark" : kind
        let style = GlyphStyle(session.state)
        return Circle()
            .fill(style.fill)
            .overlay {
                Circle().strokeBorder(style.ring, lineWidth: 1.5)
            }
            .overlay {
                Image(systemName: style.isSkipped ? "xmark" : symbol)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(style.foreground)
            }
            .frame(width: 32, height: 32)
    }

    private struct GlyphStyle {
        var fill: AnyShapeStyle
        var ring: Color
        var foreground: Color
        var isSkipped = false

        init(_ state: TodayOverview.SessionState) {
            switch state {
            case .completed:
                fill = AnyShapeStyle(CapyTheme.accent)
                ring = .clear
                foreground = .white
            case .today:
                fill = AnyShapeStyle(Color.primary)
                ring = .clear
                foreground = CapyTheme.background
            case .missed:
                fill = AnyShapeStyle(CapyTheme.caution.opacity(0.14))
                ring = CapyTheme.caution.opacity(0.7)
                foreground = CapyTheme.caution
            case .upcoming:
                fill = AnyShapeStyle(CapyTheme.surfaceRaised)
                ring = .clear
                foreground = .secondary
            case .skipped:
                fill = AnyShapeStyle(CapyTheme.surfaceRaised)
                ring = .clear
                foreground = .secondary
                isSkipped = true
            }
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
