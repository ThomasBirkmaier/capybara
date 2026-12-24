import SwiftUI
import WidgetKit

/// The widget extension's entry point (issue #514): the rest timer's Live Activity and, since
/// issue #962, the ride's Live Activity and the "This week" home-screen widget, and since issue
/// #1093 the "Next session" Lock Screen widget and the "Today's session" control. It links only the
/// shared `CapybaraDesignTokens` library, never the training package.
@main
struct CapybaraLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        RestLiveActivity()
        RideLiveActivity()
        ThisWeekWidget()
        NextSessionWidget()
        TodaysSessionControl()
    }
}
