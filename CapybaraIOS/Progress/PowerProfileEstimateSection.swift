import SwiftUI
import CapybaraTraining

/// The power profile's "From your rides" (issue #712): the running FTP estimate with its
/// range, the aerobic power, and a step the athlete may take over into the FTP field. It only
/// fills the field; nothing is saved before the athlete taps Save.
struct PowerProfileEstimateSection: View {
    let standing: ThresholdEstimate.Standing
    /// The FTP typed into the form, so a taken proposal isn't offered again.
    let typedThreshold: Int?
    let onUse: (Int) -> Void

    var body: some View {
        if standing.isPending {
            Section {
                Text("Reading your imported rides. The estimate shows once that is done.")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                    .capyListRow()
            } header: {
                Text("From your rides")
            }
        } else if let current = standing.current {
            Section {
                row("FTP estimate", caption: caption(current), value: current.watts)
                if let watts = standing.aerobicWatts, let heartRate = standing.aerobicHeartRate {
                    row(
                        "Aerobic power", caption: String(localized: "At \(heartRate) bpm, from the same rides"),
                        value: watts
                    )
                }
                if let proposal = standing.proposal, proposal.proposed != typedThreshold {
                    Button {
                        onUse(proposal.proposed)
                    } label: {
                        Text("Use \(proposal.proposed) W as FTP")
                    }
                    .capyListRow()
                }
            } header: {
                Text("From your rides")
            } footer: {
                footer(current)
            }
        }
    }

    private func row(_ title: LocalizedStringKey, caption: String, value: Int) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(caption)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            Spacer(minLength: CapyTheme.space8)
            ValueUnitText("\(value)", unit: "W", size: .rowValue)
        }
        .accessibilityElement(children: .combine)
        .capyListRow()
    }

    private func caption(_ current: ThresholdEstimate.Current) -> String {
        guard let estimate = current.fromHeartRate else {
            return String(localized: "95 % of your best 20 minutes in 90 days")
        }
        if let day = current.carriedFrom {
            let date = day.formatted(date: .abbreviated, time: .omitted)
            return String(localized: "\(current.low)–\(current.high) W · carried forward from \(date)")
        }
        return String(localized: "\(current.low)–\(current.high) W · \(estimate.rides) rides in 12 weeks")
    }

    @ViewBuilder
    private func footer(_ current: ThresholdEstimate.Current) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            if current.fromHeartRate != nil, let heartRate = standing.thresholdHeartRate {
                Text("Read from your heart rate at steady power: where it reaches \(heartRate) bpm.")
                if let day = current.carriedFrom {
                    // Issue #736: the last 12 weeks give no line that counts; the last estimate counts
                    // on, fading slowly after 90 days (issue #758).
                    let date = day.formatted(date: .abbreviated, time: .omitted)
                    Text("The last 12 weeks give no clear line today, so the estimate of \(date) carries on.")
                    Text("After 90 days it fades slowly; its range widens each week until steady rides place it again.")
                }
                switch standing.thresholdHeartRateSource {
                case .learned(let day):
                    let date = day.formatted(date: .abbreviated, time: .omitted)
                    Text("\(heartRate) bpm is 95 % of your highest 20-minute heart rate on a hard ride (\(date)).")
                    Text("Save your LTHR to use it instead.")
                case .assumed:
                    Text("\(heartRate) bpm is 89 % of your maximum heart rate. Save your LTHR to use it instead.")
                case .entered, nil:
                    EmptyView()
                }
            } else {
                Text("Rides held below your limit make this value too low, never too high.")
                if standing.thresholdHeartRate == nil {
                    Text("Save your maximum heart rate or LTHR to also get an estimate from your heart rate.")
                } else {
                    Text("Your heart rate can't place it more closely yet.")
                    Text("That takes five rides with heart rate and steady power, easy and hard, in 12 weeks.")
                }
            }
            if let floor = current.floorWatts, current.fromHeartRate != nil {
                Text("Your best 20 minutes of the last 90 days put it at \(floor) W or more.")
            }
        }
    }
}
