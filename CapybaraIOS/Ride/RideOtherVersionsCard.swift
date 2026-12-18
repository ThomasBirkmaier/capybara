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
            CapyCard {
                VStack(alignment: .leading, spacing: CapyTheme.space12) {
                    VStack(alignment: .leading, spacing: CapyTheme.space4) {
                        Text("Other versions")
                            .font(.capyCardTitle)
                            .foregroundStyle(CapyTheme.ink)
                        Text("Ridden with other segment lengths, so not compared with these rides.")
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(versions) { version in
                        RideTableSeparator()
                        NavigationLink(value: RideRoute.history(version.key)) {
                            row(version)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func row(_ version: RideHistory.Version) -> some View {
        let last = version.lastRide.formatted(.dateTime.day().month(.abbreviated))
        return HStack(spacing: CapyTheme.space8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: version.name.isEmpty ? String(localized: "Ride") : version.name)
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                Text("\(version.totalSeconds / 60) min · \(version.segmentSeconds.count) segments")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                Text("\(version.rideCount) rides · last \(last)")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.capyCaption.weight(.semibold))
                .foregroundStyle(CapyTheme.faint)
        }
        .frame(minHeight: CapyTheme.minTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
