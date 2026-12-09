import Foundation

extension Calendar {
    /// The app's weeks run Monday to Sunday, whatever the locale says (kept so on purpose). The
    /// one place that sets it (review L48, issue #898); the ISO 8601 calendar of the training
    /// load and the focus starts its weeks on Monday as well.
    nonisolated public var mondayFirst: Calendar {
        var calendar = self
        calendar.firstWeekday = 2
        return calendar
    }
}
