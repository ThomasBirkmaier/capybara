import SwiftUI

/// Review R-3: while a ride is under way, leaving it takes the Back button. The edge swipe is
/// off, so a thumb or a drop of sweat at the screen's edge can't pop the ride, which would pause
/// the stopwatch and let go of the trainer in the middle of an interval.
struct RideBackGuard: ViewModifier {
    let isActive: Bool
    @Environment(\.dismiss) private var dismiss

    /// The system Back button's chevron in its size and weight. The image brings both itself: a
    /// toolbar drops the font, scale and color set on a button's label.
    private static let chevron: Image = {
        let configuration = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold, scale: .large)
        guard let symbol = UIImage(systemName: "chevron.backward", withConfiguration: configuration) else {
            return Image(systemName: "chevron.backward")
        }
        return Image(uiImage: symbol).renderingMode(.template)
    }()

    func body(content: Content) -> some View {
        content
            // Hiding the system Back button also switches off the swipe-back gesture.
            .navigationBarBackButtonHidden(isActive)
            .toolbar {
                if isActive {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            dismiss()
                        } label: {
                            Label {
                                Text("Back")
                            } icon: {
                                Self.chevron
                            }
                        }
                        // In ink like the system's Back button it stands in for, not in the tint
                        // of the bar's other buttons.
                        .tint(CapyTheme.ink)
                        .accessibilityLabel(Text("Back"))
                    }
                }
            }
    }
}

extension View {
    /// See `RideBackGuard`.
    func rideBackGuard(isActive: Bool) -> some View {
        modifier(RideBackGuard(isActive: isActive))
    }
}
