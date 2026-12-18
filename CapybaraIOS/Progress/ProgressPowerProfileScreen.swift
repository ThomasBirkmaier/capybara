import SwiftUI
import SwiftData
import CapybaraTraining

/// Progress › Power profile (issue #724): today's FTP, MAP, LTHR and maximum heart rate, and the
/// same charts over time as Settings › Power profile › History (`PowerProfileHistoryCharts`), so
/// the bike's progress sits next to the lifts' without a detour through Settings. Read-only; values
/// are entered in Settings. Always the own profile: a coached athlete has no rides, so the
/// Progress tab offers this page only for the own profile.
struct ProgressPowerProfileScreen: View {
    @Query private var profiles: [AthleteProfile]
    @Query private var days: [TrainingDay]
    @Query private var activities: [ExternalActivity]

    /// Issue #712: the estimate from the heart rate at steady power, worked out when the screen
    /// opens.
    @State private var estimate: ThresholdEstimate.Standing?

    private var profile: AthleteProfile? { profiles.ownProfile }

    var body: some View {
        let timeline = PowerProfileTimeline(profile: profile, days: days, activities: activities)
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                todayCard(timeline.profile(at: Date()))
                PowerProfileHistoryCharts(
                    timeline: timeline,
                    heartRatePoints: estimate?.series ?? [], aerobicHeartRate: estimate?.aerobicHeartRate
                )
                Text("Values you know are entered in Settings › Power profile.")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            .padding(.top, CapyTheme.space16)
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        // While imported rides still wait for their steady parts, look again every few seconds,
        // so the heart-rate charts appear once they're ready instead of on the next visit.
        .task {
            while !Task.isCancelled {
                let standing = ThresholdEstimate.standing(profile: profile, days: days, activities: activities)
                estimate = standing
                guard standing.isPending else { break }
                do { try await Task.sleep(for: .seconds(3)) } catch { break }
            }
        }
        .navigationTitle("Power profile")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Today's values; an estimated one is marked "≈", a missing one shows a dash.
    private func todayCard(_ resolved: PowerProfileTimeline.Resolved) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                Text("Today")
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.ink)
                    .accessibilityAddTraits(.isHeader)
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
                if !resolved.estimated.isEmpty {
                    Text("≈ estimated from your rides.")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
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
