import SwiftUI
import CapybaraTraining

/// "History of this unit ›" with the number of rides (issue #627): opens `RideHistoryScreen`
/// for `key`, pushed onto the Ride tab's path when `pushes`, else as a sheet. Shown by a ride's
/// page once the unit has another ride. Issue #858: "History of this route ›" for the rides on
/// one route, keyed by `RideHistory.routeKey`.
struct RideHistoryLink: View {
    /// `RideHistory.key` of the unit, or `RideHistory.routeKey` of a route.
    let key: String
    let rideCount: Int
    var title: LocalizedStringKey = "History of this unit"
    /// Whether the screen sits on the Ride tab's path, which knows `RideRoute.history`.
    var pushes = false

    @Environment(AppRouter.self) private var router: AppRouter?
    @State private var showsSheet = false

    var body: some View {
        Button {
            if pushes, let router {
                router.ridePath.append(.history(key))
            } else {
                showsSheet = true
            }
        } label: {
            CapyCard(style: .classic, padding: CapyTheme.space12) {
                HStack(spacing: CapyTheme.space8) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                    Text(title)
                    Spacer(minLength: 0)
                    Text("\(rideCount) rides")
                        .font(.capyCaption)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CapyTheme.accent)
                .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showsSheet) {
            RideHistorySheet(key: key)
        }
    }
}
