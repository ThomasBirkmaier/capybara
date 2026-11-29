import Foundation

/// The devices the rider paired in Settings › Devices (issue #449): at most one per role,
/// remembered by the peripheral identifier CoreBluetooth hands out, so a ride reconnects to them
/// without scanning. JSON in `@AppStorage(storageKey)`.
nonisolated public struct PairedSensors: Codable, Equatable, Sendable {
    public static let storageKey = "pairedSensors"

    /// What a device is paired as — which service Capybara reads from it.
    nonisolated public enum Role: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
        /// Fitness Machine Service: power, estimated cadence; ERG control in #450.
        case trainer
        /// Cycling Power Service: power and cadence from the pedals.
        case powerMeter
        /// Heart Rate Service.
        case heartRate

        /// The GATT service a device must advertise to be offered for this role.
        public var serviceUUID: String {
            switch self {
            case .trainer: BLEProfile.fitnessMachineService
            case .powerMeter: BLEProfile.cyclingPowerService
            case .heartRate: BLEProfile.heartRateService
            }
        }

        /// The live-value source a device in this role feeds.
        public var source: RideSensorSource {
            switch self {
            case .trainer: .trainer
            case .powerMeter: .pedals
            case .heartRate: .strap
            }
        }
    }

    nonisolated public struct Device: Codable, Equatable, Sendable {
        /// `CBPeripheral.identifier` — stable per phone, not across phones.
        public var id: UUID
        public var name: String

        public init(id: UUID, name: String) {
            self.id = id
            self.name = name
        }
    }

    public var devices: [Role: Device] = [:]

    public init(devices: [Role: Device] = [:]) {
        self.devices = devices
    }

    public subscript(role: Role) -> Device? {
        get { devices[role] }
        set { devices[role] = newValue }
    }

    public var isEmpty: Bool { devices.isEmpty }

    /// Pairs `device` as `role`. A device holds one role: pairing it again elsewhere moves it.
    public mutating func pair(_ device: Device, as role: Role) {
        devices = devices.filter { $0.value.id != device.id }
        devices[role] = device
    }

    public mutating func forget(_ role: Role) {
        devices[role] = nil
    }

    /// The role `id` is paired as, if any.
    public func role(of id: UUID) -> Role? {
        devices.first { $0.value.id == id }?.key
    }

    public static func decode(_ raw: String) -> PairedSensors {
        guard !raw.isEmpty, let paired = try? JSONDecoder().decode(PairedSensors.self, from: Data(raw.utf8))
        else { return PairedSensors() }
        return paired
    }

    public func encoded() -> String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
