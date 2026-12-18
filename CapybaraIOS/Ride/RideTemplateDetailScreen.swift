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
                        .font(.capyLabel.weight(.medium))
                        .foregroundStyle(CapyTheme.muted)
                    Text(template.name)
                        .font(.capyTabTitle)
                        .foregroundStyle(CapyTheme.ink)
                }
                .padding(.top, CapyTheme.space8)

                CapyCard {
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
                    .foregroundStyle(CapyTheme.muted)
                }

                // Issue #936: a hold needs the LTHR to turn its % into a heart-rate band.
                if !resolution.unheld.isEmpty {
                    Label(RideHoldText.needsThreshold, systemImage: "heart")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                }

                CapyCard {
                    VStack(alignment: .leading, spacing: CapyTheme.space12) {
                        table(resolution.segments)
                        if resolution.segments.contains(where: \.holdsHeartRate) { RideHoldFootnote() }
                    }
                }

                if let historyKey {
                    NavigationLink(value: RideRoute.history(historyKey)) {
                        // Issue #957: a list row, grey symbol, `ink` title, `faint` chevron.
                        HStack(spacing: CapyTheme.space12) {
                            CapyIconBadge(systemImage: "chart.line.uptrend.xyaxis")
                            Text("All rides of this unit")
                                .font(.capyRowTitle)
                                .foregroundStyle(CapyTheme.ink)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.capyCaption.weight(.semibold))
                                .foregroundStyle(CapyTheme.faint)
                        }
                        .capyRowCard()
                    }
                    .buttonStyle(.plain)
                    // Issue #856: the template ridden with other segment lengths before.
                    RideOtherVersionsCard(key: historyKey)
                }

                if let note = template.note, !note.isEmpty {
                    Text(note)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.muted)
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
                    .padding(.vertical, CapyTheme.space8)
                    // Opaque like DayPreviewSheet's, so the plan scrolls away behind the button instead of
                    // showing through its translucent tint wash (design language §6).
                    .background(CapyTheme.background)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: CapyTheme.rowGap) {
            if let onPlan {
                TintedPillButton(title: "Plan into block", systemImage: "calendar.badge.plus", action: onPlan)
            }
            if let onStart {
                PrimaryTintButton(title: "Start", systemImage: "play.fill", expands: true) {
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
            .font(.capySubhead.weight(.semibold))
            .foregroundStyle(CapyTheme.muted)
            ForEach(Array(zip(template.segments, resolved).enumerated()), id: \.offset) { _, pair in
                let segment = pair.0
                let ride = pair.1
                RideTableSeparator().gridCellUnsizedAxes(.horizontal)
                GridRow(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(segment.name)
                            .font(.capyLabel.weight(.medium))
                            .foregroundStyle(CapyTheme.ink)
                        if ride.holdsHeartRate { RideHoldStartLine(segment: ride) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(RideFormat.clock(segment.seconds))
                        .font(.capyLabel.monospacedDigit())
                        .foregroundStyle(CapyTheme.ink)
                        .fixedSize()
                    if ride.holdsHeartRate {
                        RideHoldCell(segment: ride, profile: profile)
                    } else {
                        Text(verbatim: segment.power?.text ?? String(localized: "Free"))
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                            .fixedSize()
                    }
                    Text(verbatim: RideFormat.range(ride.power, unit: "W", none: "—"))
                        .font(.capyLabel.monospacedDigit())
                        .foregroundStyle(CapyTheme.ink)
                        .fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
