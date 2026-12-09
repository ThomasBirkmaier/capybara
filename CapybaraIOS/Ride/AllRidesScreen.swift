import SwiftUI
import SwiftData
import CapybaraTraining

/// Every ridden ride of the own profile by month, newest first (issue #483) — the Ride
/// tab's "All ›" next to "Recent rides". Single rides have no block of their own to show up in
/// History, so they are found here; a row opens the ride like the recent rides do. Imported
/// rides (issue #592) sit among them by date. A search field above finds a ride by its name or
/// description (issue #622).
struct AllRidesScreen: View {
    @Query private var profiles: [AthleteProfile]
    @Query private var days: [TrainingDay]
    @Query private var activities: [ExternalActivity]
    @State private var search = ""

    var body: some View {
        let rides = RideEntry.rides(days: days, activities: activities, profileID: profiles.ownProfile?.id)
        let months = RideEntry.byMonth(rides.filter { $0.matches(search) })
        ScrollView {
            LazyVStack(alignment: .leading, spacing: CapyTheme.space8) {
                if rides.isEmpty {
                    Text("Your rides appear here.")
                        .font(.capyBody)
                        .foregroundStyle(.secondary)
                } else {
                    RideSearchField(text: $search)
                    if months.isEmpty {
                        Text("No rides match.")
                            .font(.capyBody)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(months) { month in
                    Text(month.start.formatted(.dateTime.month(.wide).year()))
                        .capyOverline()
                        .foregroundStyle(.secondary)
                        .padding(.top, CapyTheme.space12)
                    ForEach(month.entries) { ride in
                        RideEntryRow(entry: ride)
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
    }
}

/// A row of the Ride tab's lists (issue #592): a trained ride opens read-only like before, an
/// imported one its figures.
struct RideEntryRow: View {
    let entry: RideEntry
    @Environment(AppRouter.self) private var router

    var body: some View {
        switch entry {
        case .trained(let day):
            Button {
                router.openWorkout(dayID: day.id, readOnly: true)
            } label: {
                RideListRow(ride: day)
            }
            .buttonStyle(.plain)
        case .imported(let activity):
            Button {
                router.ridePath.append(.activity(activity.id))
            } label: {
                ImportedRideRow(activity: activity)
            }
            .buttonStyle(.plain)
        }
    }
}

/// One ridden ride: name, then "Mon 23 Nov · 45 min · 182 W" (issues #464, #483).
struct RideListRow: View {
    let ride: TrainingDay

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ride.rideName.isEmpty ? String(localized: "Ride") : ride.rideName)
                    .font(.capyBody.weight(.semibold))
                    .capySingleLine()
                Text(caption)
                    .font(.capyCaption)
                    .foregroundStyle(.secondary)
                    .capySingleLine()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.capyCaption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, CapyTheme.cardPadding)
        .padding(.vertical, CapyTheme.space12)
        .background(RoundedRectangle(cornerRadius: CapyTheme.radiusControl, style: .continuous)
            .fill(CapyTheme.surface))
        .contentShape(Rectangle())
    }

    private var caption: String {
        var parts = [RideHistory.riddenAt(ride).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))]
        if let seconds = ride.rideResult?.durationSeconds ?? ride.durationSeconds {
            parts.append(RideFormat.minutes(Int(clampingRounded: seconds)))
        }
        if let power = ride.rideResult?.avgPower { parts.append("\(Int(clampingRounded: power)) W") }
        return parts.joined(separator: " · ")
    }
}
