import SwiftUI
import SwiftData
import CapybaraTraining

/// Every ridden ride of the own profile by month, newest first (issue #483) — the Ride
/// tab's "All ›" next to "Recent rides". Single rides have no block of their own to show up in
/// History, so they are found here; a row opens the ride like the recent rides do. Imported
/// rides (issue #592) sit among them by date. A search field above finds a ride by its name or
/// description (issue #622). Issue #1022: the import of activities sits in the bar, and while
/// an imported activity isn't a ride, "Rides / All" above the search adds the other sports.
struct AllRidesScreen: View {
    @Environment(AppRouter.self) private var router
    @Query private var profiles: [AthleteProfile]
    @Query private var days: [TrainingDay]
    @Query private var activities: [ExternalActivity]
    @State private var search = ""
    @State private var scope = RideListScope.rides

    var body: some View {
        let hasOtherSports = RideEntry.hasOtherSports(activities)
        // The filter only exists while there is something else; without it the list is rides.
        let listed = hasOtherSports ? scope : .rides
        let entries = RideEntry.entries(
            days: days, activities: activities, profileID: profiles.ownProfile?.id, scope: listed
        )
        let months = RideEntry.byMonth(entries.filter { $0.matches(search) })
        ScrollView {
            LazyVStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
                if entries.isEmpty, !hasOtherSports {
                    CapyEmptyState.page("No rides yet", message: "Your rides appear here.")
                } else {
                    if hasOtherSports {
                        Picker("Show", selection: $scope) {
                            Text("Rides").tag(RideListScope.rides)
                            Text("All").tag(RideListScope.all)
                        }
                        .pickerStyle(.segmented)
                    }
                    RideSearchField(text: $search, prompt: listed == .all ? "Search activities" : "Search rides")
                    if entries.isEmpty {
                        CapyEmptyState.row("Your rides appear here.", systemImage: "bicycle", framed: true)
                    } else if months.isEmpty {
                        CapyEmptyState.row(
                            listed == .all ? "No activities match." : "No rides match.",
                            systemImage: "magnifyingglass", framed: true
                        )
                    }
                }
                ForEach(months) { month in
                    Text(month.start.formatted(.dateTime.month(.wide).year()))
                        .capySectionTitle()
                        .foregroundStyle(CapyTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, CapyTheme.space24)
                    // Issue #957: a month's rides share one card.
                    CapyRowGroup {
                        ForEach(Array(month.entries.enumerated()), id: \.element.id) { index, ride in
                            if index > 0 { CapyRowDivider() }
                            RideEntryRow(entry: ride, showsSport: listed == .all)
                        }
                    }
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        // Issue #879: dragging the list hides the keyboard, so no result stays behind it.
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("All rides")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    router.ridePath.append(.importActivities)
                } label: {
                    Label("Import activities", systemImage: "square.and.arrow.down")
                }
            }
        }
    }
}

/// A row of the Ride tab's lists (issue #592): a trained ride opens read-only like before, an
/// imported one its figures. Issue #1022: `showsSport` leads each row with its sport's symbol,
/// for the list under "All" where other sports sit among the rides.
struct RideEntryRow: View {
    let entry: RideEntry
    var showsSport = false
    @Environment(AppRouter.self) private var router

    private var sport: ActivitySport? { showsSport ? entry.sport : nil }

    var body: some View {
        switch entry {
        case .trained(let day):
            Button {
                router.openWorkout(dayID: day.id, readOnly: true)
            } label: {
                RideListRow(ride: day, sport: sport)
            }
            .buttonStyle(.plain)
        case .imported(let activity):
            Button {
                router.ridePath.append(.activity(activity.id))
            } label: {
                ImportedRideRow(activity: activity, sport: sport)
            }
            .buttonStyle(.plain)
        }
    }
}

/// One ridden ride (issue #1000): its name and, at the end, the day it was ridden; duration and
/// power stay on its page and in what VoiceOver reads.
struct RideListRow: View {
    let ride: TrainingDay
    /// The sport to lead the row with, under "All" (issue #1022).
    var sport: ActivitySport?

    var body: some View {
        RideNameDateRow(
            title: ride.rideName.isEmpty ? String(localized: "Ride") : ride.rideName,
            date: RideHistory.riddenAt(ride),
            details: details,
            sport: sport
        )
    }

    /// "45 min · 182 W"
    private var details: String {
        var parts: [String] = []
        if let seconds = ride.rideResult?.durationSeconds ?? ride.durationSeconds {
            parts.append(RideFormat.minutes(Int(clampingRounded: seconds)))
        }
        if let power = ride.rideResult?.avgPower { parts.append("\(Int(clampingRounded: power)) W") }
        return parts.joined(separator: " · ")
    }
}

/// The one-line row of a ride in the Ride tab's lists (issue #1000): the name, the day ("15 Dec",
/// with the year when it isn't this one) and the chevron. No grey caption line: the list is for
/// finding a ride, its page holds the figures. VoiceOver reads name, full date and `details`.
struct RideNameDateRow: View {
    let title: String
    let date: Date
    /// "60 min · 158 W", read by VoiceOver only.
    let details: String
    /// Issue #1022: the sport's grey symbol before the title, and its name for VoiceOver, in the
    /// list under "All" where other sports sit among the rides; nil elsewhere.
    var sport: ActivitySport?

    private var shortDate: String {
        let calendar = Calendar.current
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return calendar.isDate(date, equalTo: .now, toGranularity: .year)
            ? date.formatted(style)
            : date.formatted(style.year())
    }

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            if let sport {
                CapyIconBadge(systemImage: sport.symbolName)
            }
            Text(title)
                .font(.capyRowTitle.weight(.medium))
                .foregroundStyle(CapyTheme.ink)
                .capySingleLine()
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(shortDate)
                .font(.capyRowSubtitle)
                .foregroundStyle(CapyTheme.muted)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
            CapyRowChevron()
        }
        // Issue #957: a row of the one list card (`CapyRowGroup`), no card of its own.
        .padding(.horizontal, CapyTheme.cardPadding)
        .padding(.vertical, CapyTheme.space12)
        .frame(minHeight: CapyTheme.rowHeight)
        .background(CapyTheme.surface)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(accessibilityValue))
    }

    private var accessibilityValue: String {
        let day = date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        let parts = [sport?.label, day, details.isEmpty ? nil : details].compactMap { $0 }
        return parts.joined(separator: ", ")
    }
}
