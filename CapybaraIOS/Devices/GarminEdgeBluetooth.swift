import CoreBluetooth
import CapybaraTraining
import Foundation

/// The Bluetooth side of the Garmin Edge (issue #799): finds Edges for pairing, also one that
/// Garmin Connect holds connected (SR-d75f4c), and connects to the paired one, handing the
/// import a ready `GarminEdgeLink`. Its own central, apart from the ride's sensors; created on
/// first use, so the Bluetooth prompt only comes with the first search or import. The central
/// runs on the main queue, so every delegate callback arrives on the main actor; with the app's
/// `bluetooth-central` background mode an import goes on while the athlete is in another app
/// (SR-fb2944).
@Observable final class GarminEdgeBluetooth: NSObject {
    static let shared = GarminEdgeBluetooth()

    struct Found: Identifiable, Equatable {
        let id: UUID
        let name: String
    }

    private(set) var found: [Found] = []
    private(set) var isSearching = false
    /// Why a search can't run: Bluetooth off or not allowed.
    private(set) var searchProblem: GarminEdgeError?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var link: GarminEdgeBLELink?
    @ObservationIgnored private var pending: PendingConnection?
    @ObservationIgnored private var wantsSearch = false

    private static let service = CBUUID(string: GarminBLE.multiLinkService)
    private static let receive = CBUUID(string: GarminBLE.receiveCharacteristic)
    private static let send = CBUUID(string: GarminBLE.sendCharacteristic)
    /// How long connecting may take before the Edge counts as out of reach.
    private static let connectTimeout: Duration = .seconds(15)

    private struct PendingConnection {
        let peripheral: CBPeripheral
        let continuation: CheckedContinuation<any GarminEdgeLink, any Error>
        var send: CBCharacteristic?
    }

    private var manager: CBCentralManager {
        if let central { return central }
        let created = CBCentralManager(delegate: self, queue: nil)
        central = created
        return created
    }

    // MARK: Search

    func startSearch() {
        found = []
        searchProblem = nil
        switch manager.state {
        case .poweredOff, .unauthorized, .unsupported:
            searchProblem = Self.problem(manager.state)
            return
        default:
            wantsSearch = true
            isSearching = true
            if manager.state == .poweredOn { scan() }
        }
    }

    private static func problem(_ state: CBManagerState) -> GarminEdgeError {
        switch state {
        case .poweredOff: .bluetoothOff
        case .unauthorized: .bluetoothNotAllowed
        default: .notReachable
        }
    }

    func stopSearch() {
        wantsSearch = false
        isSearching = false
        central?.stopScan()
    }

    private func scan() {
        for peripheral in manager.retrieveConnectedPeripherals(withServices: [Self.service]) {
            add(peripheral, connectedWithMultiLink: true, manufacturerData: nil, services: [])
        }
        manager.scanForPeripherals(withServices: nil)
    }

    private func add(
        _ peripheral: CBPeripheral, connectedWithMultiLink: Bool, manufacturerData: Data?, services: [String]
    ) {
        guard GarminEdgeRecognition.isEdge(
            manufacturerData: manufacturerData, advertisedServices: services,
            connectedWithMultiLink: connectedWithMultiLink
        ) else { return }
        peripherals[peripheral.identifier] = peripheral
        guard !found.contains(where: { $0.id == peripheral.identifier }) else { return }
        found.append(Found(id: peripheral.identifier, name: peripheral.name ?? String(localized: "Garmin Edge")))
    }

    // MARK: Connection

    /// Connects to the Edge `id` and opens its Multi-Link characteristics.
    func connect(_ id: UUID) async throws -> GarminEdgeLink {
        disconnect()
        try await poweredOn()
        let central = manager
        let known = central.retrieveConnectedPeripherals(withServices: [Self.service])
        guard let peripheral = known.first(where: { $0.identifier == id })
            ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
            throw GarminEdgeError.notReachable
        }
        peripherals[id] = peripheral
        peripheral.delegate = self
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: Self.connectTimeout)
            guard !Task.isCancelled else { return }
            self?.failPending(.notReachable)
        }
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending = PendingConnection(peripheral: peripheral, continuation: continuation)
            central.connect(peripheral)
        }
    }

    /// Ends the app's connection; Garmin Connect's own connection to the Edge stays.
    func disconnect() {
        if let peripheral = link?.peripheral { central?.cancelPeripheralConnection(peripheral) }
        link?.ended()
        link = nil
        failPending(.interrupted)
    }

    private func failPending(_ error: GarminEdgeError) {
        guard let pending else { return }
        self.pending = nil
        central?.cancelPeripheralConnection(pending.peripheral)
        pending.continuation.resume(throwing: error)
    }

    /// Waits up to two seconds for Bluetooth to report its state, then names why it can't be used.
    private func poweredOn() async throws {
        let central = manager
        for _ in 0..<20 where central.state == .unknown || central.state == .resetting {
            try? await Task.sleep(for: .milliseconds(100))
        }
        switch central.state {
        case .poweredOn: return
        case .poweredOff: throw GarminEdgeError.bluetoothOff
        case .unauthorized: throw GarminEdgeError.bluetoothNotAllowed
        default: throw GarminEdgeError.notReachable
        }
    }
}

extension GarminEdgeBluetooth: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn, wantsSearch { scan() }
        if central.state != .poweredOn, central.state != .unknown, central.state != .resetting {
            if wantsSearch { searchProblem = Self.problem(central.state) }
            wantsSearch = false
            isSearching = false
            failPending(central.state == .poweredOff ? .bluetoothOff : .notReachable)
            // Issue #1116 (review F2): with Bluetooth off iOS doesn't report each connection as
            // ended, so an import would wait out every slot of its search. The link ends here.
            if let ended = link {
                link = nil
                ended.ended()
            }
        }
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString)
        add(
            peripheral, connectedWithMultiLink: false,
            manufacturerData: advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, services: services
        )
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard pending?.peripheral === peripheral else { return }
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        guard pending?.peripheral === peripheral else { return }
        failPending(.notReachable)
    }

    func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?
    ) {
        if pending?.peripheral === peripheral { failPending(.notReachable) }
        if link?.peripheral === peripheral {
            link?.ended()
            link = nil
        }
    }
}

extension GarminEdgeBluetooth: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard pending?.peripheral === peripheral else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
            failPending(.unexpectedAnswer)
            return
        }
        peripheral.discoverCharacteristics([Self.receive, Self.send], for: service)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?
    ) {
        guard pending?.peripheral === peripheral else { return }
        let characteristics = service.characteristics ?? []
        guard let receive = characteristics.first(where: { $0.uuid == Self.receive }),
              let send = characteristics.first(where: { $0.uuid == Self.send }) else {
            failPending(.unexpectedAnswer)
            return
        }
        pending?.send = send
        peripheral.setNotifyValue(true, for: receive)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        guard let pending, pending.peripheral === peripheral, let send = pending.send else { return }
        guard error == nil, characteristic.isNotifying else {
            failPending(.unexpectedAnswer)
            return
        }
        self.pending = nil
        let ready = GarminEdgeBLELink(peripheral: peripheral, send: send)
        link = ready
        pending.continuation.resume(returning: ready)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?
    ) {
        guard characteristic.uuid == Self.receive, let value = characteristic.value,
              link?.peripheral === peripheral else { return }
        link?.onReceive?(value)
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard link?.peripheral === peripheral else { return }
        link?.flush()
    }
}

/// The Edge's Multi-Link characteristics on a live connection. Writes go out without response,
/// queued while CoreBluetooth can't take more.
final class GarminEdgeBLELink: GarminEdgeLink {
    let peripheral: CBPeripheral
    private let sendCharacteristic: CBCharacteristic
    private var queue: [Data] = []
    var onReceive: ((Data) -> Void)?
    var onDisconnect: (() -> Void)?

    init(peripheral: CBPeripheral, send: CBCharacteristic) {
        self.peripheral = peripheral
        sendCharacteristic = send
    }

    var maximumWriteLength: Int { peripheral.maximumWriteValueLength(for: .withoutResponse) }

    func write(_ data: Data) {
        queue.append(data)
        flush()
    }

    func flush() {
        while !queue.isEmpty, peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(queue.removeFirst(), for: sendCharacteristic, type: .withoutResponse)
        }
    }

    func ended() {
        queue = []
        onDisconnect?()
    }
}
