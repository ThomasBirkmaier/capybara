import SwiftUI
import CapybaraTraining

/// Progress › Bike: the best power per duration as a radar (issue #726) and the way to the power
/// profile over time (issue #724). Both sit behind one row of the tab's history card, so the tab
/// itself stays short. Own profile only: a coached athlete has no rides.
struct ProgressBikeScreen: View {
    @Environment(AppRouter.self) private var router
    /// Every ride's best power per duration; empty before the first ride with power.
    let rides: [PowerCurve.RideCurve]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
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
                    ProgressPowerCurveCard(rides: rides) { scale, anchor in
                        router.progressPath.append(.powerCurve(scale, anchor))
                    }
                }
                CapyRowGroup {
                    ProgressLinkRow("Power profile", systemImage: "bolt") {
                        router.progressPath.append(.powerProfile)
                    }
                }
            }
            .padding(.top, CapyTheme.space16)
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle("Bike")
        .navigationBarTitleDisplayMode(.inline)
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
                Image(systemName: "chevron.right")
                    .font(.capyCaption.weight(.semibold))
                    .foregroundStyle(CapyTheme.faint)
            }
            .capyGroupRow()
        }
        .buttonStyle(.plain)
    }
}
