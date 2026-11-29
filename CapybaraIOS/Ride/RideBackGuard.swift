import SwiftUI

/// Review R-3: while a ride is under way, leaving it takes the Back button. The edge swipe is
/// off, so a thumb or a drop of sweat at the screen's edge can't pop the ride, which would pause
/// the stopwatch and let go of the trainer in the middle of an interval.
struct RideBackGuard: ViewModifier {
    let isActive: Bool
    @Environment(\.dismiss) private var dismiss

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
                            Label("Back", systemImage: "chevron.backward")
                        }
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
