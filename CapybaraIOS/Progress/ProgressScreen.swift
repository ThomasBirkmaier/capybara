import SwiftUI
import SwiftData
import CapybaraTraining

/// The Progress tab (issue #520, review sections 6 and 8): "Is it working?". Once the athlete has
/// set a focus with Claude (issue #658), "Where you stand" (`ProgressFocusCard`) takes the top
/// card's place and keeps each lift's light as a line. Without a focus, on top a light per
/// main lift and for the bike — rising, stagnating or falling over the last six weeks, measured on
/// the running 1RM estimate (strength, issue #745) and on watts per heartbeat (bike), never on
/// tonnage. Below the training load of strength and bike together (issue #594: fitness, fatigue,
/// form and the weeks), the training time per year, month or week split by intensity (issue #632),
/// the running block's plan vs. actual and hard sets per muscle, and the history (every exercise,
/// the 1-rep maxes, and for the own profile the bike: `ProgressBikeScreen`). All figures come from
/// the package (`ProgressTrend`, `TrainingLoad`, `PlanAdherence`, `TonnageDistribution`); every
/// push goes through the tab's one path
/// (`router.progressPath`). Issue #714: with coached athletes, a menu in the header picks whose
/// progress it shows (`router.progressAthleteID`); a coached athlete's has no imported activities.
struct ProgressScreen: View {
    @Environment(AppRouter.self) private var router
    @Query private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allClusters: [ExerciseCategory]
    @Query private var allPhysiology: [StrengthSnapshot]
    @Query private var activities: [ExternalActivity]
    var prefs = WeightUnitPreference()

    /// Computed on appear: the trend walks every logged set of every main lift.
    @State private var overview: Overview?
    /// What `overview` was computed from (performance review H4): it is kept across appearances
    /// and only recomputed after a save, another own profile or other weight steps.
    @State private var computedFor: RefreshKey?
    private var storeChanges = StoreChanges.shared

    private struct RefreshKey: Equatable {
        var generation: Int
        var profileID: UUID?
        var step: Double
        var oneRMStep: Double
    }

    private var refreshKey: RefreshKey {
        RefreshKey(
            generation: storeChanges.generation, profileID: profile?.id,
            step: prefs.effectiveStepKg, oneRMStep: prefs.oneRMIncrementKg
        )
    }
    /// Issue #595: the muscle group tapped in the running-block card, shown as its sheet.
    @State private var selectedGroup: MuscleGroupSelection?
    /// An exercise picked in that sheet; its history is pushed once the sheet is gone.
    @State private var pendingExerciseID: UUID?

    private struct MuscleGroupSelection: Identifiable {
        let index: Int
        var id: Int { index }
    }

    struct Overview {
        var lifts: [ProgressTrend.LiftTrend]
        var ride: ProgressTrend.RideProgress?
        var running: RunningBlock?
        var load: TrainingLoad.Overview
        /// Issue #632: every session's time, for the "Training time" card.
        var time: [TrainingTime.Entry]
        /// Issue #658: the focus set with Claude and where the athlete stands against it.
        var focus: Focus?
        /// Issue #726: every ride's best power per duration, for the "Power curve" card; empty
        /// for a coached athlete, who has no rides.
        var rideCurves: [PowerCurve.RideCurve] = []
    }

    struct Focus {
        var version: AthleteFocusHistory.Version
        var standing: FocusStanding
        var liftNames: [UUID: String]
    }

    struct RunningBlock {
        var id: UUID
        var name: String
        var adherence: PlanAdherence.Summary
        var hardSets: TonnageDistribution.Result
    }

    /// Issue #714: the profile picked in the header, the own one by default.
    private var profile: AthleteProfile? { profiles.progressProfile(selected: router.progressAthleteID) }

    /// The imported activities that count for `profile`: none for a coached athlete.
    private var profileActivities: [ExternalActivity] { activities.counted(for: profile) }

    private var profileBlocks: [TrainingBlock] {
        blocks.filter { $0.profile?.id == profile?.id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                CapyTabHeader(title: "Progress") {
                    athleteMenu
                }
                if let overview {
                    if let focus = overview.focus {
                        ProgressFocusCard(
                            version: focus.version, standing: focus.standing, lifts: overview.lifts,
                            ride: overview.ride, liftNames: focus.liftNames, unit: prefs.unit
                        ) { id in
                            router.progressPath.append(.lift(id))
                        }
                    } else {
                        trendCard(overview)
                    }
                    ProgressLoadCard(overview: overview.load, runningBlockID: overview.running?.id) {
                        router.progressPath.append(.load)
                    }
                    ProgressTimeCard(entries: overview.time)
                    if let running = overview.running {
                        runningCard(running)
                    }
                    historyCard
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(.top, CapyTheme.space12)
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.space24)
        }
        .background(CapyTheme.background)
        // Issue #572: Today's header, no bar on the tab root; pushed screens keep theirs.
        .navigationTitle("Progress")
        .toolbarVisibility(.hidden, for: .navigationBar)
        // `.task` lets the spinner show before the first computation instead of holding the tab
        // switch; later appearances reuse the result until something was saved.
        .task(id: refreshKey) {
            let key = refreshKey
            guard key != computedFor else { return }
            refresh()
            computedFor = key
        }
        .navigationDestination(for: ProgressRoute.self) { route in
            switch route {
            case .lift(let id):
                ProgressLiftScreen(exerciseID: id)
            case .exercises:
                ProgressExerciseListScreen()
            case .exercise(let id):
                if let exercise = allMetrics.first(where: { $0.id == id }) {
                    ExerciseHistoryScreen(exercise: exercise)
                }
            case .oneRepMaxes:
                OneRepMaxSettingsScreen(profileID: router.progressAthleteID)
            case .statistics(let id):
                BlockStatisticsScreen(blockID: id)
            case .bike:
                ProgressBikeScreen(rides: overview?.rideCurves ?? [])
            case .powerProfile:
                ProgressPowerProfileScreen()
            case .load:
                if let overview {
                    ProgressLoadScreen(overview: overview.load, runningBlockID: overview.running?.id)
                }
            case .powerCurve(let scale, let anchor):
                if let overview {
                    ProgressPowerCurveScreen(rides: overview.rideCurves, scale: scale, anchor: anchor)
                }
            case .workout(let workout):
                SessionDestination(dayID: workout.dayID, readOnly: workout.readOnly)
            }
        }
    }

    // MARK: - Athlete

    /// Issue #714: whose progress the tab shows, only once there are coached athletes. Picking
    /// another one empties the tab's path, so no pushed screen keeps showing the previous one.
    @ViewBuilder private var athleteMenu: some View {
        let coached = profiles.coachedAthletes
        if !coached.isEmpty {
            Menu {
                Picker("Athlete", selection: athleteSelection) {
                    Text(verbatim: ownName).tag(UUID?.none)
                    ForEach(coached) { athlete in
                        Text(verbatim: athlete.name).tag(UUID?.some(athlete.id))
                    }
                }
            } label: {
                HStack(spacing: CapyTheme.space4) {
                    Text(verbatim: shownName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(CapyTheme.accent)
                .frame(minHeight: CapyTheme.minTarget)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Athlete"))
            .accessibilityValue(Text(verbatim: shownName))
        }
    }

    /// The name of the athlete the tab shows.
    private var shownName: String {
        guard let profile, profile.isCoachedAthlete else { return ownName }
        return profile.name
    }

    /// The own profile's name in the menu, "Me" while it has none.
    private var ownName: String {
        let name = profiles.ownProfile?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? String(localized: "Me") : name
    }

    private var athleteSelection: Binding<UUID?> {
        Binding(
            get: { profile?.isCoachedAthlete == true ? profile?.id : nil },
            set: { id in
                guard id != router.progressAthleteID else { return }
                router.progressPath = []
                router.progressAthleteID = id
            }
        )
    }

    // MARK: - Data

    private func refresh() {
        let snapshots = allPhysiology.filter { $0.profile?.id == profile?.id }
        let lifts = ExerciseLibrary.exercises(for: profile, allMetrics: allMetrics, allClusters: allClusters)
            .filter { $0.kind == .mainLift }
        let ownBlocks = profileBlocks
        let rideDays = ownBlocks.flatMap(\.allDays).filter(\.isCycling)
        let version = profile?.currentFocus
        // Issue #658: the focus may name a main lift outside the library category; it counts too.
        let focusIDs = Set(version?.focus.lifts.map(\.exerciseId) ?? [])
        let liftIDs = Set(lifts.map(\.id))
        let focusLifts = allMetrics.filter {
            $0.profile?.id == profile?.id && $0.kind == .mainLift && focusIDs.contains($0.id)
                && !liftIDs.contains($0.id)
        }
        // Issue #734: the athlete's load curves, learned once for the whole overview.
        let curves = LoadCurves.learned(for: profile)
        let samples = ProgressTrend.liftSamples(
            lifts: lifts + focusLifts, blocks: ownBlocks, allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg, curves: curves
        )
        // Issue #745: the light, the focus's "now" and its best read the running estimate.
        let states = ProgressTrend.liftStates(lifts: lifts + focusLifts, curves: curves)
        let load = TrainingLoad.overview(
            profile: profile, blocks: ownBlocks, activities: profileActivities,
            exercises: allMetrics.filter { $0.profile?.id == profile?.id }, snapshots: snapshots
        )
        // Issue #748: the bike's "now" in the focus reads the running FTP estimate.
        let bikeEstimate = version?.focus.ride == nil ? nil : rideEstimate(days: ownBlocks.flatMap(\.allDays))
        overview = Overview(
            lifts: ProgressTrend.liftTrends(lifts: lifts, samples: samples, states: states),
            ride: ProgressTrend.rideProgress(days: rideDays, profile: profile?.powerProfile),
            running: runningBlock(snapshots: snapshots),
            load: load,
            time: TrainingTime.entries(
                sessions: load.sessions, profile: profile, blocks: ownBlocks, activities: profileActivities
            ),
            focus: version.map { version in
                Focus(
                    version: version,
                    standing: FocusStanding.standing(
                        of: version, liftSamples: samples,
                        liftEstimates: FocusStanding.liftEstimates(states: states),
                        rideEstimate: bikeEstimate, load: load
                    ),
                    liftNames: Dictionary(
                        (lifts + focusLifts).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }
                    )
                )
            },
            rideCurves: profile?.isCoachedAthlete == true
                ? [] : PowerCurve.rideCurves(blocks: ownBlocks, activities: profileActivities)
        )
    }

    /// Issue #748: the bike's "now" in the focus card, from the running FTP estimate (worked out
    /// only when the focus names the bike); nil while the heart rate doesn't place it.
    private func rideEstimate(days: [TrainingDay]) -> FocusStanding.RideEstimate? {
        FocusStanding.RideEstimate(
            ThresholdEstimate.standing(profile: profile, days: days, activities: profileActivities, withSeries: false)
        )
    }

    private func runningBlock(snapshots: [StrengthSnapshot]) -> RunningBlock? {
        guard let block = PlanOverview.runningBlock(in: blocks, profileID: profile?.id) else { return nil }
        let days = block.allDays
        return RunningBlock(
            id: block.id,
            name: block.name,
            adherence: PlanAdherence.summary(days: days),
            hardSets: TonnageDistribution.distribution(
                days: days, allMetrics: allMetrics, snapshots: snapshots,
                increment: prefs.effectiveStepKg, values: .actual, measure: .hardSets
            )
        )
    }

    // MARK: - Trend

    private func overline(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .capyOverline()
            .foregroundStyle(.secondary)
    }

    private func trendCard(_ overview: Overview) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                overline("Last 6 weeks")
                if overview.lifts.isEmpty && overview.ride == nil {
                    Text("Log a few sessions to see whether you're getting stronger.")
                        .font(.capyBody)
                        .foregroundStyle(.secondary)
                }
                ForEach(overview.lifts) { lift in
                    Button {
                        router.progressPath.append(.lift(lift.id))
                    } label: {
                        trendRow(
                            title: lift.name,
                            value: lift.trend.latest.map { ProgressText.weight($0.value, unit: prefs.unit) },
                            trend: lift.trend
                        )
                    }
                    .buttonStyle(.plain)
                }
                if let ride = overview.ride {
                    trendRow(
                        title: String(localized: "Bike · \(ride.unitName)"),
                        value: ProgressText.threshold(
                            first: ride.firstThresholdWatts, last: ride.lastThresholdWatts
                        ),
                        trend: ride.efficiency,
                        isLift: false
                    )
                }
                Text("""
                    Strength from the running 1RM estimate of your rated sets, now against six weeks \
                    ago. Bike from the power per heartbeat on the ride you did most often.
                    """)
                    .font(.capyCaption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func trendRow(
        title: String, value: String?, trend: ProgressTrend.Trend, isLift: Bool = true
    ) -> some View {
        HStack(spacing: CapyTheme.space8) {
            // The tag goes under the name at the accessibility sizes (#698).
            CapyAdaptiveStack(spacing: CapyTheme.space8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.capyLabel)
                    if let value {
                        Text(verbatim: value)
                            .font(.capyCaption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CapyTag(
                    label: ProgressText.direction(trend, isLift: isLift), tint: ProgressText.tint(trend.direction)
                )
            }
            // Only a lift opens its own page.
            if isLift {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: CapyTheme.minTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Running block

    private func runningCard(_ running: RunningBlock) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                overline("Running block")
                Text(running.name.isEmpty ? String(localized: "Block") : running.name)
                    .font(.capyLabel)
                if running.adherence.days.isEmpty {
                    Text("Plan vs. actual appears after the first finished session.")
                        .font(.capyCaption)
                        .foregroundStyle(.secondary)
                } else {
                    PlanActualKPIView(summary: running.adherence)
                }
                if running.hardSets.total > 0 {
                    overline("Hard sets per muscle and week")
                    // Issue #595: a muscle opens its own sheet with the exercises that count
                    // towards it, not the block statistics (which needed two more taps).
                    MuscleGroupListView(result: running.hardSets, unit: prefs.unit, measure: .hardSets) { index in
                        selectedGroup = MuscleGroupSelection(index: index)
                    }
                    .sheet(item: $selectedGroup, onDismiss: pushPendingExercise) { selection in
                        MuscleGroupDetailSheet(
                            result: running.hardSets, groupIndex: selection.index,
                            unit: prefs.unit, measure: .hardSets
                        ) { id in
                            pendingExerciseID = id
                            selectedGroup = nil
                        }
                    }
                }
                Button {
                    router.progressPath.append(.statistics(running.id))
                } label: {
                    Text("Block statistics ›")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CapyTheme.accent)
                        .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func pushPendingExercise() {
        guard let id = pendingExerciseID else { return }
        pendingExerciseID = nil
        router.progressPath.append(.exercise(id))
    }

    // MARK: - History

    private var historyCard: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                overline("History")
                ProgressLinkRow("Exercise history", systemImage: "chart.xyaxis.line") {
                    router.progressPath.append(.exercises)
                }
                ProgressLinkRow("1-rep maxes", systemImage: "scalemass") {
                    router.progressPath.append(.oneRepMaxes)
                }
                // The bike is the own profile's only, a coached athlete has no rides (issue #724);
                // its power curve and power profile sit behind this one row.
                if profile?.isCoachedAthlete != true {
                    ProgressLinkRow("Bike", systemImage: "bicycle") {
                        router.progressPath.append(.bike)
                    }
                }
            }
        }
    }
}

// MARK: - Text

/// The Progress tab's wording.
enum ProgressText {
    /// `isLift`: a lift without any value never had a set that qualifies for an estimate.
    static func direction(_ trend: ProgressTrend.Trend, isLift: Bool = true) -> String {
        let change = trend.relativeChange.map { " " + IOSFormat.signedPercent($0) } ?? ""
        switch trend.direction {
        case .rising: return String(localized: "↑ rising") + change
        case .stagnating: return String(localized: "→ stagnating") + change
        case .falling: return String(localized: "↓ falling") + change
        // No set ever qualified for an estimate (e.g. only sets of 10): not a matter of sessions.
        case .tooFew where isLift && trend.latest == nil: return String(localized: "No estimate")
        case .tooFew: return String(localized: "Too few sessions")
        }
    }

    static func tint(_ direction: ProgressTrend.Direction) -> Color {
        switch direction {
        case .rising: return CapyTheme.success
        case .stagnating: return CapyTheme.accent
        case .falling: return CapyTheme.accentAlt
        case .tooFew: return .secondary
        }
    }

    /// "e1RM 142.5 kg"
    static func weight(_ kilograms: Double, unit: UnitSystem) -> String {
        let rounded = unit.toKg((unit.fromKg(kilograms) * 10).rounded() / 10)
        return String(localized: "e1RM \(IOSFormat.weight(rounded, unit: unit)) \(unit.unitLabel)")
    }

    /// "FTP 250 → 260 W", "FTP 255 W", nil without one.
    static func threshold(first: Int?, last: Int?) -> String? {
        guard let last else { return nil }
        guard let first, first != last else { return String(localized: "FTP \(last) W") }
        return String(localized: "FTP \(first) → \(last) W")
    }
}
