import SwiftUI
import CapybaraTraining

/// The ride screens' paired devices (issue #449, shared by the planned and the free ride since
/// #484): one chip per device, a filled dot when connected and a hollow one while
/// (re)connecting, and below them why the trainer isn't holding ERG when it should. Nothing
/// without paired devices.
struct RideDeviceRow: View {
    @Environment(SensorHub.self) private var sensors

    var body: some View {
        if !sensors.paired.isEmpty {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                chips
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
        case .off, .requesting, .erg: nil
        }
    }

    private var chips: some View {
        HStack(spacing: CapyTheme.space8) {
            ForEach(PairedSensors.Role.allCases.filter { sensors.paired[$0] != nil }, id: \.self) { role in
                let isConnected = sensors.links[role] == .connected
                Label {
                    Text(role.title)
                } icon: {
                    Image(systemName: isConnected ? "circle.fill" : "circle.dashed")
                        .foregroundStyle(isConnected ? CapyTheme.success : .secondary)
                }
                .font(.capyCaption)
                .lineLimit(1)
                .padding(.horizontal, CapyTheme.space8)
                .padding(.vertical, CapyTheme.space4)
                .background(Capsule().fill(CapyTheme.surfaceRaised))
                .accessibilityLabel(Text(isConnected
                    ? String(localized: "\(role.title) connected")
                    : String(localized: "\(role.title) connecting")))
            }
            Spacer(minLength: 0)
        }
    }
}
