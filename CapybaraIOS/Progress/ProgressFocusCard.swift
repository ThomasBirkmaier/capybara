import SwiftUI
import CapybaraTraining

/// "Where you stand" (issue #658): the top card of Progress once the athlete has set a focus with
/// Claude. Issue #978 (variant F1): almost no text. Issue #1146: the title is just "Focus"; Claude's
/// note, when it was set, when it begins, the weekly goals' tally over 12 weeks and how the figures
/// are read sit behind the info button. A focus that hasn't begun yet carries its start day as a
/// tag; one in force with a newer one waiting names that one's start under the title. Per lift and
/// for the bike its stance as a dot, now, and one bar (now filled, best pale, floor and goal as
/// ticks with their numbers below); one legend at the foot. A limited entry is grey and carries no
/// verdict; a value below its floor reads in the caution colour with a mark, one not recent with a
/// clock. VoiceOver reads each row as one sentence with everything the bar shows. Only displays;
/// the focus is set through Claude (a `kind: "focus"` plan file). Lifts the focus leaves out, and
/// the bike when it has rides, follow under "Not in the focus" with their six-week light. Every
/// row opens its page.
struct ProgressFocusCard: View {
    let version: AthleteFocusHistory.Version
    /// Issue #1146: the shown focus's start day while it hasn't begun (no focus is in force yet).
    var startsOn: Date?
    /// Issue #1146: the start day of a newer focus waiting while `version` is in force.
    var nextStartsOn: Date?
    let standing: FocusStanding
    /// The six-week light of every main lift.
    let lifts: [ProgressTrend.LiftTrend]
    /// The bike's light, nil without rides (and for a coached athlete).
    let ride: ProgressTrend.RideProgress?
    /// Names of the profile's main lifts, for focus entries without a trend yet.
    let liftNames: [UUID: String]
    let unit: UnitSystem
    let openLift: (UUID) -> Void
    /// Opens the bike's page; nil for a coached athlete, whose rides the bike's pages don't show
    /// (issue #724), so the bike's rows don't open anything there.
    var openBike: (() -> Void)?

    @State private var showsInfo = false

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                    header
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        showsInfo = true
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.capyRowTitle)
                            .foregroundStyle(CapyTheme.muted)
                            .frame(minWidth: CapyTheme.minTarget, minHeight: CapyTheme.minTarget, alignment: .trailing)
                            .contentShape(Rectangle())
                            .padding(.vertical, -CapyTheme.space12)
                    }
                    .buttonStyle(.capyPress)
                    .accessibilityLabel(Text("About this focus"))
                }
                ForEach(standing.items) { item in
                    FocusHairline()
                    itemRow(item)
                }
                if standing.items.isEmpty {
                    // A focus of weekly goals only: their tally stays on the card, else it'd look empty.
                    ForEach(standing.weekly) { row in
                        Text(verbatim: FocusText.weeklyTally(row))
                            .font(.capyLabel)
                            .foregroundStyle(CapyTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                others
                FocusLegend(goalDate: goalDate)
            }
        }
        .sheet(isPresented: $showsInfo) {
            FocusInfoSheet(
                note: version.focus.note, applied: FocusText.applied(version),
                weekly: standing.weekly.map(FocusText.weeklyTally)
            )
            .presentationDetents([.medium, .large])
        }
    }

    /// "Focus", with the start day as a tag while it hasn't begun, and under it the start of a newer
    /// focus waiting (#1146).
    private var header: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                Text("Focus")
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.ink)
                if let startsOn {
                    CapyTag(label: String(localized: "from \(FocusText.day(startsOn))"))
                }
            }
            if let nextStartsOn {
                Text("Next focus from \(FocusText.day(nextStartsOn))")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// The deadline shown in the legend: the one all goals share, else none.
    /// Review CR28: a goal without a date means no date is shared.
    private var goalDate: Date? {
        let dates = standing.items.compactMap { $0.entry.goal }.map(\.by)
        guard !dates.contains(where: { $0 == nil }) else { return nil }
        let distinct = Set(dates.compactMap { $0 })
        return distinct.count == 1 ? distinct.first : nil
    }

    @ViewBuilder
    private func itemRow(_ item: FocusStanding.Item) -> some View {
        switch item.subject {
        case .lift(let id):
            Button {
                openLift(id)
            } label: {
                FocusItemRow(
                    item: item, name: liftNames[id] ?? lifts.first { $0.id == id }?.name ?? "", unit: unit
                )
            }
            .buttonStyle(.capyPress)
        case .ride:
            if let openBike {
                Button(action: openBike) {
                    FocusItemRow(item: item, name: String(localized: "Bike"), unit: unit)
                }
                .buttonStyle(.capyPress)
            } else {
                FocusItemRow(item: item, name: String(localized: "Bike"), unit: unit, opensPage: false)
            }
        }
    }

    /// The main lifts the focus leaves out, and the bike when it does and there are rides, with
    /// their six-week light.
    @ViewBuilder private var others: some View {
        let otherLifts = lifts.filter { lift in !version.focus.lifts.contains { $0.exerciseId == lift.id } }
        let otherRide = version.focus.ride == nil ? ride : nil
        if !otherLifts.isEmpty || otherRide != nil {
            FocusHairline()
            Text("Not in the focus")
                .capySubhead()
                .foregroundStyle(CapyTheme.muted)
            ForEach(otherLifts) { lift in
                Button {
                    openLift(lift.id)
                } label: {
                    otherRow(
                        name: lift.name,
                        value: lift.trend.latest.map { FocusText.value($0.value, isRide: false, unit: unit) },
                        trend: lift.trend, isLift: true
                    )
                }
                .buttonStyle(.capyPress)
            }
            if let otherRide, let openBike {
                Button(action: openBike) {
                    otherRow(
                        name: String(localized: "Bike"), value: ProgressText.ftp(otherRide.ftp),
                        trend: otherRide.ftp, isLift: false
                    )
                }
                .buttonStyle(.capyPress)
            }
        }
    }

    private func otherRow(name: String, value: String?, trend: ProgressTrend.Trend, isLift: Bool) -> some View {
        HStack(spacing: CapyTheme.space8) {
            CapyAdaptiveStack(spacing: CapyTheme.space8) {
                HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                    Text(name)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                    if let value {
                        ValueUnitText(formatted: value, emphasis: .planned)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CapyTag(label: ProgressText.direction(trend, isLift: isLift), tint: ProgressText.tint(trend.direction))
            }
            CapyRowChevron()
        }
        .frame(minHeight: CapyTheme.minTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The hairline between the card's parts.
private struct FocusHairline: View {
    var body: some View {
        Rectangle()
            .fill(CapyTheme.separator)
            .frame(height: CapyTheme.hairlineWidth)
            .accessibilityHidden(true)
    }
}

// MARK: - One lift or the bike

/// Stance dot, name, now and chevron on top; below, the bar with the floor's and the goal's
/// numbers under their ticks. No other text (#978): VoiceOver reads it all as one sentence.
private struct FocusItemRow: View {
    let item: FocusStanding.Item
    let name: String
    let unit: UnitSystem
    /// Whether the row opens a page: then a chevron and the button trait.
    var opensPage = true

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
                FocusStanceDot(item: item)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                Text(name)
                    .font(.capyRowTitle)
                    .foregroundStyle(item.isLimited ? CapyTheme.muted : CapyTheme.ink)
                Spacer(minLength: CapyTheme.space8)
                if let current = item.current {
                    if item.isBelowFloor {
                        Image(systemName: "arrow.down")
                            .font(.capyCaption.weight(.semibold))
                            .foregroundStyle(CapyTheme.cautionText)
                    } else if !item.currentIsRecent {
                        Image(systemName: "clock")
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.faint)
                    }
                    // The value strong, its unit small (§3); a limited or old one reads quiet.
                    ValueUnitText(
                        formatted: FocusText.value(current.value, isRide: isRide, unit: unit),
                        emphasis: item.isLimited || !item.currentIsRecent ? .planned : .done,
                        tint: item.isBelowFloor ? CapyTheme.cautionText : nil
                    )
                }
                if opensPage {
                    CapyRowChevron()
                }
            }
            if item.scale != nil {
                FocusBar(item: item, tint: tint)
                FocusTickLabels(item: item, isRide: isRide, unit: unit)
            }
        }
        .frame(minHeight: CapyTheme.minTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(Text(verbatim: FocusText.spoken(item, isRide: isRide, unit: unit)))
        .accessibilityAddTraits(opensPage ? .isButton : [])
    }
}

/// The stance as a dot (#978): build in `success`, maintain neutral, limited faint.
private struct FocusStanceDot: View {
    let item: FocusStanding.Item

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }

    private var color: Color {
        if item.isLimited { return CapyTheme.faint }
        return item.entry.stance == .build ? CapyTheme.success : CapyTheme.muted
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
        // Issue #1146: the bars all share one height. The ticks are taller than the track and used to
        // sit in the same ZStack, which then grew to their height and stretched the flexible track
        // shapes with it, so a bar with a floor or goal drew thicker. Now the track has a fixed
        // height and the ticks lie over it without taking part in its size.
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
            }
            .frame(width: width, height: Self.height, alignment: .leading)
            .overlay(alignment: .leading) {
                ZStack(alignment: .leading) {
                    if let floor = item.entry.floor {
                        let color = item.isLimited ? CapyTheme.muted : CapyTheme.caution
                        tick(at: width * item.position(of: floor), color: color)
                    }
                    if let goal = item.entry.goal?.value {
                        let color = item.isLimited ? CapyTheme.muted : CapyTheme.success
                        tick(at: width * item.position(of: goal), color: color)
                    }
                }
                .frame(width: width, height: Self.height, alignment: .leading)
            }
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }

    /// The track's height; every bar has it.
    static let height: CGFloat = 10

    private func tick(at x: CGFloat, color: Color) -> some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(color)
            .frame(width: 3, height: Self.height + 4)
            .offset(x: max(0, x - 1.5))
    }
}

/// The floor's and the goal's numbers under their ticks (#978). Too close to stand apart, the
/// goal's moves right of the floor's; at the accessibility text sizes both stand in one line.
private struct FocusTickLabels: View {
    let item: FocusStanding.Item
    let isRide: Bool
    let unit: UnitSystem

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var floorText: String? {
        item.entry.floor.map { FocusText.number($0, isRide: isRide, unit: unit) }
    }

    private var goalText: String? {
        item.entry.goal.map { FocusText.number($0.value, isRide: isRide, unit: unit) }
    }

    var body: some View {
        if floorText != nil || goalText != nil {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: CapyTheme.space12) {
                    if let floorText { label(floorText, color: CapyTheme.muted) }
                    if let goalText { label(goalText, color: CapyTheme.success) }
                }
                .accessibilityHidden(true)
            } else {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    let floorX = item.entry.floor.map { width * item.position(of: $0) }
                    let goalX = item.entry.goal.map { width * item.position(of: $0.value) }
                    ZStack(alignment: .topLeading) {
                        if let floorText, let floorX {
                            label(floorText, color: CapyTheme.muted)
                                .fixedSize()
                                .position(x: clamped(floorX, width: width), y: 8)
                        }
                        if let goalText, let goalX {
                            let apart = floorX.map { goalX - $0 } ?? .infinity
                            label(goalText, color: CapyTheme.success)
                                .fixedSize()
                                .position(x: clamped(apart < 40 ? goalX + (40 - apart) : goalX, width: width), y: 8)
                        }
                    }
                }
                .frame(height: 16)
                .accessibilityHidden(true)
            }
        }
    }

    private func label(_ text: String, color: Color) -> some View {
        Text(verbatim: text)
            .font(.capyCaption)
            .monospacedDigit()
            .foregroundStyle(item.isLimited ? CapyTheme.muted : color)
    }

    /// Keeps a label's centre 16 pt inside the bar's ends, so it isn't cut off.
    private func clamped(_ x: CGFloat, width: CGFloat) -> CGFloat {
        min(max(x, 16), max(16, width - 16))
    }
}

/// One legend for every bar at the card's foot (#978): the goal with its deadline when they
/// share one, the floor, the best.
private struct FocusLegend: View {
    let goalDate: Date?

    var body: some View {
        CapyFlow(spacing: CapyTheme.space12) {
            key(tick: CapyTheme.success, label: goalDate.map {
                String(localized: "Goal \($0.formatted(.dateTime.day().month(.abbreviated)))")
            } ?? String(localized: "Goal"))
            key(tick: CapyTheme.caution, label: String(localized: "Floor"))
            HStack(spacing: CapyTheme.space4) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(CapyTheme.strength.opacity(0.25))
                    .frame(width: 12, height: 8)
                Text("Best")
            }
        }
        .font(.capyCaption)
        .foregroundStyle(CapyTheme.muted)
        .accessibilityHidden(true)
    }

    private func key(tick: Color, label: String) -> some View {
        HStack(spacing: CapyTheme.space4) {
            RoundedRectangle(cornerRadius: 1)
                .fill(tick)
                .frame(width: 3, height: 12)
            Text(verbatim: label)
        }
    }
}

/// Behind the card's info button (#978, #1146): Claude's note, when the focus was set and when it
/// begins, each weekly goal's tally over the last 12 weeks, and how the figures are read.
private struct FocusInfoSheet: View {
    let note: String?
    let applied: String
    let weekly: [String]
    @Environment(\.dismiss) private var dismiss

    private var trimmedNote: String? {
        guard let text = note?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CapyTheme.space12) {
                    if let trimmedNote {
                        Text(verbatim: trimmedNote)
                            .font(.capyCardTitle)
                            .foregroundStyle(CapyTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(verbatim: applied)
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                    if !weekly.isEmpty {
                        VStack(alignment: .leading, spacing: CapyTheme.space4) {
                            ForEach(weekly, id: \.self) { line in
                                Text(verbatim: line)
                                    .font(.capyLabel)
                                    .foregroundStyle(CapyTheme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    Text("""
                        The bar shows now filled, your best so far pale, your floor and your goal \
                        as ticks. Now is the running 1RM estimate from your rated sets. For the \
                        bike, now is the FTP estimate from your heart rate as 20 minutes (without \
                        one, the best 20 minutes of the last 6 weeks). A clock marks a value whose \
                        last session is a while ago. A weekly goal counts the sessions done. Claude \
                        sets the focus and when it begins; ask it to change it.
                        """)
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(CapyTheme.screenMargin)
            }
            .background(CapyTheme.background)
            .navigationTitle("About this focus")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
