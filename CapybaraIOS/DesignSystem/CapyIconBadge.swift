import SwiftUI

/// Round tinted icon badge (issue #525): a 28 pt circle at 16 % of `tint` with the SF Symbol in
/// `tint`. The ride's metric-card headers introduced it; card headers and settings rows across
/// the app use it instead of square icon tiles.
struct CapyIconBadge: View {
    let systemImage: String
    var tint: Color = CapyTheme.accent

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: CapyTheme.iconBadge, height: CapyTheme.iconBadge)
            .background(Circle().fill(tint.opacity(0.16)))
    }
}
