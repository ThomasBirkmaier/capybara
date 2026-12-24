import SwiftUI
import CapybaraTraining

/// The interval library (issue #463): the list, and a tap opens a ride's detail page. Pushed on
/// the Ride tab's path (#464), like the detail page.
struct RideLibraryScreen: View {
    var body: some View {
        ScrollView {
            RideLibraryList { template in
                NavigationLink(value: RideRoute.template(template.id)) {
                    RideLibraryRow(template: template, showsChevron: true)
                }
                .buttonStyle(.capyPress)
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.vertical, CapyTheme.space12)
        }
        .background(CapyTheme.background)
        // Issue #879: dragging the list hides the keyboard, so no result stays behind it.
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Interval library")
        .navigationBarTitleDisplayMode(.inline)
    }
}
