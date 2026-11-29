import SwiftUI
import CapybaraTraining

extension EnvironmentValues {
    /// The athlete's load curves (issue #734) for the weights a screen derives below it: set by
    /// the screen that learned them (`LoadCurveMemo`), the general chart elsewhere.
    @Entry var loadCurves: LoadCurves = .standard
}
