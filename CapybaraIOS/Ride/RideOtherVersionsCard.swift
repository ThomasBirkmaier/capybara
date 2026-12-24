import SwiftUI
import SwiftData
import CapybaraTraining

/// Issue #856: the other versions of a unit's lineage — the same template ridden with other
/// segment lengths — each with its rides and last ride, opening its own history
/// (`RideRoute.history`). They are never compared with the unit's rides. Shows nothing when there
/// are none.
struct RideOtherVersionsCard: View {
    /// `RideHistory.key` of the version shown above the card.
    let key: String

    @Query private var days: [TrainingDay]

    var body: some View {
        let versions = RideHistory.otherVersions(ofKey: key, days: days)
        if !versions.isEmpty {
            // A list, so its title stands above the card (design language §6 "Section titles",
            // issue #1033).
            VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
                HStack(spacing: 0) {
                    Text("Other versions")
                        .capySectionTitle()
                        .foregroundStyle(CapyTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    CapyInfoButton(
                        "Why these are apart",
                        lines: "Ridden with other segment lengths, so not compared with these rides."
                    )
                }
                CapyRowGroup {
                    ForEach(Array(versions.enumerated()), id: \.element.id) { index, version in
                        if index > 0 { CapyRowDivider() }
                        NavigationLink(value: RideRoute.history(version.key)) {
                            row(version)
                        }
                        .buttonStyle(.capyPress)
                    }
                }
            }
            .padding(.top, CapyTheme.space8)
        }
    }

    private func row(_ version: RideHistory.Version) -> some View {
        let last = version.lastRide.formatted(.dateTime.day().month(.abbreviated))
        let segments = CountText.segments(version.segmentSeconds.count)
        return HStack(spacing: CapyTheme.space8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: version.name.isEmpty ? String(localized: "Ride") : version.name)
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                Text("\(version.totalSeconds / 60) min · \(segments) · last \(last)")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            Spacer(minLength: 0)
            CapyRowChevron()
        }
        .capyGroupRow()
        .accessibilityElement(children: .combine)
    }
}
