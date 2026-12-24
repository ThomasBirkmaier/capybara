import SwiftUI
import SwiftData
import CapybaraTraining

/// The Progress tab (issue #520, review sections 6 and 8): "Is it working?". Once the athlete has
/// set a focus with Claude (issue #658), the focus card (`ProgressFocusCard`) takes the top
/// card's place and keeps each lift's light as a line. Without a focus, on top a light per
/// main lift and for the bike — rising, steady or falling over the last six weeks, measured on
/// the running 1RM estimate (strength, issue #745) and on watts per heartbeat (bike), never on
/// tonnage. Below the training load of strength and bike together (issue #594: fitness, fatigue,
/// form and the weeks), the training time per year, month or week split by intensity (issue #632),
/// the running block as its weeks with the RPE difference per week (issue #949), and the history ("Exercises": every
/// exercise, the whole library since #1026).
/// Issue #978: the top card is the one way to each main lift's page (its history, its 1RM entries)
/// and, for the own profile, to the bike's (`ProgressBikeScreen`). All figures come from
/// the package (`ProgressTrend`, `TrainingLoad`, `PlanAdherence`, `BlockWeekStrip`); every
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
        /// Issue #949: the running block's current week moves on with the calendar day.
        var day: Date
    }

    private var refreshKey: RefreshKey {
        RefreshKey(
            generation: storeChanges.generation, profileID: profile?.id,
            step: prefs.effectiveStepKg, oneRMStep: prefs.oneRMIncrementKg,
            day: Calendar.current.startOfDay(for: Date())
        )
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
        /// Issue #1146: `version`'s start day while it hasn't begun (none is in force yet).
        var startsOn: Date?
        /// Issue #1146: the start day of a newer focus waiting while `version` is in force.
        var nextStartsOn: Date?
        var standing: FocusStanding
        var liftNames: [UUID: String]
    }

    struct RunningBlock {
        var id: UUID
        var name: String
        var adherence: PlanAdherence.Summary
        /// Issue #949: the block's weeks with their sessions, and the RPE difference per week.
        var strip: BlockWeekStrip.Strip
        var weeklyRPE: [PlanAdherence.WeekRPE]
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
                            version: focus.version, startsOn: focus.startsOn, nextStartsOn: focus.nextStartsOn,
                            standing: focus.standing, lifts: overview.lifts,
                            ride: overview.ride, liftNames: focus.liftNames, unit: prefs.unit,
                            openLift: { id in router.progressPath.append(.lift(id)) },
                            openBike: isCoached ? nil : { router.progressPath.append(.bike) }
                        )
                    } else {
                        trendCard(overview)
                    }
                    ProgressLoadCard(overview: overview.load) {
                        router.progressPath.append(.load)
                    }
                    ProgressTimeCard(entries: overview.time)
                    if let running = overview.running {
                        runningCard(running)
                    }
                    historySection
                        .padding(.top, CapyTheme.sectionGap - CapyTheme.cardGap)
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
                ProgressLiftScreen(exerciseID: id, onEdit: editExercise(id))
            case .exercises:
                ProgressExercisesScreen()
            case .exercise(let id):
                // Issue #978: a main lift has one page, wherever it is opened from.
                if let exercise = allMetrics.first(where: { $0.id == id }) {
                    if exercise.kind == .mainLift {
                        ProgressLiftScreen(exerciseID: id, onEdit: editExercise(id))
                    } else {
                        ExerciseHistoryScreen(exercise: exercise, onEdit: editExercise(id))
                    }
                }
            case .editExercise(let id):
                // Issue #1011: the editor on the tab's own path; Save pops back to the page.
                if let exercise = allMetrics.first(where: { $0.id == id }) {
                    ExerciseEditScreen(exercise: exercise)
                }
            case .blockOverview(let id):
                BlockOverviewScreen(blockID: id)
            case .blockPage(let id, let page):
                BlockPageDestination(blockID: id, page: page)
            case .bike:
                ProgressBikeScreen(rides: overview?.rideCurves ?? [])
            case .load:
                if let overview {
                    ProgressLoadScreen(overview: overview.load, runningBlockID: overview.running?.id)
                }
            case .workout(let workout):
                SessionDestination(dayID: workout.dayID, readOnly: workout.readOnly)
            }
        }
    }

    /// Issue #1011: the pencil on an exercise's page opens its editor.
    private func editExercise(_ id: UUID) -> () -> Void {
        { router.progressPath.append(.editExercise(id)) }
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
                        .font(.capyLabel.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(CapyTheme.accentText)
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
        // Issue #1146: the focus in force today; before the first one begins, the one waiting.
        let display = profile?.focusHistory.display(on: Date())
        let version = display?.version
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
        // Issue #748: the bike's "now" in the focus reads the running FTP estimate; issue #978: the
        // bike's light compares it with six weeks ago. Worked out once, only for the own profile
        // (a coached athlete rides none in Capybara, and the bike's pages read the own profile).
        let standing = isCoached ? nil : rideStanding(days: ownBlocks.flatMap(\.allDays))
        let bikeEstimate = version?.focus.ride == nil ? nil : standing.flatMap { FocusStanding.RideEstimate($0) }
        overview = Overview(
            // Issue #978: every main lift, a never trained one too, so its page can be reached.
            lifts: ProgressTrend.liftTrends(
                lifts: lifts, samples: samples, states: states, includingUntracked: true
            ),
            ride: standing.map { ProgressTrend.rideProgress($0) },
            running: runningBlock(),
            load: load,
            time: TrainingTime.entries(
                sessions: load.sessions, profile: profile, blocks: ownBlocks, activities: profileActivities
            ),
            focus: version.map { version in
                Focus(
                    version: version, startsOn: display?.startsOn, nextStartsOn: display?.nextStartsOn,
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
            rideCurves: isCoached
                ? [] : PowerCurve.rideCurves(blocks: ownBlocks, activities: profileActivities)
        )
    }

    /// Whether the tab shows a coached athlete: then no bike (issue #724), whose pages read the
    /// own profile only. The own profile's bike row stays even before the first ride (issue
    /// #978), so its page and the power profile can always be reached.
    private var isCoached: Bool { profile?.isCoachedAthlete == true }

    /// The running FTP estimate now and six weeks ago (issues #748, #978).
    private func rideStanding(days: [TrainingDay]) -> ThresholdEstimate.Standing {
        ThresholdEstimate.standing(profile: profile, days: days, activities: profileActivities, withSeries: false)
    }

    private func runningBlock() -> RunningBlock? {
        guard let block = PlanOverview.runningBlock(in: blocks, profileID: profile?.id) else { return nil }
        let days = block.allDays
        return RunningBlock(
            id: block.id,
            name: block.name,
            adherence: PlanAdherence.summary(days: days),
            strip: BlockWeekStrip.strip(block: block),
            weeklyRPE: PlanAdherence.weeklyRPE(days: days, cycles: block.sortedCycles)
        )
    }

    // MARK: - Trend

    /// The six-week light (#957: one list card): the card title, a row per lift and the bike
    /// with hairlines between them, and the note on how it is measured below a hairline.
    private func trendCard(_ overview: Overview) -> some View {
        CapyRowGroup {
            Text("Last 6 weeks")
                .font(.capyCardTitle)
                .foregroundStyle(CapyTheme.ink)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, CapyTheme.cardPadding)
                .padding(.top, CapyTheme.space12)
                .padding(.bottom, CapyTheme.space4)
            if overview.lifts.isEmpty && overview.ride == nil {
                CapyEmptyState.row(
                    "Log a few sessions to see whether you're getting stronger.",
                    systemImage: "chart.line.uptrend.xyaxis"
                )
                .padding(.horizontal, CapyTheme.cardPadding)
                .padding(.vertical, CapyTheme.space8)
            }
            ForEach(Array(overview.lifts.enumerated()), id: \.element.id) { index, lift in
                if index > 0 { CapyRowDivider() }
                Button {
                    router.progressPath.append(.lift(lift.id))
                } label: {
                    ProgressTrendRow(
                        title: lift.name,
                        value: lift.trend.latest.map { ProgressText.weight($0.value, unit: prefs.unit) },
                        trend: lift.trend
                    )
                }
                .buttonStyle(.capyPress)
            }
            if let ride = overview.ride {
                if !overview.lifts.isEmpty { CapyRowDivider() }
                Button {
                    router.progressPath.append(.bike)
                } label: {
                    ProgressTrendRow(
                        title: String(localized: "Bike"),
                        value: ProgressText.ftp(ride.ftp),
                        trend: ride.ftp,
                        isLift: false
                    )
                }
                .buttonStyle(.capyPress)
            }
        }
    }

    // MARK: - Running block

    private func runningCard(_ running: RunningBlock) -> some View {
        ProgressRunningBlockCard(
            name: running.name, strip: running.strip, weeklyRPE: running.weeklyRPE,
            adherence: running.adherence
        ) {
            router.progressPath.append(.blockOverview(running.id))
        }
    }

    // MARK: - History

    /// A section of its own (#957): the title above one list card with grey symbols.
    private var historySection: some View {
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            CapySectionHeader(title: String(localized: "History"))
            CapyRowGroup {
                // Issue #978: the main lifts and the bike open from the top card; this is every
                // exercise's page (a main lift's the same as there), and since #1026 the whole
                // library with creating and deleting.
                ProgressLinkRow("Exercises", systemImage: "chart.xyaxis.line") {
                    router.progressPath.append(.exercises)
                }
            }
        }
    }
}

/// One row of the six-week light (issue #520, #957): the lift or the bike with its value as a
/// subtitle, the direction as a tag, and a chevron where the row opens a page.
struct ProgressTrendRow: View {
    let title: String
    let value: String?
    let trend: ProgressTrend.Trend
    var isLift = true

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            // The tag goes under the name at the accessibility sizes (#698).
            CapyAdaptiveStack(spacing: CapyTheme.space8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                    if let value {
                        Text(verbatim: value)
                            .font(.capyRowSubtitle)
                            .monospacedDigit()
                            .foregroundStyle(CapyTheme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CapyTag(
                    label: ProgressText.direction(trend, isLift: isLift), tint: ProgressText.tint(trend.direction)
                )
            }
            // Every row opens its page: a lift's, the bike's (issue #978).
            CapyRowChevron()
        }
        .capyGroupRow()
        .frame(minHeight: CapyTheme.rowHeightWithSubtitle)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Text

/// The Progress tab's wording.
enum ProgressText {
    /// `isLift`: a lift without any value never had a set that qualifies for an estimate; the
    /// bike without a verdict has no estimate from the heart rate now and six weeks ago (#978).
    static func direction(_ trend: ProgressTrend.Trend, isLift: Bool = true) -> String {
        let change = trend.relativeChange.map { " " + IOSFormat.signedPercent($0) } ?? ""
        switch trend.direction {
        case .rising: return String(localized: "↑ rising") + change
        // Issue #1101: "steady" says it without judging; "stagnating +2 %" read like a contradiction.
        case .stagnating: return String(localized: "→ steady") + change
        case .falling: return String(localized: "↓ falling") + change
        // No set ever qualified for an estimate (e.g. only sets of 10): not a matter of sessions.
        case .tooFew where isLift && trend.latest == nil: return String(localized: "No estimate")
        case .tooFew where !isLift: return String(localized: "No HR trend yet")
        case .tooFew: return String(localized: "Too few sessions")
        }
    }

    /// The direction's tag color (#957): rising in `success`, falling in `cautionText`, the rest
    /// the neutral tag (nil).
    static func tint(_ direction: ProgressTrend.Direction) -> Color? {
        switch direction {
        case .rising: return CapyTheme.success
        case .stagnating: return nil
        case .falling: return CapyTheme.cautionText
        case .tooFew: return nil
        }
    }

    /// "e1RM 142.5 kg"
    static func weight(_ kilograms: Double, unit: UnitSystem) -> String {
        String(localized: "e1RM \(weightValue(kilograms, unit: unit)) \(unit.unitLabel)")
    }

    /// "142.5" — an e1RM to one decimal in the athlete's unit, without the unit.
    static func weightValue(_ kilograms: Double, unit: UnitSystem) -> String {
        let rounded = unit.toKg((unit.fromKg(kilograms) * 10).rounded() / 10)
        return IOSFormat.weight(rounded, unit: unit)
    }

    /// "FTP 250 → 260 W", "FTP 255 W", nil without one (the block review's rides).
    static func threshold(first: Int?, last: Int?) -> String? {
        guard let last else { return nil }
        guard let first, first != last else { return String(localized: "FTP \(last) W") }
        return String(localized: "FTP \(first) → \(last) W")
    }

    /// "eFTP 255 W": the bike's running FTP estimate now (#978), nil without one. Issue #1101: the
    /// "e" marks it an estimate, as "e1RM" does on the lift rows above it, apart from the FTP the
    /// athlete entered in the power profile.
    static func ftp(_ trend: ProgressTrend.Trend) -> String? {
        trend.latest.map { String(localized: "eFTP \(Int($0.value.rounded())) W") }
    }
}
