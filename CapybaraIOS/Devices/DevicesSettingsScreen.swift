import SwiftUI
import CapybaraTraining

extension PairedSensors.Role {
    var title: String {
        switch self {
        case .trainer: String(localized: "Trainer")
        case .powerMeter: String(localized: "Power meter")
        case .heartRate: String(localized: "Heart-rate strap")
        }
    }

    var systemImage: String {
        switch self {
        case .trainer: "bicycle"
        case .powerMeter: "bolt.fill"
        case .heartRate: "heart.fill"
        }
    }
}

extension RideSensorSource {
    /// The source line of a ride corridor ("Pedals").
    var title: String {
        switch self {
        case .pedals: String(localized: "Pedals")
        case .trainer: String(localized: "Trainer")
        case .strap: String(localized: "Strap")
        }
    }
}

/// Settings › Devices (issue #449): the trainer, power meter and heart-rate strap a ride
/// connects to. Search finds devices that advertise one of the three services; tapping one pairs
/// it for a role it supports. A ride then connects to the paired devices on its own.
struct DevicesSettingsScreen: View {
    @Environment(SensorHub.self) private var sensors
    @State private var pairing: SensorHub.Discovered?
    @State private var forgetting: PairedSensors.Role?

    var body: some View {
        List {
            Section {
                ForEach(PairedSensors.Role.allCases, id: \.self) { role in
                    pairedRow(role)
                }
            } header: {
                Text("Paired")
            } footer: {
                Text("Power and cadence come from the power meter; the trainer steps in when it is missing.")
            }
            Section {
                Button(scanTitle) {
                    if sensors.isScanning { sensors.stopScan() } else { sensors.startScan() }
                }
                .disabled(sensors.availability != .ready && sensors.availability != .unknown)
                .capyListRow()
                ForEach(sensors.discovered) { device in
                    Button {
                        pairing = device
                    } label: {
                        discoveredRow(device)
                    }
                    .buttonStyle(.plain)
                    .capyListRow()
                }
            } header: {
                HStack(spacing: CapyTheme.space8) {
                    Text("Nearby")
                    if sensors.isScanning { ProgressView().controlSize(.mini) }
                }
            } footer: {
                if let problem = availabilityText {
                    Text(problem)
                }
            }
            Section {
                Text(
                    """
                    Assioma pedals keep only one Bluetooth connection: close other apps that use them \
                    (ANT+ to a bike computer works alongside). A heart-rate strap must not be held \
                    exclusively by a watch.
                    """
                )
                .font(.capyCaption)
                .foregroundStyle(.secondary)
                .capyListRow()
            } header: {
                Text("Good to know")
            }
        }
        .capyListBackground()
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { sensors.stopScan() }
        .confirmationDialog(
            pairing?.name ?? "",
            isPresented: Binding(get: { pairing != nil }, set: { if !$0 { pairing = nil } }),
            titleVisibility: .visible,
            presenting: pairing
        ) { device in
            ForEach(PairedSensors.Role.allCases.filter { device.roles.contains($0) }, id: \.self) { role in
                Button(String(localized: "Pair as \(role.title)")) { sensors.pair(device, as: role) }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
        // An `.alert`, not a `confirmationDialog`: on iOS 26 a dialog with a single destructive
        // action renders as an anchored card without a visible Cancel row (see #344).
        .alert(
            String(localized: "Forget this device?"),
            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
            presenting: forgetting
        ) { role in
            Button(String(localized: "Forget"), role: .destructive) { sensors.forget(role) }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: { role in
            Text("Rides no longer connect to the \(role.title.lowercased()) until you pair one again.")
        }
    }

    private func pairedRow(_ role: PairedSensors.Role) -> some View {
        HStack(spacing: CapyTheme.space12) {
            CapyIconBadge(systemImage: role.systemImage)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(role.title)
                Text(sensors.paired[role]?.name ?? String(localized: "Not paired"))
                    .font(.capyCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if sensors.paired[role] != nil {
                Button(String(localized: "Forget")) { forgetting = role }
                    .buttonStyle(.borderless)
                    .foregroundStyle(CapyTheme.destructive)
            }
        }
        .capyListRow()
    }

    private func discoveredRow(_ device: SensorHub.Discovered) -> some View {
        HStack(spacing: CapyTheme.space12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: device.name)
                Text(PairedSensors.Role.allCases.filter { device.roles.contains($0) }.map(\.title)
                    .joined(separator: " · "))
                    .font(.capyCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let role = sensors.paired.role(of: device.id) {
                Text(role.title)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.accent)
            }
        }
        .contentShape(Rectangle())
    }

    private var scanTitle: String {
        sensors.isScanning ? String(localized: "Stop searching") : String(localized: "Search for devices")
    }

    private var availabilityText: String? {
        switch sensors.availability {
        case .ready, .unknown: nil
        case .poweredOff: String(localized: "Bluetooth is off. Turn it on in Control Center.")
        case .unauthorized: String(localized: "Capybara may not use Bluetooth. Allow it in Settings › Capybara.")
        case .unsupported: String(localized: "This device has no Bluetooth LE.")
        }
    }
}

#Preview {
    NavigationStack {
        DevicesSettingsScreen()
    }
    .environment(SensorHub(makeBackend: { SimulatedSensorBackend() }))
}
