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
///
/// Issue #1098: one search finds the ride's devices and a Garmin Edge alike. A tap on a row that
/// isn't paired searches for just that kind of device, and a device found for it pairs with one
/// more tap, without asking for its role.
struct DevicesSettingsScreen: View {
    @Environment(SensorHub.self) private var sensors
    @Environment(AppRouter.self) private var router
    @State private var pairing: SensorHub.Discovered?
    @State private var forgetting: PairedSensors.Role?
    @State private var forgettingShifting = false
    /// Issue #799: the bike computer, paired apart from the ride's sensors.
    @AppStorage(PairedBikeComputer.storageKey) private var bikeComputerJSON = ""
    @State private var edge = GarminEdgeBluetooth.shared
    @State private var forgettingBikeComputer = false
    /// Issue #1098: the row whose "Not paired" started the search; nil for the search of all kinds.
    @State private var searchTarget: SearchTarget?

    /// What a search looks for.
    enum SearchTarget: Hashable {
        case role(PairedSensors.Role)
        case shifting
        case bikeComputer

        var title: String {
            switch self {
            case .role(let role): role.title
            case .shifting: String(localized: "Electronic shifting")
            case .bikeComputer: String(localized: "Bike computer")
            }
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(PairedSensors.Role.allCases, id: \.self) { role in
                    pairedRow(role)
                }
                shiftingRow
                bikeComputerRow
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
                        "A heart-rate strap must not be held exclusively by a watch.",
                        """
                        A Garmin Edge hands over its rides also when Garmin Connect already has them. \
                        Garmin Connect may stay paired; the Edge is found while it is connected to it.
                        """
                    )
                }
            }
            nearbySection
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear(perform: stopSearch)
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

    // MARK: Search (issue #1098)

    private var isSearching: Bool { sensors.isScanning || edge.isSearching }

    /// One search for the ride's devices and the Edge, or for one kind only.
    private func startSearch(_ target: SearchTarget?) {
        searchTarget = target
        if target == .bikeComputer {
            sensors.stopScan()
        } else {
            sensors.startScan()
        }
        if target == nil || target == .bikeComputer {
            edge.startSearch()
        } else {
            edge.stopSearch()
        }
    }

    private func stopSearch() {
        sensors.stopScan()
        edge.stopSearch()
        searchTarget = nil
    }

    private var nearbySection: some View {
        Section {
            Button(isSearching ? String(localized: "Stop searching") : String(localized: "Search for devices")) {
                if isSearching { stopSearch() } else { startSearch(nil) }
            }
            .disabled(sensors.availability != .ready && sensors.availability != .unknown)
            .capyListRow()
            ForEach(sensors.discovered.filter(isOffered)) { device in
                Button {
                    tapped(device)
                } label: {
                    discoveredRow(device)
                }
                .buttonStyle(.capyPress)
                .capyListRow()
                .rowConfirmation(Text(verbatim: device.name), pending: $pairing, for: device) {
                    pairingActions(device)
                }
            }
            if searchTarget == nil || searchTarget == .bikeComputer {
                ForEach(edge.found) { found in
                    Button {
                        bikeComputerJSON = PairedBikeComputer(id: found.id, name: found.name).json
                        if searchTarget == .bikeComputer { stopSearch() } else { edge.stopSearch() }
                    } label: {
                        foundEdgeRow(found)
                    }
                    .buttonStyle(.capyPress)
                    .capyListRow()
                }
            }
        } header: {
            HStack(spacing: CapyTheme.space8) {
                if let searchTarget, isSearching {
                    Text("Nearby · \(searchTarget.title)")
                } else {
                    Text("Nearby")
                }
                if isSearching { ProgressView().controlSize(.mini) }
            }
        } footer: {
            searchFooter
        }
    }

    /// Why nothing can be found: Bluetooth off or not allowed (with "Open Settings"), or the
    /// Edge's search failing.
    @ViewBuilder
    private var searchFooter: some View {
        if let problem = sensors.availability.problem {
            VStack(alignment: .leading, spacing: 0) {
                Text(problem)
                if sensors.availability == .unauthorized { OpenSystemSettingsButton() }
            }
        } else if let problem = edge.searchProblem {
            VStack(alignment: .leading, spacing: 0) {
                Text(problem.errorDescription ?? "")
                if problem == .bluetoothNotAllowed { OpenSystemSettingsButton() }
            }
        }
    }

    /// A device found for the row that started the search pairs for it at once; otherwise the
    /// dialog at the row asks which role it takes. A device paired already (as the trainer, say)
    /// always asks, so one tap never takes it from its other role.
    private func tapped(_ device: SensorHub.Discovered) {
        guard pairedTitle(of: device.id) == nil else {
            pairing = device
            return
        }
        switch searchTarget {
        case .role(let role)? where device.roles.contains(role):
            sensors.pair(device, as: role)
            stopSearch()
        case .shifting? where device.isShimano:
            sensors.pairShifting(device)
            stopSearch()
        default:
            pairing = device
        }
    }

    @ViewBuilder
    private func pairingActions(_ device: SensorHub.Discovered) -> some View {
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

    /// "Not paired", or "Searching…" while the search started from this row runs. The row of a
    /// kind that isn't paired is a button that starts that search.
    private func pairingStatus(_ name: String?, target: SearchTarget) -> String {
        if let name { return name }
        return searchTarget == target && isSearching
            ? String(localized: "Searching…") : String(localized: "Not paired")
    }

    /// The row of a kind that isn't paired searches for it on a tap.
    @ViewBuilder
    private func searchable<Row: View>(
        _ isPaired: Bool, _ target: SearchTarget, @ViewBuilder row: () -> Row
    ) -> some View {
        let content = row()
        if isPaired {
            content
        } else {
            Button {
                startSearch(target)
            } label: {
                content.contentShape(Rectangle())
            }
            .buttonStyle(.capyPress)
            .accessibilityHint(Text("Searches for one nearby"))
        }
    }

    // MARK: Bike computer (issue #799)

    private var bikeComputer: PairedBikeComputer? { PairedBikeComputer.decode(bikeComputerJSON) }

    private var bikeComputerRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchable(bikeComputer != nil, .bikeComputer) {
                HStack(spacing: CapyTheme.space12) {
                    CapyIconBadge(systemImage: "bicycle")
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bike computer")
                        Text(pairingStatus(bikeComputer?.name, target: .bikeComputer))
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                    }
                    Spacer(minLength: 0)
                    if bikeComputer != nil {
                        Button(String(localized: "Forget")) { forgettingBikeComputer = true }
                            .buttonStyle(.capyPress)
                            .foregroundStyle(CapyTheme.destructive)
                    }
                }
            }
            // Issue #1098: the way to its rides, instead of a sentence naming it.
            if let bikeComputer {
                CapyGuideLink(
                    verbatim: String(localized: "Import rides from \(bikeComputer.name)"),
                    mark: router.isSettingsPresented ? .leaves : .chevron,
                    hint: "Opens Import activities in the Ride tab"
                ) {
                    router.openActivityImport()
                }
                .padding(.leading, CapyTheme.rowSymbol + CapyTheme.space12)
            }
        }
        .capyListRow()
    }

    private func foundEdgeRow(_ found: GarminEdgeBluetooth.Found) -> some View {
        HStack(spacing: CapyTheme.space12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: found.name)
                Text("Bike computer")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            Spacer(minLength: 0)
            // The kind stands under the name; the right side says only that it is the paired one.
            if bikeComputer?.id == found.id {
                Text("Paired")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.accentText)
            }
        }
        .contentShape(Rectangle())
    }

    private func pairedRow(_ role: PairedSensors.Role) -> some View {
        searchable(sensors.paired[role] != nil, .role(role)) {
            HStack(spacing: CapyTheme.space12) {
                CapyIconBadge(systemImage: role.systemImage)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(role.title)
                    Text(pairingStatus(sensors.paired[role]?.name, target: .role(role)))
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
                        .buttonStyle(.capyPress)
                        .foregroundStyle(CapyTheme.destructive)
                }
            }
        }
        .capyListRow()
    }

    /// Issue #928: the Di2, read for its battery only.
    private var shiftingRow: some View {
        searchable(sensors.paired.shifting != nil, .shifting) {
            HStack(spacing: CapyTheme.space12) {
                // Issue #956: a grey row symbol without a plaque, like `CapyIconBadge`.
                DeviceSymbol(kind: .shifting)
                    .foregroundStyle(CapyTheme.muted)
                    .frame(width: CapyTheme.rowSymbol, height: CapyTheme.rowSymbol)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Electronic shifting")
                    Text(pairingStatus(sensors.paired.shifting?.name, target: .shifting))
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                    batteryLine(sensors.shiftingBattery)
                }
                Spacer(minLength: 0)
                if sensors.paired.shifting != nil {
                    Button(String(localized: "Forget")) { forgettingShifting = true }
                        .buttonStyle(.capyPress)
                        .foregroundStyle(CapyTheme.destructive)
                }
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

    /// The search lists what can be paired: ride devices, a Shimano Di2 and the right pedal; a
    /// search from one row only what fits that row.
    private func isOffered(_ device: SensorHub.Discovered) -> Bool {
        switch searchTarget {
        case nil: !device.roles.isEmpty || device.isShimano || isPedalPartner(device)
        case .role(let role)?: device.roles.contains(role) || (role == .powerMeter && isPedalPartner(device))
        case .shifting?: device.isShimano
        case .bikeComputer?: false
        }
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
}

extension SensorHub.Availability {
    /// Why no device can connect, nil while Bluetooth can be used (also on the ride screens,
    /// review L1).
    var problem: String? {
        switch self {
        case .ready, .unknown: nil
        case .poweredOff: String(localized: "Bluetooth is off. Turn it on in Control Center.")
        // Issue #1098: `DeviceProblemLabel` and the Devices screen add "Open Settings" beside it.
        case .unauthorized: String(localized: "Capybara may not use Bluetooth.")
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
        // Issue #1098: no way to Devices in words; the Ride tab has its "Devices" link beside it.
        return String(localized: "Not found: \(names). If it's switched on, pair it again.")
    }
}

/// Why the paired devices can't connect (`SensorHub.deviceProblem`), on the Ride tab and the
/// ride screens; with "Open Settings" when iOS doesn't let Capybara use Bluetooth (issue #1098).
struct DeviceProblemLabel: View {
    @Environment(SensorHub.self) private var sensors

    var body: some View {
        if let problem = sensors.deviceProblem {
            VStack(alignment: .leading, spacing: 0) {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(3)
                if sensors.availability == .unauthorized {
                    OpenSystemSettingsButton()
                }
            }
        }
    }
}

#if DEBUG || targetEnvironment(simulator)
#Preview {
    NavigationStack {
        DevicesSettingsScreen()
    }
    .environment(SensorHub(makeBackend: { SimulatedSensorBackend() }))
    .environment(AppRouter())
}
#endif
