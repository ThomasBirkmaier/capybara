import SwiftUI

/// A row or card-header symbol (design language §1.4, issue #956): a plain SF Symbol in `muted`
/// in a `rowSymbol` (22 pt) box, never on a colored plaque. `tint` is for the few symbols that
/// carry a data color: a session's kind (`strength`, `ride`) or a ride metric's zone color.
struct CapyIconBadge: View {
    let systemImage: String
    var tint: Color = CapyTheme.muted

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(tint)
            .frame(width: CapyTheme.rowSymbol, height: CapyTheme.rowSymbol)
    }
}
