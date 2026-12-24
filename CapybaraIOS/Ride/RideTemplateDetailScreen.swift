import SwiftUI
import SwiftData
import CapybaraTraining

/// One library ride (issue #463, mockup "3 · Library session + daily form"): title
/// with category and duration, the profile chart that reads out each segment with its reference
/// ("92–98 % FTP") and today's watts, resolved with the current profile and form (issue #989, in
/// place of the segment table), and the day's form (#462) as a button beside Start (#999).
/// "Plan into block" (#465) and "Start ride" (#464) appear when the caller
/// hands in their actions.
struct RideTemplateDetailScreen: View {
    let template: RideTemplate
    var onPlan: (() -> Void)?
    var onStart: ((DailyScaling) -> Void)?
    /// Issue #474: links "All rides of this session" (a `RideRoute.history` push) when set; issue
    /// #856: the unit is this version of the template, its other versions are listed below.
    var historyKey: String?

    @Query private var profiles: [AthleteProfile]
    @State private var scaling = DailyScaling()
    @State private var showsForm = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var profile: PowerProfile? { profiles.ownProfile?.powerProfile }

    var body: some View {
        let resolution = template.resolve(profile: profile, scaling: scaling)
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                VStack(alignment: .leading, spacing: CapyTheme.space4) {
                    Text(template.caption)
                        .font(.capyLabel.weight(.medium))
                        .foregroundStyle(CapyTheme.muted)
                    Text(template.name)
                        .font(.capyTabTitle)
                        .foregroundStyle(CapyTheme.ink)
                        .capyLargeTitle()
                }
                .padding(.top, CapyTheme.space8)

                // Issue #1094: at the accessibility sizes the segments are a long list, so form
                // and Start come before it instead of after the whole list.
                if hasActions, dynamicTypeSize.isAccessibilitySize {
                    actions
                }

                CapyCard {
                    VStack(alignment: .leading, spacing: CapyTheme.space12) {
                        if dynamicTypeSize.isAccessibilitySize {
                            // The readout box can't hold the targets at these sizes (#698).
                            RideTemplateStrip(template: template, height: 56)
                            RideSegmentList(segments: resolution.segments, profile: profile) { index in
                                template.segments.indices.contains(index)
                                    ? template.segments[index].power?.text : nil
                            }
                        } else {
                            RideTemplateProfileChart(
                                template: template, resolved: resolution.segments, profile: profile
                            )
                        }
                        if resolution.segments.contains(where: \.holdsHeartRate) { RideHoldFootnote() }
                    }
                }

                // Issue #999: form and Start right under the chart, in the page (as in the mockup),
                // not pinned to the screen's bottom edge.
                if hasActions, !dynamicTypeSize.isAccessibilitySize {
                    actions
                }

                if !resolution.unresolved.isEmpty {
                    PowerProfileLink(RideHoldText.needsPowerProfile, systemImage: "info.circle")
                }

                // Issue #936: a hold needs the LTHR to turn its % into a heart-rate band.
                if !resolution.unheld.isEmpty {
                    PowerProfileLink(RideHoldText.needsThreshold, systemImage: "heart")
                }

                if let historyKey {
                    NavigationLink(value: RideRoute.history(historyKey)) {
                        // Issue #957: a list row, grey symbol, `ink` title, `faint` chevron.
                        HStack(spacing: CapyTheme.space12) {
                            CapyIconBadge(systemImage: "chart.line.uptrend.xyaxis")
                            Text("All rides of this session")
                                .font(.capyRowTitle)
                                .foregroundStyle(CapyTheme.ink)
                            Spacer()
                            CapyRowChevron()
                        }
                        .capyRowCard()
                    }
                    .buttonStyle(.capyPress)
                    // Issue #856: the template ridden with other segment lengths before.
                    RideOtherVersionsCard(key: historyKey)
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        // Issue #1094: the name stands large at the top; the bar shows it once that has scrolled away.
        .capyCollapsingTitle(template.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var hasActions: Bool { onPlan != nil || onStart != nil || offersForm }

    /// The day's form applies only to a ride with watts to scale.
    private var offersForm: Bool { template.segments.contains { $0.power != nil } }

    /// One row while it fits; otherwise (narrow screens, large text) the form and "Plan into
    /// block" above a full-width Start.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: CapyTheme.rowGap) {
                planButton
                formButton
                startButton
            }
            VStack(spacing: CapyTheme.space8) {
                HStack(spacing: CapyTheme.rowGap) {
                    formButton
                    planButton
                    Spacer(minLength: 0)
                }
                startButton
            }
        }
        .sheet(isPresented: $showsForm) {
            DailyFormSheet(scaling: $scaling, profile: profile, template: template)
        }
    }

    @ViewBuilder
    private var planButton: some View {
        if let onPlan {
            TintedPillButton(title: "Plan into block", systemImage: "calendar.badge.plus", action: onPlan)
        }
    }

    @ViewBuilder
    private var formButton: some View {
        if offersForm {
            DailyFormButton(scaling: scaling) { showsForm = true }
        }
    }

    @ViewBuilder
    private var startButton: some View {
        if let onStart {
            PrimaryTintButton(title: "Start ride", systemImage: "play.fill", expands: true) {
                onStart(scaling)
            }
        }
    }
}
