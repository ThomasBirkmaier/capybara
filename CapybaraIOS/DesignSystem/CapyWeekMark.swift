import SwiftUI
import CapybaraTraining

/// One session in a week strip (design language §6 "Week strip", issue #956): a fine 30 pt
/// circle in the session's data color (`strength` or `ride`). Done is a full disc with the
/// symbol in the ground's color (issue #1068: the former 15 % fill was hard to tell from the
/// ring); planned (and today's) only a 1.25 pt ring at 55 %; missed rings in
/// the caution yellow; skipped is a `faint` ring with an ✕. Today itself is marked at the date
/// (`capyWeekDayLabel(isToday:)`), not on the session.
struct CapyWeekMark: View {
    enum Status: Equatable {
        case done, planned, today, missed, skipped
    }

    let systemImage: String
    /// The session's data color: `CapyTheme.strength` or `CapyTheme.ride`.
    let color: Color
    let state: Status
    var size: CGFloat = CapyWeekStrip.markSize

    var body: some View {
        Circle()
            .fill(fill)
            .overlay {
                Circle().strokeBorder(ring, lineWidth: CapyWeekStrip.ringWidth)
            }
            .overlay {
                Image(systemName: state == .skipped ? "xmark" : systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(foreground)
            }
            .frame(width: size, height: size)
    }

    private var fill: Color {
        switch state {
        case .done: color
        case .missed: CapyTheme.caution.opacity(0.14)
        case .planned, .today, .skipped: .clear
        }
    }

    private var ring: Color {
        switch state {
        case .done: .clear
        case .planned, .today: color.opacity(0.55)
        case .missed: CapyTheme.caution.opacity(0.7)
        case .skipped: CapyTheme.faint
        }
    }

    private var foreground: Color {
        switch state {
        case .done: CapyTheme.background
        case .planned, .today: color
        case .missed: CapyTheme.cautionText
        case .skipped: CapyTheme.muted
        }
    }
}

/// The shared measures of the week strips on Today and in Plan (issue #956).
enum CapyWeekStrip {
    /// A session's circle.
    static let markSize: CGFloat = 30
    /// The ring of a planned session.
    static let ringWidth: CGFloat = 1.25
    /// The dot that stands for a day without a session.
    static let emptyDotSize: CGFloat = 3

    /// A day without a session: a 3 pt `faint` dot in the room of a mark.
    static var emptyDay: some View {
        Circle()
            .fill(CapyTheme.faint)
            .frame(width: emptyDotSize, height: emptyDotSize)
            .frame(width: markSize, height: markSize)
    }
}

extension View {
    /// A week strip's weekday letter or date (issue #956): today's sits in a small `ink` circle
    /// with the ground's color as text, the other days are `muted`. The circle grows into a
    /// capsule with large type, so the label never clips.
    func capyWeekDayLabel(isToday: Bool, diameter: CGFloat = 20) -> some View {
        modifier(CapyWeekDayLabel(isToday: isToday, diameter: diameter))
    }
}

private struct CapyWeekDayLabel: ViewModifier {
    let isToday: Bool
    let diameter: CGFloat

    func body(content: Content) -> some View {
        if isToday {
            content
                .foregroundStyle(CapyTheme.background)
                .padding(.horizontal, 4)
                .frame(minWidth: diameter, minHeight: diameter)
                .background(Capsule().fill(CapyTheme.ink))
        } else {
            content
                .foregroundStyle(CapyTheme.muted)
                .frame(minHeight: diameter)
        }
    }
}

extension CapyWeekMark.Status {
    /// A session's mark on a block's page (issue #1034), as `BlockDayMark` works it out.
    init(_ mark: BlockDayMark) {
        switch mark {
        case .done: self = .done
        case .planned: self = .planned
        case .today: self = .today
        case .missed: self = .missed
        case .skipped: self = .skipped
        }
    }
}

/// The week strip's mark at the head of a session's row on a block's page (issue #1034): the
/// strength or ride circle in the state `BlockDayMark` gives it, so the block's weeks read like
/// the strips on Today and in Plan. With "Differentiate Without Color" a done session shows a
/// check, as on Today.
struct CapySessionRowMark: View {
    let isCycling: Bool
    let mark: BlockDayMark

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        let kind = isCycling ? "bicycle" : "dumbbell.fill"
        CapyWeekMark(
            systemImage: differentiateWithoutColor && mark == .done ? "checkmark" : kind,
            color: isCycling ? CapyTheme.ride : CapyTheme.strength,
            state: CapyWeekMark.Status(mark)
        )
        .accessibilityHidden(true)
    }

    /// "done", "planned", "today", "missed", "skipped": what VoiceOver reads after the row's title.
    static func spoken(_ mark: BlockDayMark) -> String {
        switch mark {
        case .done: String(localized: "done")
        case .planned: String(localized: "planned")
        case .today: String(localized: "today")
        case .missed: String(localized: "missed")
        case .skipped: String(localized: "skipped")
        }
    }
}

/// A day's head in the week strips on Today and in Plan (issue #1034, the same in both): the
/// weekday letter, `ink` on today and `muted` otherwise, over the date, today's in the small `ink`
/// circle (`capyWeekDayLabel`). VoiceOver reads the day with its sessions instead.
struct CapyWeekDayHeader: View {
    let weekdaySymbol: String
    let date: Date
    let isToday: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(verbatim: weekdaySymbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isToday ? CapyTheme.ink : CapyTheme.muted)
            Text(verbatim: date.formatted(.dateTime.day()))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .capyWeekDayLabel(isToday: isToday, diameter: 24)
        }
        .accessibilityHidden(true)
    }
}
