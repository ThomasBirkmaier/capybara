import SwiftUI
import CapybaraTraining

/// "Where you stand" (issue #658): the top card of Progress once the athlete has set a focus with
/// Claude. Per weekly goal the last 12 weeks met or not; per lift and for the bike its stance, now,
/// best, goal and floor on one bar, with the six-week direction of the old light card as a second
/// line. A limited entry is grey and carries no verdict. Only displays; the focus is set through
/// Claude (a `kind: "focus"` plan file). Lifts the focus leaves out keep their light below.
struct ProgressFocusCard: View {
    let version: AthleteFocusHistory.Version
    let standing: FocusStanding
    /// The six-week light of every main lift with history.
    let lifts: [ProgressTrend.LiftTrend]
    let ride: ProgressTrend.RideProgress?
    /// Names of the profile's main lifts, for focus entries without a trend yet.
    let liftNames: [UUID: String]
    let unit: UnitSystem
    let openLift: (UUID) -> Void

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack(alignment: .firstTextBaseline) {
                    StatsCardTitle("Where you stand")
                    Spacer(minLength: CapyTheme.space8)
                    Text(FocusText.applied(version))
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
                if let note = version.focus.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                    Text(verbatim: note)
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(standing.weekly) { row in
                    FocusWeeklyRow(row: row)
                }
                ForEach(standing.items) { item in
                    itemRow(item)
                }
                let others = lifts.filter { lift in !version.focus.lifts.contains { $0.exerciseId == lift.id } }
                if !others.isEmpty {
                    Text("Not in the focus")
                        .capySubhead()
                        .foregroundStyle(CapyTheme.muted)
                        .padding(.top, CapyTheme.space4)
                    ForEach(others) { lift in
                        Button {
                            openLift(lift.id)
                        } label: {
                            otherLiftRow(lift)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("""
                    Now is the running 1RM estimate from your rated sets with its spread, best its \
                    highest so far. Bike: now is the FTP estimate from your heart rate as 20 minutes \
                    with its spread (without one, best 20 minutes of the last 6 weeks). Claude sets \
                    the focus; ask it to change it.
                    """)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func itemRow(_ item: FocusStanding.Item) -> some View {
        switch item.subject {
        case .lift(let id):
            Button {
                openLift(id)
            } label: {
                FocusItemRow(
                    item: item, name: liftNames[id] ?? lifts.first { $0.id == id }?.name ?? "",
                    unit: unit, trend: lifts.first { $0.id == id }.map { ProgressText.direction($0.trend) },
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
        case .ride:
            FocusItemRow(
                item: item, name: String(localized: "Bike"), unit: unit,
                trend: ride.map { ride in
                    String(localized: "\(ride.unitName): \(ProgressText.direction(ride.efficiency, isLift: false))")
                },
                showsChevron: false
            )
        }
    }

    private func otherLiftRow(_ lift: ProgressTrend.LiftTrend) -> some View {
        HStack(spacing: CapyTheme.space8) {
            CapyAdaptiveStack(spacing: CapyTheme.space8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lift.name)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                    if let latest = lift.trend.latest {
                        Text(verbatim: ProgressText.weight(latest.value, unit: unit))
                            .font(.capyRowSubtitle)
                            .monospacedDigit()
                            .foregroundStyle(CapyTheme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CapyTag(label: ProgressText.direction(lift.trend), tint: ProgressText.tint(lift.trend.direction))
            }
            Image(systemName: "chevron.right")
                .font(.capyCaption.weight(.semibold))
                .foregroundStyle(CapyTheme.faint)
        }
        .frame(minHeight: CapyTheme.minTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - One lift or the bike

/// Name, stance tag and now on top; the bar (now filled, best, floor and goal marked); below,
/// best, goal and floor in words and the six-week direction.
private struct FocusItemRow: View {
    let item: FocusStanding.Item
    let name: String
    let unit: UnitSystem
    let trend: String?
    let showsChevron: Bool

    private var isRide: Bool { item.subject == .ride }
    /// The bar in the item's data color (#957): strength for a lift, ride for the bike; a
    /// limited one grey.
    private var tint: Color {
        if item.isLimited { return CapyTheme.faint }
        return isRide ? CapyTheme.ride : CapyTheme.strength
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                Text(name)
                    .font(.capyRowTitle)
                    .foregroundStyle(item.isLimited ? CapyTheme.muted : CapyTheme.ink)
                CapyTag(label: FocusText.stance(item), tint: FocusText.tint(item))
                Spacer(minLength: CapyTheme.space8)
                if let current = item.current {
                    // The value strong, its unit small (§3); a limited one reads quiet.
                    ValueUnitText(
                        formatted: FocusText.value(current.value, isRide: isRide, unit: unit),
                        emphasis: item.isLimited ? .planned : .done
                    )
                }
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.capyCaption.weight(.semibold))
                        .foregroundStyle(CapyTheme.faint)
                }
            }
            if item.scale != nil {
                FocusBar(item: item, tint: tint)
                    .frame(height: 10)
                    .accessibilityHidden(true)
            }
            Text(verbatim: FocusText.details(item, isRide: isRide, unit: unit))
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let trend, !item.isLimited {
                Text(verbatim: trend)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
        .frame(minHeight: CapyTheme.minTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The bar of one item: the track up to the best, now filled, floor and goal as ticks; flat
/// bars at a small radius (#957), the floor in the caution color, the goal in `success`.
private struct FocusBar: View {
    let item: FocusStanding.Item
    let tint: Color

    private var track: RoundedRectangle {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                track
                    .fill(CapyTheme.surfaceRaised)
                if let best = item.best {
                    track
                        .fill(tint.opacity(0.25))
                        .frame(width: width * item.position(of: best.value))
                }
                if let current = item.current {
                    track
                        .fill(tint)
                        .frame(width: max(6, width * item.position(of: current.value)))
                }
                if let floor = item.entry.floor {
                    let color = item.isLimited ? CapyTheme.muted : CapyTheme.caution
                    tick(at: width * item.position(of: floor), color: color)
                }
                if let goal = item.entry.goal?.value {
                    let color = item.isLimited ? CapyTheme.muted : CapyTheme.success
                    tick(at: width * item.position(of: goal), color: color)
                }
            }
        }
    }

    private func tick(at x: CGFloat, color: Color) -> some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(color)
            .frame(width: 3, height: 14)
            .offset(x: max(0, x - 1.5))
    }
}

// MARK: - Weekly goal

/// "Bike every week ≥ 3 h": this week's value and the last 12 weeks as small squares.
private struct FocusWeeklyRow: View {
    let row: FocusStanding.WeeklyRow

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                Text(FocusText.weeklyTitle(row.goal))
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                Spacer(minLength: CapyTheme.space8)
                if let current = row.weeks.last {
                    ValueUnitText(formatted: FocusText.weeklyValue(current.value, row.goal.measure))
                    Text("this week")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            HStack(spacing: 4) {
                ForEach(row.weeks, id: \.start) { week in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(color(week.state))
                        .overlay {
                            if week.state == .open {
                                RoundedRectangle(cornerRadius: 3)
                                    .strokeBorder(CapyTheme.success.opacity(0.6), lineWidth: 1.5)
                            }
                        }
                        .frame(height: 14)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            Text("Reached in \(row.metCount) of the last \(row.weeks.count) weeks")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    private func color(_ state: FocusStanding.WeekState) -> Color {
        switch state {
        case .met: return CapyTheme.success
        case .missed: return CapyTheme.surfaceRaised
        case .open: return .clear
        }
    }
}

// MARK: - Text

/// The focus card's and the import preview's wording.
enum FocusText {
    /// "Set 25 Nov with Claude"
    static func applied(_ version: AthleteFocusHistory.Version) -> String {
        let day = version.appliedAt.formatted(.dateTime.day().month(.abbreviated))
        if let author = version.createdBy?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
            return String(localized: "Set \(day) with \(author)")
        }
        return String(localized: "Set \(day)")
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

    /// "142.5 kg", "180 W"
    static func value(_ value: Double, isRide: Bool, unit: UnitSystem) -> String {
        if isRide { return String(localized: "\(Int(value.rounded())) W") }
        let rounded = unit.toKg((unit.fromKg(value) * 10).rounded() / 10)
        return "\(IOSFormat.weight(rounded, unit: unit)) \(unit.unitLabel)"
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
