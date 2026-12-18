import SwiftUI
import CapybaraTraining

/// The ride screens' paired devices (issue #449, shared by the planned and the free ride since
/// #484): one chip per device, a ring around its symbol showing its battery (#928), and below
/// them why the devices can't connect (Bluetooth off, review L1; not found, #896) and why the
/// trainer isn't holding ERG or the resistance level when it should. Nothing without paired
/// devices.
struct RideDeviceRow: View {
    @Environment(SensorHub.self) private var sensors

    var body: some View {
        if !sensors.paired.isEmpty {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                chips
                if let problem = sensors.deviceProblem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                        .lineLimit(3)
                }
                if let hint = trainerHint {
                    Label(hint, systemImage: "exclamationmark.triangle")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                        .lineLimit(2)
                }
            }
        }
    }

    private var trainerHint: String? {
        switch sensors.trainerStatus {
        case .refused: String(localized: "Another app controls the trainer. Riding without ERG.")
        case .unsupported: String(localized: "The trainer doesn't accept power targets. Riding without ERG.")
        // Fable review B6: a control point that stays silent.
        case .noAnswer: String(localized: "The trainer doesn't answer.")
        case .off, .requesting:
            // Fable review B5: Free mode's resistance level was refused.
            sensors.trainerRefusesResistance
                ? String(localized: "The trainer doesn't accept resistance levels. Riding on a flat road.")
                : nil
        case .erg: nil
        }
    }

    /// Issue #928: one ring chip per device, the shifting last.
    private var chips: some View {
        HStack(spacing: CapyTheme.space8) {
            ForEach(PairedSensors.Role.allCases.filter { sensors.paired[$0] != nil }, id: \.self) { role in
                DeviceBatteryChip(kind: .role(role))
            }
            if sensors.paired.shifting != nil {
                DeviceBatteryChip(kind: .shifting)
            }
            Spacer(minLength: 0)
        }
    }
}
