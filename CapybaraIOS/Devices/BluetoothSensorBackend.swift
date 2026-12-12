import Foundation
import CoreBluetooth
import CapybaraTraining

/// CoreBluetooth behind `SensorBackend` (issue #449). Scans for the three standard services,
/// connects to paired peripherals by identifier and subscribes to their measurement
/// characteristics. A dropped connection is requested again right away: CoreBluetooth keeps a
/// pending connect open until the device is back in range, which is the automatic reconnect. A
/// failed connect waits a moment before the next try, and a paired device the system no longer
/// knows (after a Bluetooth reset) is looked for with a scan.
///
/// Issue #450: on a trainer it also subscribes to the Fitness Machine Control Point's
/// indications and writes the ERG commands there, with response. Review R-5/R-6: it also
/// subscribes to the trainer's Fitness Machine Status and reads its supported power range.
///
/// Review R-10: a device counts as connected only once its services and characteristics are
/// discovered (so the first command isn't dropped); a failed discovery, or services the device
/// changes, drop the connection, and the usual reconnect starts over.
///
/// Review R-8: the central has a restore identifier, so when iOS ends the app during a ride it
/// keeps the connections and relaunches the app in the background when a sensor speaks; the
/// launch picks the ride up (`SensorHub.resumeRideAtLaunch`) and creates this backend again, and
/// `willRestoreState` hands back the peripherals with their control points.
///
/// Issue #896: the scan for paired devices the phone doesn't know ends after
/// `MissingSensorSearch.timeout` and reports them not found; the hub recognises a device found
/// under a new identifier by its name (`PairedSensors.recognized`). Review L2: Bluetooth going
/// off drops every connection at once; L3: devices no longer wanted are let go; L5: a discovery
/// that never answers is started over; L6: a search also offers devices another app holds.
///
/// Issue #928: every connected device's Battery Service is discovered too, outside the rule
/// above: it never holds a device back from counting as connected, and an error in it never
/// drops one. Its level is read at once, notified where the device can, and read again on the
/// hub's request (`readBattery`). Devices read only for their battery (the second Assioma pedal,
/// a Di2) are not kept connected: `visitBattery` connects, reads the level and lets them go. The
/// search in Settings scans without a service filter, since a Di2 advertises none and only its
/// Shimano maker data tells it; the hub sorts what it finds. Shimano's own services are never
/// touched.
///
/// The central runs on the main queue, so every delegate callback arrives on the main actor.
final class BluetoothSensorBackend: NSObject, SensorBackend {
    var onEvent: ((SensorEvent) -> Void)?

    private lazy var central = CBCentralManager(
        delegate: self, queue: nil,
        options: [
            CBCentralManagerOptionShowPowerAlertKey: true,
            CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier
        ]
    )
    /// Review R-8: names this central for Bluetooth state restoration; never change it.
    private static let restoreIdentifier = "com.thomasbirkmaier.capybara-ios.ride-central"
    /// Peripherals in use or seen by a scan — CoreBluetooth drops one nobody holds.
    private var peripherals: [UUID: CBPeripheral] = [:]
    /// The peripherals a ride wants; reconnected after every drop.
    private var wanted: Set<UUID> = []
    private var wantsScan = false
    /// Wanted peripherals `retrievePeripherals` didn't know, looked for with a scan (#896).
    private var search = MissingSensorSearch()
    private var isSearchingWanted: Bool { search.isSearching }
    /// Each connected trainer's control point, once discovered.
    private var controlPoints: [UUID: CBCharacteristic] = [:]
    /// Connected peripherals whose services are still being discovered, with the services left.
    private var discovering: [UUID: Set<CBUUID>] = [:]
    /// Review L5: counts each peripheral's discoveries, so a late timeout leaves a newer one alone.
    private var discoveryRuns: [UUID: Int] = [:]
    /// Review L5: how long a connected device may take to show its services.
    private static let discoveryTimeout: Duration = .seconds(10)
    /// Issue #928: each connected device's Battery Level, once discovered.
    private var batteryLevels: [UUID: CBCharacteristic] = [:]
    /// Issue #928: battery-only devices being visited (connect, read, let go).
    private var visiting: Set<UUID> = []
    /// Issue #928: counts each device's visits, so a timeout ends only its own visit.
    private var visitRuns: [UUID: Int] = [:]
    /// Issue #928: how long a visit may take before it is given up.
    private static let visitTimeout: Duration = .seconds(15)
    private static let batteryService = CBUUID(string: BLEProfile.batteryService)
    private static let batteryLevel = CBUUID(string: BLEProfile.batteryLevel)

    private static let services = [
        BLEProfile.fitnessMachineService, BLEProfile.cyclingPowerService, BLEProfile.heartRateService
    ].map { CBUUID(string: $0) }
    private static let measurements = [
        BLEProfile.indoorBikeData, BLEProfile.cyclingPowerMeasurement, BLEProfile.heartRateMeasurement
    ].map { CBUUID(string: $0) }
    private static let controlPoint = CBUUID(string: BLEProfile.fitnessMachineControlPoint)
    private static let machineStatus = CBUUID(string: BLEProfile.fitnessMachineStatus)
    private static let powerRange = CBUUID(string: BLEProfile.supportedPowerRange)
    private static let resistanceRange = CBUUID(string: BLEProfile.supportedResistanceLevelRange)
    /// The trainer's ranges, read once on connecting (review R-6, Fable review B5).
    private static let ranges = [powerRange, resistanceRange]

    override init() {
        super.init()
        _ = central // creating the manager asks for Bluetooth access on first use
    }

    func startScan() {
        wantsScan = true
        guard central.state == .poweredOn else { return }
        // Issue #928: no service filter — a Di2 advertises none. Settings is in front, where an
        // unfiltered scan is allowed.
        central.scanForPeripherals(
            withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
        offerConnectedElsewhere()
    }

    /// Review L6: a device another app on this phone is connected to often stops advertising, so
    /// a scan never sees it; the system hands it out per service instead.
    private func offerConnectedElsewhere() {
        var roles: [UUID: Set<PairedSensors.Role>] = [:]
        var found: [UUID: CBPeripheral] = [:]
        for role in PairedSensors.Role.allCases {
            for peripheral in central.retrieveConnectedPeripherals(withServices: [CBUUID(string: role.serviceUUID)]) {
                roles[peripheral.identifier, default: []].insert(role)
                found[peripheral.identifier] = peripheral
            }
        }
        for (id, peripheral) in found {
            peripherals[id] = peripheral
            onEvent?(.discovered(SensorHub.Discovered(
                id: id, name: peripheral.name ?? String(localized: "Unnamed device"), roles: roles[id] ?? [],
                rssi: 0, isNamed: peripheral.name != nil
            )))
        }
    }

    func stopScan() {
        wantsScan = false
        if central.isScanning, !isSearchingWanted { central.stopScan() }
    }

    func connect(_ ids: [UUID]) {
        wanted = Set(ids)
        guard central.state == .poweredOn else { return }
        // Review L3: a device forgotten or replaced meanwhile (or one iOS restored that is no longer
        // paired) is let go instead of staying connected unused.
        for (id, peripheral) in peripherals where !wanted.contains(id) && !visiting.contains(id)
            && (peripheral.state == .connected || peripheral.state == .connecting) {
            central.cancelPeripheralConnection(peripheral)
        }
        let known = central.retrievePeripherals(withIdentifiers: ids)
        for peripheral in known {
            peripherals[peripheral.identifier] = peripheral
            peripheral.delegate = self
            // Issue #928: a device visited for its battery is wanted now: it becomes a ride device,
            // whose services are still to be discovered.
            let wasVisiting = visiting.remove(peripheral.identifier) != nil
            if peripheral.state == .connected, wasVisiting {
                startDiscovery(peripheral)
            } else if peripheral.state == .connected {
                // Still connected from a ride screen that just went away (its disconnect waits
                // for the trainer's reset) — no new connect will be reported, so say so here,
                // unless its discovery is still running and reports it when done.
                if discovering[peripheral.identifier] == nil { onEvent?(.connected(peripheral.identifier)) }
            } else {
                central.connect(peripheral)
            }
        }
        let unknown = wanted.subtracting(known.map(\.identifier))
        for id in unknown { onEvent?(.unknownToPhone(id)) }
        search.look(for: unknown, at: Self.now)
        if isSearchingWanted {
            central.scanForPeripherals(withServices: Self.services)
            scheduleSearchEnd()
        } else {
            endWantedSearch()
        }
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Issue #896: once the search's time is up, the devices it didn't find are reported.
    private func scheduleSearchEnd() {
        guard let endsAt = search.endsAt else { return }
        let wait = max(0, endsAt - Self.now)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self else { return }
            let notFound = self.search.expired(at: Self.now)
            guard !notFound.isEmpty else { return }
            for id in notFound where self.wanted.contains(id) { self.onEvent?(.notFound(id)) }
            self.endWantedSearch()
        }
    }

    func disconnectAll() {
        let ids = wanted
        wanted = []
        endWantedSearch()
        for id in ids {
            if let peripheral = peripherals[id] { central.cancelPeripheralConnection(peripheral) }
        }
    }

    func write(_ command: TrainerCommand, to id: UUID) {
        guard let peripheral = peripherals[id], peripheral.state == .connected,
              let characteristic = controlPoints[id] else { return }
        peripheral.writeValue(command.bytes, for: characteristic, type: .withResponse)
    }

    /// Issue #928: reads the battery of the connected devices among `ids` again.
    func readBattery(_ ids: [UUID]) {
        for id in ids {
            guard let peripheral = peripherals[id], peripheral.state == .connected,
                  let level = batteryLevels[id] else { continue }
            peripheral.readValue(for: level)
        }
    }

    /// Issue #928: connects to each battery-only device among `ids`, reads its level and lets it
    /// go; a device that doesn't answer within `visitTimeout` (a sleeping Di2) is let go silently.
    func visitBattery(_ ids: [UUID]) {
        guard central.state == .poweredOn else { return }
        let known = central.retrievePeripherals(withIdentifiers: ids.filter { !wanted.contains($0) })
        for peripheral in known where !visiting.contains(peripheral.identifier) {
            let id = peripheral.identifier
            peripherals[id] = peripheral
            peripheral.delegate = self
            visiting.insert(id)
            if peripheral.state == .connected {
                peripheral.discoverServices([Self.batteryService])
            } else {
                central.connect(peripheral)
            }
            // Only this visit's timeout ends it, not one left over from an earlier visit.
            let run = (visitRuns[id] ?? 0) &+ 1
            visitRuns[id] = run
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.visitTimeout)
                guard let self, self.visitRuns[id] == run, self.visiting.contains(id),
                      let stuck = self.peripherals[id] else { return }
                self.endVisit(stuck)
            }
        }
    }

    /// Lets a visited device go (unless a ride wants it meanwhile).
    fileprivate func endVisit(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier
        visiting.remove(id)
        batteryLevels[id] = nil
        guard !wanted.contains(id) else { return }
        central.cancelPeripheralConnection(peripheral)
    }

    private func endWantedSearch() {
        search.stop()
        guard central.state == .poweredOn else { return }
        if wantsScan {
            startScan()
        } else if central.isScanning {
            central.stopScan()
        }
    }

    private static func availability(_ state: CBManagerState) -> SensorHub.Availability {
        switch state {
        case .poweredOn: .ready
        case .poweredOff: .poweredOff
        case .unauthorized: .unauthorized
        case .unsupported: .unsupported
        case .resetting, .unknown: .unknown
        @unknown default: .unknown
        }
    }

    private static func roles(advertised: [CBUUID]) -> Set<PairedSensors.Role> {
        Set(PairedSensors.Role.allCases.filter { advertised.contains(CBUUID(string: $0.serviceUUID)) })
    }
}

extension BluetoothSensorBackend: @preconcurrency CBCentralManagerDelegate {
    /// Review R-8: iOS relaunched the app for a ride's connections. The peripherals come back
    /// with their discovered services; the control point is taken from them, and one whose
    /// discovery hadn't finished starts it again. `connect` reports them connected once the hub
    /// holds the ride.
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        for peripheral in restored {
            let id = peripheral.identifier
            peripherals[id] = peripheral
            peripheral.delegate = self
            let characteristics = (peripheral.services ?? []).flatMap { $0.characteristics ?? [] }
            if let controlPoint = characteristics.first(where: { $0.uuid == Self.controlPoint }) {
                controlPoints[id] = controlPoint
            }
            if let level = characteristics.first(where: { $0.uuid == Self.batteryLevel }) {
                batteryLevels[id] = level
            }
            // The hub dropped the trainer's ranges with the old process: read them again, and
            // the battery (issue #928).
            if peripheral.state == .connected {
                for range in characteristics where Self.ranges.contains(range.uuid) || range.uuid == Self.batteryLevel {
                    peripheral.readValue(for: range)
                }
            }
            if peripheral.state == .connected, characteristics.isEmpty {
                discovering[id] = []
                peripheral.discoverServices(Self.services + [Self.batteryService])
            }
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        onEvent?(.availability(Self.availability(central.state)))
        guard central.state == .poweredOn else {
            search.stop()
            visiting = []
            batteryLevels = [:]
            // Review L2: with Bluetooth off or resetting every connection is gone, but iOS
            // doesn't report each one; the hub and the trainer controller must hear it, so the
            // reconnect asks for control again at once.
            controlPoints = [:]
            discovering = [:]
            for id in wanted { onEvent?(.disconnected(id)) }
            return
        }
        if wantsScan { startScan() }
        if !wanted.isEmpty { connect(Array(wanted)) }
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        peripherals[peripheral.identifier] = peripheral
        if search.missing.contains(peripheral.identifier) {
            search.found(peripheral.identifier)
            peripheral.delegate = self
            central.connect(peripheral)
            if !isSearchingWanted { endWantedSearch() }
        }
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = peripheral.name ?? localName
        let roles = Self.roles(advertised: advertised)
        let isShimano = BLEAdvertisement.isShimano(advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)
        let offersBattery = advertised.contains(Self.batteryService)
        // Issue #928: the unfiltered scan sees every device nearby; only those Capybara can use
        // are handed on.
        guard !roles.isEmpty || isShimano || offersBattery else { return }
        onEvent?(.discovered(SensorHub.Discovered(
            id: peripheral.identifier, name: name ?? String(localized: "Unnamed device"),
            roles: roles, rssi: RSSI.intValue, isNamed: name != nil,
            isShimano: isShimano, offersBattery: offersBattery
        )))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        // Reported as connected once discovery is done (review R-10).
        let id = peripheral.identifier
        peripheral.delegate = self
        // Issue #928: a battery visit looks only at the battery.
        if visiting.contains(id) {
            peripheral.discoverServices([Self.batteryService])
            return
        }
        startDiscovery(peripheral)
    }

    /// Discovers a connected ride device's services; it is reported connected once that is done.
    fileprivate func startDiscovery(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier
        discovering[id] = []
        peripheral.discoverServices(Self.services + [Self.batteryService])
        // Review L5: a device that never answers the discovery is connected but useless; dropping
        // it lets the reconnect start over instead of showing "connecting" for ever.
        let run = (discoveryRuns[id] ?? 0) &+ 1
        discoveryRuns[id] = run
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.discoveryTimeout)
            guard let self, self.discoveryRuns[id] == run, self.discovering[id] != nil,
                  let stuck = self.peripherals[id] else { return }
            self.dropBroken(stuck)
        }
    }

    func centralManager(
        _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?
    ) {
        onEvent?(.disconnected(peripheral.identifier))
        // Back off so a device held by another app isn't hammered with connects.
        let id = peripheral.identifier
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, let retry = self.peripherals[id] else { return }
            self.reconnectIfWanted(retry)
        }
    }

    func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?
    ) {
        controlPoints[peripheral.identifier] = nil
        discovering[peripheral.identifier] = nil
        batteryLevels[peripheral.identifier] = nil
        visiting.remove(peripheral.identifier)
        onEvent?(.disconnected(peripheral.identifier))
        reconnectIfWanted(peripheral)
    }

    /// A connection whose discovery failed is no use: dropping it lets the reconnect start over.
    fileprivate func dropBroken(_ peripheral: CBPeripheral) {
        discovering[peripheral.identifier] = nil
        controlPoints[peripheral.identifier] = nil
        central.cancelPeripheralConnection(peripheral)
    }

    /// Discovery of `service` is done; once nothing is left the device is reported connected.
    fileprivate func finishedDiscovery(of service: CBUUID?, on peripheral: CBPeripheral) {
        let id = peripheral.identifier
        guard var left = discovering[id] else { return }
        if let service { left.remove(service) }
        guard left.isEmpty else {
            discovering[id] = left
            return
        }
        discovering[id] = nil
        onEvent?(.connected(id))
    }

    private func reconnectIfWanted(_ peripheral: CBPeripheral) {
        guard wanted.contains(peripheral.identifier), central.state == .poweredOn,
              peripheral.state == .disconnected else { return }
        central.connect(peripheral)
    }
}

extension BluetoothSensorBackend: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        if visiting.contains(peripheral.identifier) {
            guard error == nil,
                  let battery = peripheral.services?.first(where: { $0.uuid == Self.batteryService })
            else { return endVisit(peripheral) }
            peripheral.discoverCharacteristics([Self.batteryLevel], for: battery)
            return
        }
        guard error == nil else {
            dropBroken(peripheral)
            return
        }
        // Issue #928: the battery is looked at beside the ride's services, never waited for.
        if let battery = peripheral.services?.first(where: { $0.uuid == Self.batteryService }) {
            peripheral.discoverCharacteristics([Self.batteryLevel], for: battery)
        }
        let services = (peripheral.services ?? []).filter { Self.services.contains($0.uuid) }
        discovering[peripheral.identifier] = Set(services.map(\.uuid))
        for service in services {
            peripheral.discoverCharacteristics(
                Self.measurements + [Self.controlPoint, Self.machineStatus] + Self.ranges, for: service
            )
        }
        // A device without any of the ride's services is connected, but has nothing to say.
        if services.isEmpty { finishedDiscovery(of: nil, on: peripheral) }
    }

    func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?
    ) {
        if service.uuid == Self.batteryService {
            discoveredBattery(of: service, on: peripheral, failed: error != nil)
            return
        }
        guard error == nil else {
            dropBroken(peripheral)
            return
        }
        for characteristic in service.characteristics ?? [] {
            if Self.measurements.contains(characteristic.uuid) || characteristic.uuid == Self.machineStatus {
                peripheral.setNotifyValue(true, for: characteristic)
            } else if characteristic.uuid == Self.controlPoint {
                // Indications must be on before the trainer accepts a command, so the device
                // counts as connected only once they are (`didUpdateNotificationStateFor`).
                controlPoints[peripheral.identifier] = characteristic
                discovering[peripheral.identifier]?.insert(Self.controlPoint)
                peripheral.setNotifyValue(true, for: characteristic)
            } else if Self.ranges.contains(characteristic.uuid) {
                peripheral.readValue(for: characteristic)
            }
        }
        finishedDiscovery(of: service.uuid, on: peripheral)
    }

    /// The control point's indications are on (or failed to come on, then the controller's
    /// retries take over): the trainer is ready for commands.
    func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        guard characteristic.uuid == Self.controlPoint else { return }
        finishedDiscovery(of: Self.controlPoint, on: peripheral)
    }

    /// The device changed its services (a firmware switch, review R-10): start over cleanly.
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard invalidatedServices.contains(where: { Self.services.contains($0.uuid) }) else { return }
        dropBroken(peripheral)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?
    ) {
        defer {
            if characteristic.uuid == Self.batteryLevel, visiting.contains(peripheral.identifier) {
                endVisit(peripheral)
            }
        }
        guard error == nil, let data = characteristic.value,
              let event = Self.event(from: data, of: characteristic.uuid, on: peripheral.identifier)
        else { return }
        onEvent?(event)
    }

    /// Issue #928: the Battery Level is read once, and notified where the device can. A battery
    /// service that fails is left alone; the device keeps counting as connected.
    private func discoveredBattery(of service: CBService, on peripheral: CBPeripheral, failed: Bool) {
        let id = peripheral.identifier
        guard !failed, let level = service.characteristics?.first(where: { $0.uuid == Self.batteryLevel }) else {
            if visiting.contains(id) { endVisit(peripheral) }
            return
        }
        batteryLevels[id] = level
        peripheral.readValue(for: level)
        if !visiting.contains(id), level.properties.contains(.notify) {
            peripheral.setNotifyValue(true, for: level)
        }
    }

    /// The event a characteristic's new value stands for, nil when it can't be read.
    private static func event(from data: Data, of characteristic: CBUUID, on id: UUID) -> SensorEvent? {
        switch characteristic {
        case CBUUID(string: BLEProfile.heartRateMeasurement):
            HeartRateMeasurement.parse(data).map { .reading(id, .heartRate($0)) }
        case CBUUID(string: BLEProfile.cyclingPowerMeasurement):
            CyclingPowerMeasurement.parse(data).map { .reading(id, .power($0)) }
        case CBUUID(string: BLEProfile.indoorBikeData):
            IndoorBikeData.parse(data).map { .reading(id, .bike($0)) }
        case controlPoint:
            TrainerControlResponse.parse(data).map { .controlResponse(id, $0) }
        case machineStatus:
            FitnessMachineStatus.parse(data).map { .machineStatus(id, $0) }
        case powerRange:
            SupportedPowerRange.parse(data).map { .powerRange(id, $0) }
        case resistanceRange:
            ResistanceLevelRange.parse(data).map { .resistanceRange(id, $0) }
        case batteryLevel:
            BatteryLevel.parse(data).map { .battery(id, $0) }
        default:
            nil
        }
    }
}
