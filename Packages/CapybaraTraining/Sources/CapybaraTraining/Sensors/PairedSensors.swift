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
    /// Issue #928: the electronic shifting (a Shimano Di2), read for its battery only. Kept apart
    /// from the ride's roles, so an older build reading this pairing simply ignores it.
    public var shifting: Device?
    /// Issue #928: the power meter's second pedal (the right Assioma), read for its battery only.
    public var pedalPartner: Device?

    public init(devices: [Role: Device] = [:], shifting: Device? = nil, pedalPartner: Device? = nil) {
        self.devices = devices
        self.shifting = shifting
        self.pedalPartner = pedalPartner
    }

    public subscript(role: Role) -> Device? {
        get { devices[role] }
        set { devices[role] = newValue }
    }

    public var isEmpty: Bool { devices.isEmpty && shifting == nil }

    /// How many devices the athlete paired: the roles and the shifting. The second pedal belongs
    /// to the power meter and isn't counted on its own.
    public var pairedCount: Int { devices.count + (shifting == nil ? 0 : 1) }

    /// Pairs `device` as `role`. A device holds one role: pairing it again elsewhere moves it.
    /// Another power meter drops the second pedal of the one before.
    public mutating func pair(_ device: Device, as role: Role) {
        // Checked before the device leaves its old role, or the same power meter again would
        // look like another one.
        let isOtherPowerMeter = role == .powerMeter && devices[.powerMeter]?.id != device.id
        devices = devices.filter { $0.value.id != device.id }
        if shifting?.id == device.id { shifting = nil }
        if pedalPartner?.id == device.id || isOtherPowerMeter { pedalPartner = nil }
        devices[role] = device
    }

    public mutating func forget(_ role: Role) {
        devices[role] = nil
        if role == .powerMeter { pedalPartner = nil }
    }

    /// Pairs `device` as the electronic shifting; it leaves any role it held.
    public mutating func pairShifting(_ device: Device) {
        devices = devices.filter { $0.value.id != device.id }
        if pedalPartner?.id == device.id { pedalPartner = nil }
        shifting = device
    }

    public mutating func forgetShifting() {
        shifting = nil
    }

    /// Pairs `device` as the power meter's second pedal; without a power meter nothing happens.
    public mutating func pairPedalPartner(_ device: Device) {
        guard devices[.powerMeter] != nil, role(of: device.id) == nil, shifting?.id != device.id else { return }
        pedalPartner = device
    }

    /// Every device a ride connects to for its values (the roles).
    public var rideDeviceIDs: [UUID] { devices.values.map(\.id) }

    /// The devices read only for their battery: the second pedal and the shifting.
    public var batteryOnlyDevices: [Device] { [pedalPartner, shifting].compactMap { $0 } }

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
