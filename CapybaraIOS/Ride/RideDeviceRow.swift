import SwiftUI
import CapybaraTraining

/// The ride screens' paired devices (issue #449, shared by the planned and the free ride since
/// #484): one chip per device, a filled dot when connected and a hollow one while
/// (re)connecting, and below them why the devices can't connect (Bluetooth off, review L1; not
/// found, #896) and why the trainer isn't holding ERG or the resistance level when it should.
/// Nothing without paired devices.
struct RideDeviceRow: View {
    @Environment(SensorHub.self) private var sensors

    var body: some View {
        if !sensors.paired.isEmpty {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                chips
                if let problem = sensors.deviceProblem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.capyCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                if let hint = trainerHint {
                    Label(hint, systemImage: "exclamationmark.triangle")
                        .font(.capyCaption)
                        .foregroundStyle(.secondary)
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

    private var chips: some View {
        HStack(spacing: CapyTheme.space8) {
            ForEach(PairedSensors.Role.allCases.filter { sensors.paired[$0] != nil }, id: \.self) { role in
                let isConnected = sensors.links[role] == .connected
                let isMissing = sensors.links[role] == .notFound
                Label {
                    Text(role.title)
                } icon: {
                    Image(systemName: isConnected ? "circle.fill" : isMissing ? "circle.slash" : "circle.dashed")
                        .foregroundStyle(isConnected ? CapyTheme.success : .secondary)
                }
                .font(.capyCaption)
                .lineLimit(1)
                .padding(.horizontal, CapyTheme.space8)
                .padding(.vertical, CapyTheme.space4)
                .background(Capsule().fill(CapyTheme.surfaceRaised))
                .accessibilityLabel(Text(isConnected
                    ? String(localized: "\(role.title) connected")
                    : isMissing ? String(localized: "\(role.title) not found")
                    : String(localized: "\(role.title) connecting")))
            }
            Spacer(minLength: 0)
        }
    }
}
