import SwiftUI
import SwiftData
import CapybaraTraining

/// One imported activity (issues #592, #593). A ride with a series gets the activity page
/// (mockup "Outdoor ride"): the map of the route, its figures, the curves over the ride with the
/// place on the map, its bests against the earlier rides, the time in zones, the left/right
/// balance and the earlier rides on the same route (`RideActivityCards`, which a ride trained in
/// Capybara shows too, issue #628), or for a ride on the trainer the history of its workout
/// (issue #627). Other sports, and a file without samples, keep their figures
/// only. Opened from the Ride tab's lists, other sports from "All" in All rides (issue #1022).
struct ImportedActivityScreen: View {
    let activityID: UUID
    /// Whether rides on the same route open from here: only on the Ride tab, whose path knows
    /// `.activity`.
    var opensRides = false

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var activities: [ExternalActivity]
    @Query private var days: [TrainingDay]
    @Query private var profiles: [AthleteProfile]
    @State private var confirmsDelete = false
    @State private var page: RideActivityPage?
    /// Issue #631: the profile values of the ride's day the zones and IF use, not today's.
    @State private var basis: PowerProfileTimeline.Resolved?
    /// Issue #627: the unit of a ride on the trainer and how many rides it has; worked out on
    /// appearance, not on every scrub of the curves.
    @State private var history: (key: String, count: Int)?

    private var activity: ExternalActivity? {
        activities.first { $0.id == activityID }
    }

    var body: some View {
        Group {
            if let activity {
                content(activity)
            } else {
                CapyEmptyState.page("Activity not found", message: "It may have been deleted.")
            }
        }
        .background(CapyTheme.background)
        // Issue #1099: the bar shows the name only once the page's own title has scrolled away.
        .capyCollapsingTitle(activity?.displayName ?? "", collapses: activity != nil)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if activity != nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        // Issue #1116 (review F9): a file that named no sport is most often a ride.
                        if activity?.canCountAsRide == true {
                            Button {
                                countAsRide()
                            } label: {
                                Label("Count as ride", systemImage: "bicycle")
                            }
                        }
                        Button(role: .destructive) {
                            confirmsDelete = true
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                    // Issue #1098: the question hangs on the menu that asked it.
                    .confirmationDialog(
                        "Delete this activity?", isPresented: $confirmsDelete, titleVisibility: .visible
                    ) {
                        Button("Delete", role: .destructive) {
                            CapyHaptics.play(.deleteConfirmed)
                            delete()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The file you imported it from stays where it is.")
                    }
                }
            }
        }
        .onAppear {
            analyze()
            history = findHistory()
        }
    }

    private func content(_ activity: ExternalActivity) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                header(activity)
                if let page {
                    // Issue #628: the same cards as a ride trained in Capybara.
                    RideActivityCards(
                        rideID: activity.id, riddenAt: activity.startDate, page: page,
                        calories: activity.calories, profile: basis?.profile, zoneBasis: basis,
                        opensRides: opensRides
                    )
                    if let history {
                        RideHistoryLink(key: history.key, rideCount: history.count, pushes: opensRides)
                    }
                }
                if !activity.notes.isEmpty {
                    CapyCard {
                        Text(activity.notes)
                            .font(.capyRowTitle)
                            .foregroundStyle(CapyTheme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Text(sourceLine(activity))
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.vertical, CapyTheme.space12)
        }
    }

    /// Issue #1032: the head every day page shares: the sport, the activity's name, and when and
    /// how long it went.
    private func header(_ activity: ExternalActivity) -> some View {
        DayPageHeader(
            date: activity.startDate, kind: activity.sport.label, title: activity.displayName,
            chips: chips(activity)
        )
    }

    /// "10:32", "65 min", "42.3 km".
    private func chips(_ activity: ExternalActivity) -> [String] {
        var chips = [activity.startDate.formatted(date: .omitted, time: .shortened)]
        let seconds = activity.movingSeconds ?? activity.elapsedSeconds
        if seconds > 0 { chips.append(RideFormat.minutes(Int(clampingRounded: seconds))) }
        if let meters = activity.distanceMeters, meters > 0 { chips.append(ActivityFormat.kilometers(meters)) }
        return chips
    }

    // MARK: - Analysis

    private func analyze() {
        // Once per screen: coming back from a ride pushed from here mustn't decode it again.
        guard page == nil, let activity else { return }
        let resolved = PowerProfileTimeline(
            profile: profiles.ownProfile, days: days, activities: activities, around: activity.startDate
        ).profile(at: activity.startDate)
        basis = resolved
        page = .imported(activity, profile: resolved.profile)
    }

    /// Issue #627: the unit of a ride on the trainer (the same workout) and how many rides its
    /// history shows, this one included; nil for a ride with a route or one without another ride.
    private func findHistory() -> (key: String, count: Int)? {
        guard let activity, let key = RideHistory.key(of: activity) else { return nil }
        let rides = RideHistory.rides(ofKey: key, days: days, activities: activities)
        // A ride imported without samples has no point in the history.
        let count = rides.days.count + rides.activities.filter(\.hasSeries).count
        return count > 1 ? (key, count) : nil
    }

    // MARK: - Source and delete

    private func sourceLine(_ activity: ExternalActivity) -> String {
        let origin = activity.source == .stravaArchive
            ? String(localized: "Imported from the Strava archive")
            : String(localized: "Imported from a file")
        let file = activity.sourceFileName.isEmpty ? "" : " (\(activity.sourceFileName))"
        let date = activity.importedAt.formatted(date: .abbreviated, time: .omitted)
        return "\(origin)\(file), \(date)."
    }

    private func countAsRide() {
        guard let activity else { return }
        activity.countAsRide()
        modelContext.saveChanges()
        page = nil
        analyze()
        history = findHistory()
    }

    private func delete() {
        guard let activity else { return }
        ActivityRideCache.rides[activity.id] = nil
        // Issue #1116 (review F6): the next Edge import doesn't bring it back.
        if GarminEdgeFile.isEdgeFileName(activity.sourceFileName) {
            ActivityImportController.forgetOnEdge(activity)
        }
        dismiss()
        modelContext.delete(activity)
        modelContext.saveChanges()
    }
}

/// The rides measured for the activity pages (issues #593, #628), kept while the app runs so
/// moving between rides doesn't decode every recording again. An imported ride's recording
/// changes only when importing its file again adds the left/right balance, and that import
/// drops its entry here. A ride trained in Capybara can be reopened and ridden again, so its
/// entry counts only for the finish it was measured after.
@MainActor
enum ActivityRideCache {
    static var rides: [UUID: ActivityComparisons.Ride] = [:]
    private static var trained: [UUID: (finishedAt: Date?, ride: ActivityComparisons.Ride)] = [:]

    static func ride(for entry: RideEntry) -> ActivityComparisons.Ride? {
        switch entry {
        case .imported(let activity):
            return rides[activity.id]
        case .trained(let day):
            guard let cached = trained[day.id], cached.finishedAt == day.rideResult?.finishedAt else { return nil }
            return cached.ride
        }
    }

    static func store(_ ride: ActivityComparisons.Ride, for entry: RideEntry) {
        switch entry {
        case .imported(let activity): rides[activity.id] = ride
        case .trained(let day): trained[day.id] = (day.rideResult?.finishedAt, ride)
        }
    }
}

/// An imported ride in the Ride tab's lists (issue #592): the same row as a ridden ride
/// (`RideListRow`), its name and the day. Under "All" in "All rides" also an activity of
/// another sport, led by its sport (issue #1022).
struct ImportedRideRow: View {
    let activity: ExternalActivity
    /// The sport to lead the row with, under "All".
    var sport: ActivitySport?

    var body: some View {
        // Issue #1000: one line like a ridden ride's row; the figures are read by VoiceOver.
        RideNameDateRow(title: activity.displayName, date: activity.startDate, details: details, sport: sport)
    }

    /// "2:05 h · 61.2 km · 182 W"
    private var details: String {
        var parts: [String] = []
        let seconds = activity.movingSeconds ?? activity.elapsedSeconds
        if seconds > 0 { parts.append(RideFormat.minutes(Int(clampingRounded: seconds))) }
        if let meters = activity.distanceMeters, meters > 0 { parts.append(ActivityFormat.kilometers(meters)) }
        if let power = activity.averagePower { parts.append("\(power) W") }
        return parts.joined(separator: " · ")
    }
}
