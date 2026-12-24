import SwiftUI
import SwiftData
import CapybaraTraining

/// The power profile on Progress › Bike (issues #724, #987), its one home (issue #1021): today's
/// FTP, MAP, LTHR and maximum heart rate, and the charts over time (`PowerProfileHistoryCharts`).
/// The values are entered in `PowerProfileScreen`, which the pencil on "Today" opens as a sheet
/// (#1009); before any value was entered, the card offers "Enter values" instead (#1021). Always the
/// own profile: a coached athlete has no rides, so the Progress tab offers the bike page only for
/// the own profile. Its own view with its own queries and estimate, so paging the power curve
/// above it doesn't rebuild it.
struct ProgressPowerProfileSection: View {
    @Query private var profiles: [AthleteProfile]
    @Query private var days: [TrainingDay]
    @Query private var activities: [ExternalActivity]

    /// Issue #712: the estimate from the heart rate at steady power, worked out when the screen
    /// opens.
    @State private var estimate: ThresholdEstimate.Standing?
    /// #1009: the pencil on "Today" (or "Enter values") opens the power profile right here.
    @State private var isEditing = false

    private var profile: AthleteProfile? { profiles.ownProfile }

    var body: some View {
        let timeline = PowerProfileTimeline(profile: profile, days: days, activities: activities)
        VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
            todayCard(timeline.profile(at: Date()), hasEnteredValues: profile?.powerProfile != nil)
            PowerProfileHistoryCharts(
                timeline: timeline,
                heartRatePoints: estimate?.series ?? [], aerobicHeartRate: estimate?.aerobicHeartRate
            )
        }
        .sheet(isPresented: $isEditing) {
            PowerProfileEditSheet()
        }
        // While imported rides still wait for their steady parts, look again every few seconds,
        // so the heart-rate charts appear once they're ready instead of on the next visit. Review
        // 58: again when the entered values change in the sheet over this page, whose LTHR the
        // heart-rate FTP and the aerobic power read.
        .task(id: EnteredValues(profile: profile?.powerProfile, history: profile?.powerProfileHistory)) {
            while !Task.isCancelled {
                let standing = ThresholdEstimate.standing(profile: profile, days: days, activities: activities)
                estimate = standing
                guard standing.isPending else { break }
                do { try await Task.sleep(for: .seconds(3)) } catch { break }
            }
        }
    }

    /// Today's values; an estimated one is marked "≈", a missing one shows a dash. Issue #1021:
    /// before the athlete entered any values the card offers the one way to enter them, as an
    /// empty card while nothing is known yet, else below the values estimated from the rides.
    @ViewBuilder
    private func todayCard(_ resolved: PowerProfileTimeline.Resolved, hasEnteredValues: Bool) -> some View {
        if !hasEnteredValues && resolved.profile.isEmpty {
            CapyEmptyState.card(
                "No values yet",
                message: "Enter the values from a power test to get your ride targets and zones.",
                action: CapyEmptyState.Action("Enter values", systemImage: "pencil") { isEditing = true }
            )
        } else {
            valuesCard(resolved, hasEnteredValues: hasEnteredValues)
        }
    }

    private func valuesCard(_ resolved: PowerProfileTimeline.Resolved, hasEnteredValues: Bool) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack(spacing: CapyTheme.space8) {
                    Text("Today")
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if hasEnteredValues { editButton }
                }
                LazyVGrid(
                    columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                    alignment: .leading, spacing: CapyTheme.space12
                ) {
                    figure(
                        "FTP", resolved.profile.thresholdWatts, unit: "W",
                        estimated: resolved.isEstimated(.threshold)
                    )
                    figure("MAP", resolved.profile.mapWatts, unit: "W", estimated: resolved.isEstimated(.map))
                    figure(
                        "LTHR", resolved.profile.thresholdHeartRate, unit: "bpm",
                        estimated: resolved.isEstimated(.thresholdHeartRate)
                    )
                    figure(
                        "Max HR", resolved.profile.maxHeartRate, unit: "bpm",
                        estimated: resolved.isEstimated(.maxHeartRate)
                    )
                }
                // Issue #1101: with both kinds on the card, the plain values are named entered, so
                // an entered FTP isn't taken for the eFTP the Progress tab shows.
                if !resolved.estimated.isEmpty {
                    Group {
                        if hasEnteredValues {
                            Text("≈ estimated from your rides, the others entered by you.")
                        } else {
                            Text("≈ estimated from your rides.")
                        }
                    }
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                }
                if !hasEnteredValues {
                    PrimaryTintButton(title: "Enter values", systemImage: "pencil", expands: true) { isEditing = true }
                }
            }
        }
    }

    /// The pencil on "Today" (#1009), once values were entered.
    private var editButton: some View {
        Button {
            isEditing = true
        } label: {
            Image(systemName: "pencil")
                .font(.capyRowTitle)
                .foregroundStyle(CapyTheme.muted)
                .frame(minWidth: CapyTheme.minTarget, minHeight: CapyTheme.minTarget, alignment: .trailing)
                .contentShape(Rectangle())
                .padding(.vertical, -CapyTheme.space12)
        }
        .buttonStyle(.capyPress)
        .accessibilityLabel(Text("Edit power profile"))
    }

    private func figure(_ title: LocalizedStringKey, _ value: Int?, unit: String, estimated: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
            // The value strong with its unit small and grey (§3); "≈" marks an estimate.
            ValueUnitText(value.map { "\(estimated ? "≈ " : "")\($0)" } ?? "–", unit: value == nil ? nil : unit,
                          size: .prominent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The power profile as a sheet from Progress › Bike (#1009), with its own stack so its history
/// page pushes inside the sheet. Issue #1021: Cancel on the left, as on every form sheet, so it
/// isn't mistaken for Save beside it; it leaves the typed values unsaved.
struct PowerProfileEditSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PowerProfileScreen()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
    }
}

/// What the athlete entered that the heart-rate estimate reads (review 58), as the key of the task
/// that works it out.
private struct EnteredValues: Equatable {
    var profile: PowerProfile?
    var history: PowerProfileHistory?
}
