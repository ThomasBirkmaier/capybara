import SwiftUI
import SwiftData
import CapybaraTraining

// The ride half of a block in planning (issue #465, mockup "5 · Bike block in planning"):
// the week percentages, the ride rows with "Swap" and the picker sheet ("Add ride" sits in the
// week's menu, issue #1005). `PlanBlockScreen` places them; the mutations live in `RideBlockPlanner`.

// MARK: - Week percentages

/// One chip per week ("W1 ±0 %", "W2 +2 %", "W4 −10 %"); a tap picks the week, ± changes its
/// value in 1 % steps.
struct RideWeekScaleCard: View {
    let cycles: [TrainingCycle]
    @Binding var selectedID: UUID?
    let onChange: (TrainingCycle, Int) -> Void

    private var selected: TrainingCycle? {
        cycles.first { $0.id == selectedID } ?? cycles.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space12) {
            Text("Ride build-up per week")
                .capySubhead()
                .foregroundStyle(CapyTheme.muted)
            // One week needs no chip: it would only repeat the row below.
            if cycles.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: CapyTheme.space8) {
                        ForEach(cycles) { cycle in
                            chip(cycle)
                        }
                    }
                }
            }
            if let selected {
                CapyAdaptiveStack(stackedSpacing: CapyTheme.space8) {
                    Text(selected.name.isEmpty ? String(localized: "Week") : selected.name)
                        .font(.capyCardTitle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    RideStepper(
                        value: PercentFormat.signed(selected.rideScalePercent ?? 0),
                        canDecrease: (selected.rideScalePercent ?? 0) > RideBlockPlanner.scaleRange.lowerBound,
                        canIncrease: (selected.rideScalePercent ?? 0) < RideBlockPlanner.scaleRange.upperBound,
                        accessibilityName: String(localized: "Ride build-up of \(selected.name)")
                    ) { step in
                        onChange(selected, (selected.rideScalePercent ?? 0) + step)
                    }
                }
            }
        }
    }

    private func chip(_ cycle: TrainingCycle) -> some View {
        let isSelected = cycle.id == (selected?.id)
        let percent = PercentFormat.signed(cycle.rideScalePercent ?? 0)
        return Button {
            selectedID = cycle.id
        } label: {
            Text(verbatim: "\(cycle.name) \(percent)")
                .font(.capyLabel)
                .foregroundStyle(isSelected ? CapyTheme.accentText : CapyTheme.ink)
                .padding(.horizontal, CapyTheme.space12)
                .frame(minHeight: 36)
                .capyChipBackground(isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Ride rows

/// A ride in the block's list: the week strip's mark (issue #1034), weekday and name, the
/// structure strip of a library ride, and "Swap" while it is still planned. VoiceOver reads
/// "planned, Library · 52 min · 250–265 W" (resolved with the profile and the week, without the
/// day's form) after the name. A row of the week's `CapyRowGroup`; the caller adds the row chrome.
struct RidePlanRow: View {
    let day: TrainingDay
    let profile: PowerProfile?
    let mark: BlockDayMark
    let onOpen: () -> Void
    let onSwap: () -> Void
    /// Takes the ride out of its week; its long-press menu offers it, and VoiceOver as an action
    /// on the row (issue #1034).
    var onRemove: () -> Void = {}

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            Button(action: onOpen) {
                HStack(spacing: CapyTheme.space12) {
                    CapySessionRowMark(isCycling: true, mark: mark)
                    // Issue #1005: one line like the Ride tab's lists (#1000): weekday and name, and
                    // the structure strip for a library ride; VoiceOver still reads the caption.
                    Text(verbatim: titleLine)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                        .capySingleLine()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let template = day.rideTemplate {
                        RideTemplateStrip(template: template, height: 20)
                            .frame(width: 72)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: titleLine))
                .accessibilityValue(Text(verbatim: "\(CapySessionRowMark.spoken(mark)), \(caption)"))
            }
            .buttonStyle(.plain)
            .accessibilityActions {
                if RideBlockPlanner.isEditable(day) {
                    if day.rideTemplate != nil {
                        Button(String(localized: "Swap ride"), action: onSwap)
                    }
                    Button(String(localized: "Remove ride"), action: onRemove)
                }
            }
            if RideBlockPlanner.isEditable(day), day.rideTemplate != nil {
                Button("Swap", action: onSwap)
                    .font(.capyCaption.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
                    .buttonStyle(.plain)
            } else {
                CapyRowChevron()
            }
        }
    }

    private var title: String {
        day.rideName.isEmpty ? String(localized: "Ride") : day.rideName
    }

    private var titleLine: String {
        "\(day.date.formatted(.dateTime.weekday(.abbreviated))) · \(title)"
    }

    private var caption: String {
        var parts: [String] = []
        if day.rideTemplate != nil { parts.append(String(localized: "Library")) }
        parts.append(day.date.formatted(date: .abbreviated, time: .omitted))
        // Issue #942: the start time a plan gave the ride, while it is still planned.
        if let time = day.startTimeLabel { parts.append(time) }
        let seconds = day.plannedRideSeconds
        if seconds > 0 { parts.append(RideFormat.minutes(seconds)) }
        if let watts = Self.workRange(day.previewRideSegments(profile: profile)) {
            parts.append(RideFormat.range(watts, unit: "W", none: ""))
        }
        return parts.joined(separator: " · ")
    }

    /// The hardest target of the ride — what the row's watts show.
    static func workRange(_ segments: [RideSegment]) -> TargetCorridor.Range? {
        segments.compactMap(\.power).max { $0.upper < $1.upper }
    }
}

// MARK: - Picker sheet

/// What the picker does: add a ride to a week (a date to choose), or swap a planned one.
enum RidePickRequest: Identifiable {
    case add(cycleID: UUID)
    case swap(dayID: UUID)

    var id: String {
        switch self {
        case .add(let id): "add-\(id)"
        case .swap(let id): "swap-\(id)"
        }
    }
}

/// "From the library" as a sheet: Cancel, the title with the day as subtitle, the date (when
/// adding), the library list with search and chips, and a button that names the unit.
struct RidePickerSheet: View {
    let request: RidePickRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var cycles: [TrainingCycle]
    @Query private var days: [TrainingDay]
    @Query private var profiles: [AthleteProfile]
    @State private var selectedID: String?
    @State private var date: Date?

    private let calendar = Calendar.current

    private var cycle: TrainingCycle? {
        switch request {
        case .add(let id): cycles.first { $0.id == id }
        case .swap(let id): days.first { $0.id == id }?.cycle
        }
    }

    private var swapDay: TrainingDay? {
        guard case .swap(let id) = request else { return nil }
        return days.first { $0.id == id }
    }

    private var template: RideTemplate? {
        selectedID.flatMap { RideLibrary.template(id: $0, custom: profiles.ownProfile?.customRideTemplates ?? []) }
    }

    /// The week's dates that have no ride yet.
    private var freeDates: [Date] {
        guard let cycle, let block = cycle.block else { return [] }
        return RideBlockPlanner.weekDates(
            cycleDates: cycle.sortedDays.map(\.date), fallback: block.startDate, calendar: calendar
        ).filter { !RideBlockPlanner.hasRide(on: $0, in: block, calendar: calendar) }
    }

    private var subtitle: String {
        let week = cycle?.name ?? ""
        let day = swapDay?.date ?? date
        guard let day else { return week }
        let label = day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return String(localized: "for \(label) · \(week)")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                    if swapDay == nil { datePicker }
                    RideLibraryList(selectedID: selectedID) { selectedID = $0.id }
                    Text("Before each ride the day's form is added on top.")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.bottom, CapyTheme.sectionGap)
            }
            .background(CapyTheme.background)
            // Issue #879: dragging the list hides the keyboard, so no result stays behind it.
            .scrollDismissesKeyboard(.immediately)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("From the library").font(.capyCardTitle)
                        Text(subtitle).font(.capyCaption).foregroundStyle(CapyTheme.muted)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                PrimaryTintButton(title: confirmTitle, systemImage: "calendar.badge.plus", expands: true) {
                    confirm()
                }
                .disabled(template == nil || (swapDay == nil && date == nil))
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.vertical, CapyTheme.space8)
                // Opaque like DayPreviewSheet's, so the plan scrolls away behind the button instead of
                // showing through its translucent tint wash (design language §6).
                .background(CapyTheme.background)
            }
            .onAppear {
                if date == nil { date = freeDates.first }
                if selectedID == nil { selectedID = swapDay?.rideTemplateId }
            }
        }
    }

    private var datePicker: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            Text("Day")
                .capySubhead()
                .foregroundStyle(CapyTheme.muted)
            if freeDates.isEmpty {
                Text("Every day of this week already has a ride.")
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.muted)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: CapyTheme.space8) {
                        ForEach(freeDates, id: \.self) { option in
                            let isSelected = date.map { calendar.isDate($0, inSameDayAs: option) } ?? false
                            Button {
                                date = option
                            } label: {
                                Text(option.formatted(.dateTime.weekday(.abbreviated).day()))
                                    .font(.capyLabel)
                                    .fontWeight(isSelected ? .semibold : nil)
                                    .foregroundStyle(isSelected ? CapyTheme.accentText : CapyTheme.ink)
                                    .padding(.horizontal, CapyTheme.space12)
                                    .frame(minHeight: CapyTheme.minTarget)
                                    .capyChipBackground(isSelected: isSelected)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
            }
        }
    }

    private var confirmTitle: LocalizedStringKey {
        guard let template else { return "Choose a ride" }
        return swapDay == nil ? "Plan “\(template.name)”" : "Swap to “\(template.name)”"
    }

    private func confirm() {
        guard let template else { return }
        if let swapDay {
            RideBlockPlanner.swapRide(swapDay, to: template, context: modelContext)
        } else if let cycle, let date {
            RideBlockPlanner.addRide(template, on: date, to: cycle, calendar: calendar, context: modelContext)
        }
        dismiss()
    }
}
