import Foundation

/// New ride templates a plan adds to the athlete's own library (issue #463): a fresh id that
/// isn't a built-in one, a name, at least one segment, positive durations and percentages.
/// Replacing one of the athlete's own templates by its id is allowed. Issue #856: `basedOn`
/// follows the lineage rules (`checkRideTemplateLineage`).
extension InterchangePlanValidator.Run {

    nonisolated mutating func checkRideTemplates() {
        var seen = Set<String>()
        for (index, template) in (plan.rideTemplates ?? []).enumerated() {
            let id = template.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let path = InterchangePlanPath.join("rideTemplates", id.isEmpty ? "[\(index)]" : id)
            if id.isEmpty {
                error(.invalidRideTemplate, path, "A ride template needs an \"id\".")
            } else if RideLibrary.ids().contains(id) {
                error(.invalidRideTemplate, path, "\"\(id)\" is a built-in template — choose another id.")
            } else if !seen.insert(id).inserted {
                error(.invalidRideTemplate, path, "The id \"\(id)\" is used twice.")
            }
            if template.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                error(.invalidRideTemplate, path, "A ride template needs a name.")
            }
            if template.segments.isEmpty {
                error(.invalidRideTemplate, path, "A ride template needs at least one segment.")
            }
            for (segmentIndex, segment) in template.segments.enumerated() {
                let segmentPath = InterchangePlanPath.join(path, "segments[\(segmentIndex)]")
                if segment.seconds <= 0 {
                    error(.invalidRideTemplate, segmentPath, "Duration must be greater than 0 seconds.")
                }
                if let power = segment.power, power.lowerPercent <= 0 || power.upperPercent > 400 {
                    error(.invalidRideTemplate, segmentPath, "Power percentages must be between 1 and 400.")
                }
                if segment.mode == .erg, segment.power == nil {
                    error(.invalidRideTemplate, segmentPath, "An ERG segment needs a power target.")
                }
                checkHeartRate(segment, path: segmentPath)
            }
        }
        checkRideTemplateLineage()
    }

    /// Issue #631: a heart-rate target in % of the maximum or of the LTHR, within what a heart can
    /// hold, and a reference only together with a target.
    private nonisolated mutating func checkHeartRate(_ segment: RideTemplate.Segment, path: String) {
        let onThreshold = segment.heartRateReference == .thresholdHeartRate
        if let range = segment.heartRatePercent {
            let limit: ClosedRange<Double> = onThreshold ? 40...120 : 30...100
            if !limit.contains(range.lower) || !limit.contains(range.upper) {
                let reference = onThreshold ? "the LTHR" : "the maximum heart rate"
                let bounds = "\(Int(limit.lowerBound))–\(Int(limit.upperBound))"
                error(.invalidRideTemplate, path, "Heart rate must be \(bounds) % of \(reference).")
            }
        } else if segment.heartRateReference != nil {
            error(.invalidRideTemplate, path, "\"heartRateReference\" needs a \"heartRatePercent\".")
        }
    }
}
