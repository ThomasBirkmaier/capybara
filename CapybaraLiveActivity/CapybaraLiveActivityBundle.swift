import SwiftUI
import WidgetKit

/// The widget extension's entry point (issue #514). It has no home-screen widgets, only the
/// rest timer's Live Activity.
@main
struct CapybaraLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        RestLiveActivity()
    }
}
