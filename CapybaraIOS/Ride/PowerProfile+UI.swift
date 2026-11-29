import SwiftUI
import CapybaraTraining

/// Display names of the power profile's four values (issue #462). General training terms only,
/// no vendor names.
extension PowerProfile.Reference {
    var title: String {
        switch self {
        case .sprint: return String(localized: "Sprint power")
        case .anaerobic: return String(localized: "Anaerobic capacity")
        case .map: return String(localized: "Maximal aerobic power (MAP)")
        case .threshold: return String(localized: "Threshold power (FTP)")
        }
    }

    /// A short name for compact rows ("MAP", "FTP").
    var shortTitle: String {
        switch self {
        case .sprint: return String(localized: "Sprint")
        case .anaerobic: return String(localized: "Anaerobic")
        case .map: return String(localized: "MAP")
        case .threshold: return String(localized: "FTP")
        }
    }

    var explanation: String {
        switch self {
        case .sprint: return String(localized: "Peak power · about 5 s")
        case .anaerobic: return String(localized: "Short, very hard efforts · about 1 min")
        case .map: return String(localized: "VO2max range · about 5 min")
        case .threshold: return String(localized: "Sustained power at threshold · about 60 min")
        }
    }
}

/// "+3 %", "±0 %", "−5 %" for the day's form.
enum PercentFormat {
    static func signed(_ percent: Int) -> String {
        if percent == 0 { return "±0 %" }
        return percent > 0 ? "+\(percent) %" : "−\(-percent) %"
    }
}

/// Names and values of what a ride was ridden with (issue #486).
extension RideSettings.Item {
    var title: String {
        switch self {
        case .reference(let reference): return reference.shortTitle
        case .maxHeartRate: return String(localized: "Max HR")
        case .thresholdHeartRate: return String(localized: "LTHR")
        case .form: return String(localized: "Form")
        case .referenceForm(let reference): return String(localized: "Form \(reference.shortTitle)")
        }
    }

    func text(_ value: Int?) -> String {
        guard let value else { return "—" }
        switch self {
        case .reference: return "\(value) W"
        case .maxHeartRate, .thresholdHeartRate: return "\(value) bpm"
        case .form, .referenceForm: return PercentFormat.signed(value)
        }
    }
}

/// Names of the profile's values over time (issue #631).
extension PowerProfile.Value {
    /// "FTP", "Max HR", "LTHR".
    var shortTitle: String {
        if let reference { return reference.shortTitle }
        return self == .maxHeartRate ? String(localized: "Max HR") : String(localized: "LTHR")
    }

    /// "FTP 250 W", "LTHR 172 bpm".
    func text(_ amount: Int) -> String {
        reference == nil ? "\(shortTitle) \(amount) bpm" : "\(shortTitle) \(amount) W"
    }
}

extension PowerProfileTimeline.Resolved {
    /// What the zones of `kind` were worked out from (issue #631): "Zones from FTP 245 W of that
    /// day." plus whether it is estimated. nil without the value.
    func zoneBasis(_ kind: TrainingZones.Kind) -> String? {
        let value: PowerProfile.Value = kind == .power ? .threshold : heartRateZoneValue
        guard let amount = profile.value(value) else { return nil }
        let text = value.text(amount)
        if isBorrowed(value) {
            return String(localized: "Zones from \(text), the oldest value known: too few rides to estimate.")
        }
        return isEstimated(value)
            ? String(localized: "Zones from \(text), estimated from the rides of that time.")
            : String(localized: "Zones from \(text) of that day.")
    }
}
