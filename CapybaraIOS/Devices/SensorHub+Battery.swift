import Foundation
import CapybaraTraining

/// Issue #928: the last battery read of every device, kept across launches in `UserDefaults`
/// (`BatteryLog`), and when each was last asked for. The values stay on this phone.
@Observable @MainActor final class DeviceBatteryStore {
    private(set) var log: BatteryLog
    @ObservationIgnored var schedule = BatteryReadSchedule()
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        log = BatteryLog.decode(defaults.string(forKey: BatteryLog.storageKey) ?? "")
    }

    func reading(for id: UUID) -> BatteryReading? {
        log.reading(for: id)
    }

    /// Stores a read; returns the alert to post once for a battery that fell critically low.
    func record(_ level: Int, for id: UUID, at date: Date) -> BatteryAlert? {
        var updated = log
        let alert = updated.record(level, for: id, at: date)
        log = updated
        defaults.set(log.encoded(), forKey: BatteryLog.storageKey)
        return alert
    }
}

/// Issue #928: the hub reads the batteries of the paired devices. A connected ride device
/// (pedals, strap) is read when it connects and every `BatteryReadSchedule.interval` after; the
/// second pedal and the shifting are only visited (connect, read, let go) at that pace while the
/// devices are held. Settings › Devices visits the paired devices that are due while no ride
/// holds them. The trainer runs on mains power and is never read.
extension SensorHub {
    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Every device whose battery the app reads.
    private var batteryDeviceIDs: Set<UUID> {
        let ride = paired.devices.filter { $0.key != .trainer }.map(\.value.id)
        return Set(ride + paired.batteryOnlyDevices.map(\.id))
    }

    /// Asks for the batteries that are due — from every tick, when the devices connect and when
    /// Bluetooth becomes ready. Waits for Bluetooth to be ready, so a call before it is (a cold
    /// launch straight into a ride) doesn't count as a read.
    func pollBatteries() {
        guard holds > 0, !isResting, availability == .ready else { return }
        let instant = Self.uptime
        var connected: [UUID] = []
        for (role, device) in paired.devices where role != .trainer && links[role] == .connected
            && batteries.schedule.isDue(device.id, at: instant) {
            connected.append(device.id)
        }
        let visits = paired.batteryOnlyDevices.map(\.id).filter { batteries.schedule.isDue($0, at: instant) }
        guard !connected.isEmpty || !visits.isEmpty else { return }
        for id in connected + visits { batteries.schedule.didRead(id, at: instant) }
        let backend = ensureBackend()
        if !connected.isEmpty { backend.readBattery(connected) }
        if !visits.isEmpty { backend.visitBattery(visits) }
    }

    /// Settings › Devices: visits the paired devices that are due, unless a ride holds them (then
    /// the ride's own reads keep them fresh). Waits for Bluetooth to be ready, so a first call
    /// before it is doesn't count as a read.
    func refreshBatteries() {
        guard holds == 0 else { return pollBatteries() }
        let backend = ensureBackend()
        guard availability == .ready else { return }
        let instant = Self.uptime
        let due = batteryDeviceIDs.filter { batteries.schedule.isDue($0, at: instant) }
        guard !due.isEmpty else { return }
        for id in due { batteries.schedule.didRead(id, at: instant) }
        backend.visitBattery(Array(due))
    }

    /// Reads one battery-only device at once (just paired in Settings).
    func visitBatteryNow(_ id: UUID) {
        batteries.schedule.didRead(id, at: Self.uptime)
        ensureBackend().visitBattery([id])
    }

    /// A battery level arrived: stored, and told once when it is critically low.
    func recordBattery(_ level: Int, from id: UUID) {
        guard batteryDeviceIDs.contains(id) else { return }
        batteries.schedule.didRead(id, at: Self.uptime)
        guard let alert = batteries.record(level, for: id, at: Date()) else { return }
        DeviceBatteryAlerts.post(alert, device: batteryName(of: id))
    }

    /// What the ring of `role`'s device shows; nil for the trainer and an unpaired role. The
    /// power meter shows both pedals once the second is paired.
    func battery(of role: PairedSensors.Role) -> DeviceBatteryDisplay? {
        guard role != .trainer, let device = paired[role] else { return nil }
        let partner = role == .powerMeter ? paired.pedalPartner.flatMap { batteries.reading(for: $0.id) } : nil
        return DeviceBatteryDisplay(
            main: batteries.reading(for: device.id), partner: partner, isConnected: links[role] == .connected
        )
    }

    /// The shifting's ring: it is never kept connected, so a read counts as current for two
    /// read intervals (a Di2 asleep on the trainer misses a visit now and then).
    var shiftingBattery: DeviceBatteryDisplay? {
        guard let shifting = paired.shifting else { return nil }
        let reading = batteries.reading(for: shifting.id)
        let isCurrent = reading.map { Date().timeIntervalSince($0.readAt) < 2 * BatteryReadSchedule.interval }
        return DeviceBatteryDisplay(main: reading, isConnected: isCurrent ?? false)
    }

    /// How a device is named in its battery notification.
    func batteryName(of id: UUID) -> String {
        if paired.shifting?.id == id { return String(localized: "Electronic shifting") }
        if paired.pedalPartner?.id == id { return String(localized: "Right pedal") }
        switch paired.role(of: id) {
        case .powerMeter?:
            return paired.pedalPartner == nil
                ? PairedSensors.Role.powerMeter.title : String(localized: "Left pedal")
        case let role?:
            return role.title
        case nil:
            return String(localized: "Device")
        }
    }
}
