import SwiftUI
import CapybaraTraining

/// Progress › Bike (issue #987): everything about the bike on one page, as the lifts have theirs.
/// First the power curve, the best power per duration as a radar (issue #726) and the same period
/// as a curve read under the finger, both on one period; then the power profile over time (issue
/// #724). Own profile only: a coached athlete has no rides.
struct ProgressBikeScreen: View {
    /// Every ride's best power per duration; empty before the first ride with power.
    let rides: [PowerCurve.RideCurve]

    @State private var scale: TrainingTime.Scale = .month
    /// A date inside the shown period; nil follows today.
    @State private var anchor: Date?
    /// The tapped spoke, an index of `PowerCurve.durations`.
    @State private var selected: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.sectionGap) {
                VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                    powerCurve
                }
                VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
                    CapySectionHeader(title: String(localized: "Power profile"))
                    ProgressPowerProfileSection()
                }
            }
            .padding(.top, CapyTheme.space16)
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle("Bike")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: scale) {
            // Issue #961: in the same motion as the scale switch, so radar and curve morph in one go.
            withAnimation(ProgressScaleSegmented.animation(reduceMotion: reduceMotion)) {
                anchor = nil
                selected = nil
            }
        }
    }

    /// The radar and the curve of one period, worked out once for both.
    @ViewBuilder private var powerCurve: some View {
        if rides.isEmpty {
            CapyCard {
                VStack(alignment: .leading, spacing: CapyTheme.space8) {
                    Text("Power curve")
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Ride or import a ride with power to see your power curve.")
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            let overview = PowerCurve.overview(rides: rides, scale: scale, anchor: anchor ?? Date())
            ProgressPowerCurveCard(
                overview: overview, scale: $scale, selected: selected,
                onSelect: { index in selected = selected == index ? nil : index },
                page: { count in anchor = PowerCurve.anchor(scale, from: anchor, by: count) }
            )
            ProgressPowerCurveLineCard(overview: overview, selected: selected)
        }
    }
}

/// A row that opens a page of the Progress tab, one row of a `CapyRowGroup` (#957): the grey
/// symbol, the title, the chevron.
struct ProgressLinkRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    let action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: CapyTheme.space12) {
                CapyIconBadge(systemImage: systemImage)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                Spacer()
                CapyRowChevron()
            }
            .capyGroupRow()
        }
        .buttonStyle(.capyPress)
    }
}
