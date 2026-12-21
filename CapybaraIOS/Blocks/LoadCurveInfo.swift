import SwiftUI
import CapybaraTraining

/// Which curve a lift's weights and estimates read (issue #734): the general chart or the
/// athlete's own curve, and what the own curve says. Since M4 of the consistency review it stands
/// behind the ⓘ of the "Estimated 1RM" card instead of as a standing line under the figures.
enum LoadCurveInfo {
    static func line(_ learned: LoadCurve.Learned?) -> LocalizedStringResource {
        guard let learned else { return "Load curve: general" }
        switch learned.reading {
        case .general(let days):
            let needed = LoadCurve.minimumPersonalDays
            return "Load curve: general · \(days) of \(needed) training days measured"
        case .matchesChart:
            return "Load curve: personal · matches the general chart"
        case .harder(let percent):
            return "Load curve: personal · long sets are \(percent) % harder for you than the chart says"
        case .easier(let percent):
            return "Load curve: personal · long sets are \(percent) % easier for you than the chart says"
        }
    }
}
