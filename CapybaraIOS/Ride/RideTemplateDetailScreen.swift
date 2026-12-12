import SwiftUI
import SwiftData
import CapybaraTraining

/// One library ride (issue #463, mockup "3 · Library session + daily form"): title
/// with category and duration, the large structure strip, the day's form (#462) and a table of
/// the segments with their reference ("92–98 % FTP") and today's watts, resolved with the
/// current profile and form. "Plan into block" (#465) and "Start" (#464) appear when the caller
/// hands in their actions.
struct RideTemplateDetailScreen: View {
    let template: RideTemplate
    var onPlan: (() -> Void)?
    var onStart: ((DailyScaling) -> Void)?
    /// Issue #474: links "All rides of this unit" (a `RideRoute.history` push) when set; issue
    /// #856: the unit is this version of the template, its other versions are listed below.
    var historyKey: String?

    @Query private var profiles: [AthleteProfile]
    @State private var scaling = DailyScaling()

    private var profile: PowerProfile? { profiles.ownProfile?.powerProfile }

    var body: some View {
        let resolution = template.resolve(profile: profile, scaling: scaling)
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                VStack(alignment: .leading, spacing: CapyTheme.space4) {
                    Text(template.caption)
                        .capyOverline()
                        .foregroundStyle(.secondary)
                    Text(template.name)
                        .font(.capyDisplay)
                }
                .padding(.top, CapyTheme.space8)

                CapyCard(style: .classic) {
                    RideTemplateStrip(template: template, height: 56)
                }

                if template.segments.contains(where: { $0.power != nil }) {
                    DailyFormCard(scaling: $scaling, profile: profile)
                }

                if !resolution.unresolved.isEmpty {
                    Label(
                        "Some segments ride without a power target. Enter your power profile in Settings.",
                        systemImage: "info.circle"
                    )
                    .font(.capyCaption)
                    .foregroundStyle(.secondary)
                }

                // Issue #936: a hold needs the LTHR to turn its % into a heart-rate band.
                if !resolution.unheld.isEmpty {
                    Label(RideHoldText.needsThreshold, systemImage: "heart")
                    .font(.capyCaption)
                    .foregroundStyle(.secondary)
                }

                CapyCard(style: .classic) {
                    VStack(alignment: .leading, spacing: CapyTheme.space12) {
                        table(resolution.segments)
                        if resolution.segments.contains(where: \.holdsHeartRate) { RideHoldFootnote() }
                    }
                }

                if let historyKey {
                    NavigationLink(value: RideRoute.history(historyKey)) {
                        HStack {
                            Label("All rides of this unit", systemImage: "chart.line.uptrend.xyaxis")
                                .font(.capyLabel)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .foregroundStyle(CapyTheme.accent)
                        .padding(CapyTheme.cardPadding)
                        .background(
                            RoundedRectangle(cornerRadius: CapyTheme.radiusCard, style: .continuous)
                                .fill(CapyTheme.surface)
                        )
                    }
                    .buttonStyle(.plain)
                    // Issue #856: the template ridden with other segment lengths before.
                    RideOtherVersionsCard(key: historyKey)
                }

                if let note = template.note, !note.isEmpty {
                    Text(note)
                        .font(.capyBody)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle(template.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if onPlan != nil || onStart != nil {
                actions
                    .padding(.horizontal, CapyTheme.screenMargin)
                    .padding(.bottom, CapyTheme.space8)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: CapyTheme.rowGap) {
            if let onPlan {
                TintedPillButton(title: "Plan into block", systemImage: "calendar.badge.plus", action: onPlan)
            }
            if let onStart {
                GradientPillButton(title: "Start", systemImage: "play.fill", expands: true) {
                    onStart(scaling)
                }
            }
        }
    }

    private func table(_ resolved: [RideSegment]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: CapyTheme.space8, verticalSpacing: CapyTheme.space12) {
            GridRow {
                Text("Segment")
                Text("Time")
                Text("Reference")
                Text("Today")
            }
            .capyOverline()
            .foregroundStyle(.secondary)
            ForEach(Array(zip(template.segments, resolved).enumerated()), id: \.offset) { _, pair in
                let segment = pair.0
                let ride = pair.1
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(segment.name)
                            .font(.capyBody.weight(.semibold))
                        if ride.holdsHeartRate { RideHoldStartLine(segment: ride) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(RideFormat.clock(segment.seconds))
                        .font(.capyNum)
                        .fixedSize()
                    if ride.holdsHeartRate {
                        RideHoldCell(segment: ride, profile: profile)
                    } else {
                        Text(verbatim: segment.power?.text ?? String(localized: "Free"))
                            .font(.capyCaption)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    Text(verbatim: RideFormat.range(ride.power, unit: "W", none: "—"))
                        .font(.capyNum)
                        .fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
