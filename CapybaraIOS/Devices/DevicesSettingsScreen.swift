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
///
/// Issue #928: each paired device shows its last battery level. A Shimano Di2 pairs as the
/// electronic shifting, read for its battery only; the right Assioma pedal pairs on its own when
/// the search finds exactly one, otherwise it is offered as the right pedal.
struct DevicesSettingsScreen: View {
    @Environment(SensorHub.self) private var sensors
    @State private var pairing: SensorHub.Discovered?
    @State private var forgetting: PairedSensors.Role?
    @State private var forgettingShifting = false
    /// Issue #799: the bike computer, paired apart from the ride's sensors.
    @AppStorage(PairedBikeComputer.storageKey) private var bikeComputerJSON = ""
    @State private var edge = GarminEdgeBluetooth.shared
    @State private var forgettingBikeComputer = false

    var body: some View {
        List {
            Section {
                ForEach(PairedSensors.Role.allCases, id: \.self) { role in
                    pairedRow(role)
                }
                shiftingRow
            } header: {
                // M3: what used to stand under the list and in "Good to know", behind the ⓘ (#1009).
                HStack(spacing: 0) {
                    Text("Paired")
                    CapyInfoButton(
                        "Good to know",
                        lines: "Power and cadence come from the power meter; the trainer steps in when it is missing.",
                        """
                        Assioma pedals keep only one Bluetooth connection: close other apps that use them \
                        (ANT+ to a bike computer works alongside).
                        """,
                        "A heart-rate strap must not be held exclusively by a watch."
                    )
                }
            }
            Section {
                Button(scanTitle) {
                    if sensors.isScanning { sensors.stopScan() } else { sensors.startScan() }
                }
                .disabled(sensors.availability != .ready && sensors.availability != .unknown)
                .capyListRow()
                ForEach(sensors.discovered.filter(isOffered)) { device in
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
            bikeComputerSection
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            sensors.stopScan()
            edge.stopSearch()
        }
        .task { sensors.refreshBatteries() }
        .onChange(of: sensors.availability) { sensors.refreshBatteries() }
        .alert(
            String(localized: "Forget this bike computer?"),
            isPresented: $forgettingBikeComputer
        ) {
            Button(String(localized: "Forget"), role: .destructive) {
                bikeComputerJSON = ""
                GarminEdgeBluetooth.shared.disconnect()
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text("Capybara no longer loads rides from it until you pair it again.")
        }
        .confirmationDialog(
            pairing?.name ?? "",
            isPresented: Binding(get: { pairing != nil }, set: { if !$0 { pairing = nil } }),
            titleVisibility: .visible,
            presenting: pairing
        ) { device in
            ForEach(PairedSensors.Role.allCases.filter { device.roles.contains($0) }, id: \.self) { role in
                Button(String(localized: "Pair as \(role.title)")) { sensors.pair(device, as: role) }
            }
            if device.isShimano {
                Button(String(localized: "Pair as electronic shifting")) { sensors.pairShifting(device) }
            }
            if isPedalPartner(device) {
                Button(String(localized: "Pair as right pedal")) { sensors.pairPedalPartner(device) }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
        .alert(
            String(localized: "Forget the electronic shifting?"),
            isPresented: $forgettingShifting
        ) {
            Button(String(localized: "Forget"), role: .destructive) { sensors.forgetShifting() }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text("Capybara no longer reads its battery until you pair it again.")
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

    // MARK: Bike computer (issue #799)

    private var bikeComputer: PairedBikeComputer? { PairedBikeComputer.decode(bikeComputerJSON) }

    private var bikeComputerSection: some View {
        Section {
            HStack(spacing: CapyTheme.space12) {
                CapyIconBadge(systemImage: "bicycle")
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bike computer")
                    Text(bikeComputer?.name ?? String(localized: "Not paired"))
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
                Spacer(minLength: 0)
                if bikeComputer != nil {
                    Button(String(localized: "Forget")) { forgettingBikeComputer = true }
                        .buttonStyle(.borderless)
                        .foregroundStyle(CapyTheme.destructive)
                }
            }
            .capyListRow()
            Button(searchEdgeTitle) {
                if edge.isSearching { edge.stopSearch() } else { edge.startSearch() }
            }
            .capyListRow()
            ForEach(edge.found) { found in
                Button {
                    bikeComputerJSON = PairedBikeComputer(id: found.id, name: found.name).json
                    edge.stopSearch()
                } label: {
                    HStack {
                        Text(verbatim: found.name)
                        Spacer(minLength: 0)
                        if bikeComputer?.id == found.id {
                            Text("Bike computer")
                                .font(.capyCaption)
                                .foregroundStyle(CapyTheme.accentText)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .capyListRow()
            }
        } header: {
            HStack(spacing: CapyTheme.space8) {
                Text("Bike computer")
                if edge.isSearching { ProgressView().controlSize(.mini) }
            }
        } footer: {
            if let problem = edge.searchProblem {
                Text(problem.errorDescription ?? "")
            } else {
                edgeFooter
            }
        }
    }

    private var edgeFooter: some View {
        Text(
            """
            A Garmin Edge hands its rides to Capybara under Ride › All rides › Import activities, \
            also the ones Garmin Connect already has. Garmin Connect may stay paired; the Edge is \
            found while it is connected to it.
            """
        )
    }

    private var searchEdgeTitle: String {
        edge.isSearching ? String(localized: "Stop searching") : String(localized: "Search for a Garmin Edge")
    }

    private func pairedRow(_ role: PairedSensors.Role) -> some View {
        HStack(spacing: CapyTheme.space12) {
            CapyIconBadge(systemImage: role.systemImage)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(role.title)
                Text(sensors.paired[role]?.name ?? String(localized: "Not paired"))
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                if role == .powerMeter, let partner = sensors.paired.pedalPartner {
                    Text("Right pedal: \(partner.name)")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
                batteryLine(sensors.battery(of: role))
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

    /// Issue #928: the Di2, read for its battery only.
    private var shiftingRow: some View {
        HStack(spacing: CapyTheme.space12) {
            // Issue #956: a grey row symbol without a plaque, like `CapyIconBadge`.
            DeviceSymbol(kind: .shifting)
                .foregroundStyle(CapyTheme.muted)
                .frame(width: CapyTheme.rowSymbol, height: CapyTheme.rowSymbol)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Electronic shifting")
                Text(sensors.paired.shifting?.name ?? String(localized: "Not paired"))
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                batteryLine(sensors.shiftingBattery)
            }
            Spacer(minLength: 0)
            if sensors.paired.shifting != nil {
                Button(String(localized: "Forget")) { forgettingShifting = true }
                    .buttonStyle(.borderless)
                    .foregroundStyle(CapyTheme.destructive)
            }
        }
        .capyListRow()
    }

    /// The last levels and when they were read; nothing before the first read.
    @ViewBuilder
    private func batteryLine(_ display: DeviceBatteryDisplay?) -> some View {
        if let display, let readAt = display.readAt {
            let levels = display.cells.map { cell in
                switch cell.side {
                case .left?: String(localized: "L \(cell.level) %")
                case .right?: String(localized: "R \(cell.level) %")
                case nil: String(localized: "\(cell.level) %")
                }
            }.joined(separator: " · ")
            let when = readAt.formatted(.relative(presentation: .named))
            Text("Battery \(levels), read \(when)")
                .font(.capyCaption)
                .foregroundStyle(display.band.map(DeviceBatteryChip.textColor) ?? CapyTheme.muted)
        }
    }

    /// The search lists what can be paired: ride devices, a Shimano Di2 and the right pedal.
    private func isOffered(_ device: SensorHub.Discovered) -> Bool {
        !device.roles.isEmpty || device.isShimano || isPedalPartner(device)
    }

    private func isPedalPartner(_ device: SensorHub.Discovered) -> Bool {
        let candidate = PedalPartnerCandidate(id: device.id, name: device.name, offersBattery: device.offersBattery)
        return !sensors.paired.pedalPartnerCandidates(among: [candidate]).isEmpty
    }

    private func discoveredRow(_ device: SensorHub.Discovered) -> some View {
        HStack(spacing: CapyTheme.space12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: device.name)
                Text(offeredKinds(device))
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            Spacer(minLength: 0)
            if let paired = pairedTitle(of: device.id) {
                Text(paired)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.accentText)
            }
        }
        .contentShape(Rectangle())
    }

    private func offeredKinds(_ device: SensorHub.Discovered) -> String {
        var kinds = PairedSensors.Role.allCases.filter { device.roles.contains($0) }.map(\.title)
        if device.isShimano { kinds.append(String(localized: "Electronic shifting")) }
        if device.roles.isEmpty, isPedalPartner(device) { kinds.append(String(localized: "Right pedal")) }
        return kinds.joined(separator: " · ")
    }

    private func pairedTitle(of id: UUID) -> String? {
        if let role = sensors.paired.role(of: id) { return role.title }
        if sensors.paired.shifting?.id == id { return String(localized: "Electronic shifting") }
        if sensors.paired.pedalPartner?.id == id { return String(localized: "Right pedal") }
        return nil
    }

    private var scanTitle: String {
        sensors.isScanning ? String(localized: "Stop searching") : String(localized: "Search for devices")
    }

    private var availabilityText: String? { sensors.availability.problem }
}

extension SensorHub.Availability {
    /// Why no device can connect, nil while Bluetooth can be used (also on the ride screens,
    /// review L1).
    var problem: String? {
        switch self {
        case .ready, .unknown: nil
        case .poweredOff: String(localized: "Bluetooth is off. Turn it on in Control Center.")
        case .unauthorized: String(localized: "Capybara may not use Bluetooth. Allow it in Settings › Capybara.")
        case .unsupported: String(localized: "This device has no Bluetooth LE.")
        }
    }
}

extension SensorHub {
    /// What keeps the paired devices from connecting, for the ride screens and the Ride tab:
    /// Bluetooth off or not allowed (review L1), or devices a scan didn't find (issue #896).
    var deviceProblem: String? {
        guard !paired.isEmpty else { return nil }
        if let problem = availability.problem { return problem }
        let missing = PairedSensors.Role.allCases.filter { links[$0] == .notFound }
        guard !missing.isEmpty else { return nil }
        let names = missing.map(\.title).joined(separator: ", ")
        return String(localized: "Not found: \(names). If it's switched on, pair it again in Settings › Devices.")
    }
}

#if DEBUG || targetEnvironment(simulator)
#Preview {
    NavigationStack {
        DevicesSettingsScreen()
    }
    .environment(SensorHub(makeBackend: { SimulatedSensorBackend() }))
}
#endif
