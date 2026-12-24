import SwiftUI
import SwiftData
import CapybaraTraining

/// What the activity page shows of one ride (issues #593, #628), worked out once per
/// appearance: an imported ride from its file's series, a ride trained in Capybara from its
/// recording, both as an `ActivitySeries`.
struct RideActivityPage {
    let summary: ActivityAnalysis.Summary
    let trace: [ActivityAnalysis.TracePoint]
    let route: [ActivityAnalysis.RoutePoint]

    /// An imported activity. Other sports keep their figures only: zones, bests and the curves
    /// are a ride's.
    static func imported(_ activity: ExternalActivity, profile: PowerProfile?) -> RideActivityPage {
        let series = activity.sport.isCycling ? activity.series : nil
        return RideActivityPage(
            summary: ActivityAnalysis.summarize(figures: activity.figures, series: series, profile: profile),
            series: series
        )
    }

    /// A ridden day, with the figures its result and `ride` stored where they differ
    /// (`ActivityAnalysis.summarize(ridden:ride:profile:)`).
    static func trained(
        _ day: TrainingDay, ride: RideAnalysis.Summary?, profile: PowerProfile?
    ) -> RideActivityPage {
        RideActivityPage(
            summary: ActivityAnalysis.summarize(ridden: day, ride: ride, profile: profile),
            series: day.rideActivitySeries
        )
    }

    private init(summary: ActivityAnalysis.Summary, series: ActivitySeries?) {
        self.summary = summary
        trace = series.map { ActivityAnalysis.trace($0) } ?? []
        route = series.map { ActivityAnalysis.route($0) } ?? []
    }
}

/// The cards of a ride's activity page (issue #593), for an imported ride and, since issue #628,
/// for a ride trained in Capybara alike: the map of the route, the figures, the curves over the
/// ride with the place on the map, the bests against the other rides, the time in zones, the
/// left/right balance and the earlier rides on the same route. A ride trained in Capybara adds
/// its planned targets behind the power line (`ride`), its own figures (`inTarget`,
/// `cadenceInTarget`, `hint`),
/// bests above the profile to apply, and what `afterZones` holds (its intervals).
struct RideActivityCards<AfterZones: View>: View {
    let rideID: UUID
    let riddenAt: Date
    let page: RideActivityPage
    var calories: Int?
    /// A ride against a plan: its share of the time in the power target (issue #1094: it leads
    /// the figures then) and in the cadence target.
    var inTarget: Double?
    var cadenceInTarget: Double?
    var hint: String?
    /// A ride trained in Capybara: its segments, targets and intervals; nil for an import.
    var ride: RideAnalysis.Summary?
    /// The profile the zones and the targets' colors come from.
    var profile: PowerProfile?
    /// An import: the values of its day the zones come from and how they are known (issue #631).
    var zoneBasis: PowerProfileTimeline.Resolved?
    /// Issue #469: bests above the own profile, to apply with a tap.
    var bestSuggestions: [RideBests.Suggestion] = []
    var onApplyBest: (RideBests.Suggestion) -> Void = { _ in }
    /// Whether the ride is measured against the own rides (bests so far, same route): not for a
    /// coached athlete's ride.
    var compares = true
    /// Whether rides on the same route open from here: only on the Ride tab, whose path knows
    /// `.activity`.
    var opensRides = false
    @ViewBuilder var afterZones: () -> AfterZones

    @Environment(AppRouter.self) private var router: AppRouter?
    @Query private var activities: [ExternalActivity]
    @Query private var days: [TrainingDay]
    @Query private var profiles: [AthleteProfile]
    /// The other rides, measured off the main thread; nil until done.
    @State private var rides: [ActivityComparisons.Ride]?
    /// The other rides on this ride's route, worked out with `rides` off the main thread: comparing
    /// whole tracks (issue #861) is too much work for every redraw.
    @State private var sameRouteRides: [ActivityComparisons.Ride] = []
    /// The second the finger rests on in the curves. An object, so only the map's marker redraws
    /// while it moves, not this page (performance review M3).
    @State private var selection = RideSelection()
    @State private var zoneKind: TrainingZones.Kind = .power

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
            if !page.route.isEmpty {
                ActivityMapCard(route: page.route, selection: selection)
            }
            ActivityFiguresCard(
                summary: page.summary, calories: calories, inTarget: inTarget, cadenceInTarget: cadenceInTarget,
                hasRoute: !page.route.isEmpty, hint: hint
            )
            if page.trace.count > 1 {
                ActivityTraceCard(
                    points: page.trace, selection: selection, targets: ride?.targetBlocks ?? [], profile: profile,
                    hasMap: !page.route.isEmpty
                )
            }
            if page.summary.bests.fiveSeconds != nil {
                ActivityBestsCard(bests: page.summary.bests, notes: bestNotes, top: topBests)
            }
            if !bestSuggestions.isEmpty {
                RideBestsCard(suggestions: bestSuggestions, onApply: onApplyBest)
            }
            if !page.summary.powerZoneSeconds.isEmpty || !page.summary.heartRateZoneSeconds.isEmpty {
                zonesCard(page.summary)
            }
            afterZones()
            // Only with two-sided power-meter pedals.
            if let left = page.summary.balanceLeft {
                balanceCard(left: left)
            }
            let sameRoute = sameRouteRides
            if !sameRoute.isEmpty, let current = currentRide {
                ActivitySameRouteCard(current: current, others: sameRoute, opens: opensRides) { id in
                    guard opensRides else { return }
                    router?.ridePath.append(.activity(id))
                }
                // Issue #858: the rides on this route in a history of their own, to compare two.
                if let key = RideHistory.routeKey(rideIDs: [current.id] + sameRoute.map(\.id)) {
                    RideHistoryLink(
                        key: key, rideCount: sameRoute.count + 1, title: "History of this route", pushes: opensRides
                    )
                }
            }
        }
        .task(id: rideID) { await compare() }
    }

    @ViewBuilder
    private func balanceCard(left: Double) -> some View {
        if let ride, let rideLeft = ride.balanceLeft {
            // A Capybara ride names the interval that was off, as before #628.
            RideBalanceCard(summary: ride, left: rideLeft)
        } else {
            RideBalanceCard(
                left: left, trace: page.summary.balanceTrace,
                sentence: RideBalanceText.sentence(
                    RideBalance.note(left: left, intervalShares: []), intervals: [], hasIntervals: false
                )
            )
        }
    }

    // MARK: - Comparisons

    /// Measures every ride in the Ride tab's lists, this one included, off the main thread;
    /// rides measured before come from `ActivityRideCache`.
    private func compare() async {
        guard compares, page.summary.bests.fiveSeconds != nil || !page.route.isEmpty else { return }
        let entries = RideEntry.rides(days: days, activities: activities, profileID: profiles.ownProfile?.id)
        let missing = ActivityComparisons.inputs(entries.filter { ActivityRideCache.ride(for: $0) == nil })
        let measured = await Task.detached(priority: .userInitiated) {
            missing.map { ActivityComparisons.evaluate($0) }
        }.value
        var fresh: [UUID: ActivityComparisons.Ride] = [:]
        for ride in measured { fresh[ride.id] = ride }
        for entry in entries {
            if let ride = fresh[entry.id] { ActivityRideCache.store(ride, for: entry) }
        }
        let all = entries.compactMap { fresh[$0.id] ?? ActivityRideCache.ride(for: $0) }
        rides = all
        if let current = all.first(where: { $0.id == rideID }) {
            sameRouteRides = await Task.detached(priority: .userInitiated) {
                ActivityComparisons.sameRoute(as: current, among: all)
            }.value
        } else {
            sameRouteRides = []
        }
    }

    private var currentRide: ActivityComparisons.Ride? {
        rides?.first { $0.id == rideID }
    }

    private var bestNotes: [Int: ActivityComparisons.BestNote] {
        guard let rides else { return [:] }
        return ActivityComparisons.bestNotes(page.summary.bests, riddenAt: riddenAt, rides: rides)
    }

    /// The best of every ride per window, for the bars.
    private var topBests: [Int: Int] {
        guard let rides else { return [:] }
        var top: [Int: Int] = [:]
        for window in RideBests.windows {
            top[window] = rides.compactMap { $0.bests.power(window: window) }.max()
        }
        return top
    }

    // MARK: - Zones

    private func zonesCard(_ summary: ActivityAnalysis.Summary) -> some View {
        let kinds = TrainingZones.Kind.allCases.filter { kind in
            !(kind == .power ? summary.powerZoneSeconds : summary.heartRateZoneSeconds).isEmpty
        }
        let kind = kinds.contains(zoneKind) ? zoneKind : kinds.first ?? .power
        return CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack {
                    Text("Time in zones")
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                    Spacer()
                    if kinds.count > 1 {
                        Picker("Zones", selection: $zoneKind) {
                            Text("Power").tag(TrainingZones.Kind.power)
                            Text("Heart rate").tag(TrainingZones.Kind.heartRate)
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                }
                RideZoneBar(seconds: kind == .power ? summary.powerZoneSeconds : summary.heartRateZoneSeconds)
                    .id(kind)
                // A Capybara ride's zones come from the profile it was ridden with; an import's from
                // the values of its day (issue #631).
                if ride == nil, let line = zoneBasis?.zoneBasis(kind) {
                    Text(line)
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
    }
}

extension RideActivityCards where AfterZones == EmptyView {
    init(
        rideID: UUID, riddenAt: Date, page: RideActivityPage, calories: Int? = nil,
        profile: PowerProfile? = nil, zoneBasis: PowerProfileTimeline.Resolved? = nil, opensRides: Bool = false
    ) {
        self.init(
            rideID: rideID, riddenAt: riddenAt, page: page, calories: calories, profile: profile,
            zoneBasis: zoneBasis, opensRides: opensRides, afterZones: { EmptyView() }
        )
    }
}
