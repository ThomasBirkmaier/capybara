import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #928: the batteries of the ride's devices — reading them, the second Assioma pedal, the
/// Di2 as electronic shifting, the ring's bands and the one notification when a battery runs
/// critically low.
@Suite("DeviceBattery")
@MainActor
struct DeviceBatteryTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - SR-0c2b45: reading the batteries

    @Test("Battery level: one byte in percent, empty or above 100 is no reading")
    func sr_0c2b45_ak_m7yd_batteryLevel() {
        #expect(BatteryLevel.parse(Data([0x29])) == 41)
        #expect(BatteryLevel.parse(Data([0x00])) == 0)
        #expect(BatteryLevel.parse(Data([0x64])) == 100)
        #expect(BatteryLevel.parse(Data([0x19, 0xFF])) == 25)
        #expect(BatteryLevel.parse(Data([0x65])) == nil)
        #expect(BatteryLevel.parse(Data([0xFF])) == nil)
        #expect(BatteryLevel.parse(Data()) == nil)
    }

    @Test("Shimano's maker code marks electronic shifting, low byte first")
    func sr_0c2b45_ak_n8cj_shimanoMakerData() {
        // As the 105 Di2 advertised it in the probe: 4A 04 10 00.
        #expect(BLEAdvertisement.isShimano(Data([0x4A, 0x04, 0x10, 0x00])))
        #expect(BLEAdvertisement.isShimano(Data([0x4A, 0x04])))
        #expect(BLEAdvertisement.companyID(Data([0x6B, 0x00, 0x2F])) == 0x006B)
        // Polar's code, the bytes swapped, too short, none.
        #expect(!BLEAdvertisement.isShimano(Data([0x6B, 0x00, 0x2F, 0x1D])))
        #expect(!BLEAdvertisement.isShimano(Data([0x04, 0x4A])))
        #expect(!BLEAdvertisement.isShimano(Data([0x4A])))
        #expect(!BLEAdvertisement.isShimano(nil))
    }

    @Test("The second pedal: the one ASSIOMA…R with a battery, never a paired device")
    func sr_0c2b45_ak_yz39_pedalPartner() {
        var paired = PairedSensors()
        let left = PairedSensors.Device(id: UUID(), name: "ASSIOMA60726L")
        paired.pair(left, as: .powerMeter)
        let right = PedalPartnerCandidate(id: UUID(), name: "ASSIOMA08403R", offersBattery: true)
        let light = PedalPartnerCandidate(id: UUID(), name: "Flare RT", offersBattery: true)
        let silent = PedalPartnerCandidate(id: UUID(), name: "ASSIOMA11111R", offersBattery: false)
        let anotherLeft = PedalPartnerCandidate(id: UUID(), name: "ASSIOMA22222L", offersBattery: true)

        #expect(paired.pedalPartner(among: [light, right, silent, anotherLeft]) == right)
        #expect(paired.pedalPartner(among: [PedalPartnerCandidate(
            id: right.id, name: " assioma08403r ", offersBattery: true
        )])?.id == right.id)
        // None, or several to choose from.
        #expect(paired.pedalPartner(among: [light, silent]) == nil)
        let secondRight = PedalPartnerCandidate(id: UUID(), name: "ASSIOMA99999R", offersBattery: true)
        #expect(paired.pedalPartner(among: [right, secondRight]) == nil)
        #expect(paired.pedalPartnerCandidates(among: [right, secondRight, light]) == [right, secondRight])
        // A device paired for a role or as the shifting is never the second pedal.
        paired.pair(PairedSensors.Device(id: right.id, name: right.name), as: .heartRate)
        #expect(paired.pedalPartner(among: [right]) == nil)
        paired.forget(.heartRate)
        paired.pairShifting(PairedSensors.Device(id: right.id, name: right.name))
        #expect(paired.pedalPartner(among: [right]) == nil)
        // Pedals that aren't Assioma's left one have no second pedal to look for.
        var kickrOnly = PairedSensors()
        kickrOnly.pair(PairedSensors.Device(id: UUID(), name: "KICKR 1A2B"), as: .powerMeter)
        #expect(kickrOnly.pedalPartner(among: [right]) == nil)
    }

    @Test("Shifting and second pedal round-trip; an old pairing reads as before; another power meter drops the pedal")
    func sr_0c2b45_ak_fsbt_pairingStorage() throws {
        var paired = PairedSensors()
        let left = PairedSensors.Device(id: UUID(), name: "ASSIOMA60726L")
        let right = PairedSensors.Device(id: UUID(), name: "ASSIOMA08403R")
        let di2 = PairedSensors.Device(id: UUID(), name: "Di2 AF4")
        paired.pair(left, as: .powerMeter)
        paired.pairPedalPartner(right)
        paired.pairShifting(di2)
        #expect(PairedSensors.decode(paired.encoded()) == paired)
        #expect(Set(paired.batteryOnlyDevices.map(\.id)) == [right.id, di2.id])
        #expect(paired.rideDeviceIDs == [left.id])
        // The second pedal belongs to the power meter; the shifting counts as a device.
        #expect(paired.pairedCount == 2)

        // A pairing stored before #928 has neither key.
        let strap = UUID()
        let old = #"{"devices":{"heartRate":{"id":"\#(strap.uuidString)","name":"Polar H10"}}}"#
        let decoded = PairedSensors.decode(old)
        #expect(decoded[.heartRate]?.id == strap)
        #expect(decoded.shifting == nil)
        #expect(decoded.pedalPartner == nil)
        // An older build reads the new pairing: its keys are ignored.
        struct OldShape: Decodable { var devices: [PairedSensors.Role: PairedSensors.Device] }
        let older = try JSONDecoder().decode(OldShape.self, from: Data(paired.encoded().utf8))
        #expect(older.devices[.powerMeter] == left)
        // Only shifting paired still counts as something to connect.
        #expect(!PairedSensors(shifting: di2).isEmpty)

        // The same power meter again keeps its second pedal; another one or forgetting drops it.
        paired.pair(left, as: .powerMeter)
        #expect(paired.pedalPartner == right)
        paired.pair(PairedSensors.Device(id: UUID(), name: "ASSIOMA33333L"), as: .powerMeter)
        #expect(paired.pedalPartner == nil)
        paired.pairPedalPartner(right)
        paired.forget(.powerMeter)
        #expect(paired.pedalPartner == nil)
        #expect(paired.shifting == di2)
        // Without a power meter there is no second pedal.
        paired.pairPedalPartner(right)
        #expect(paired.pedalPartner == nil)
        // The shifting paired for a role leaves the shifting.
        paired.pair(di2, as: .heartRate)
        #expect(paired.shifting == nil)
    }

    @Test("A battery read on request is due at once, then 10 minutes after the last read")
    func sr_0c2b45_ak_h40j_readSchedule() {
        var schedule = BatteryReadSchedule()
        let pedal = UUID()
        #expect(schedule.isDue(pedal, at: 100))
        schedule.didRead(pedal, at: 100)
        #expect(!schedule.isDue(pedal, at: 101))
        #expect(!schedule.isDue(pedal, at: 699))
        #expect(schedule.isDue(pedal, at: 700))
        // Another device keeps its own time; a clock that went back is due.
        #expect(schedule.isDue(UUID(), at: 101))
        #expect(schedule.isDue(pedal, at: 50))
        schedule.reset()
        #expect(schedule.isDue(pedal, at: 101))
    }

    // MARK: - SR-dd6dbd: the ring

    @Test("Bands: 25 % and more fine, 10 to 24 % low, below 10 % critical")
    func sr_dd6dbd_ak_r3r4_bands() {
        #expect(BatteryBand.of(100) == .fine)
        #expect(BatteryBand.of(25) == .fine)
        #expect(BatteryBand.of(24) == .low)
        #expect(BatteryBand.of(10) == .low)
        #expect(BatteryBand.of(9) == .critical)
        #expect(BatteryBand.of(0) == .critical)
    }

    @Test("Two pedals: the weaker counts and is named left or right")
    func sr_dd6dbd_ak_h51f_weakerPedal() {
        let left = BatteryReading(level: 41, readAt: start)
        let right = BatteryReading(level: 8, readAt: start)
        let display = DeviceBatteryDisplay(main: left, partner: right, isConnected: true)
        #expect(display.cells.map(\.side) == [.left, .right])
        #expect(display.weakest == .init(level: 8, side: .right))
        #expect(display.band == .critical)
        let leftWeak = DeviceBatteryDisplay(
            main: BatteryReading(level: 12, readAt: start), partner: BatteryReading(level: 49, readAt: start),
            isConnected: true
        )
        #expect(leftWeak.shownPercent == .init(level: 12, side: .left))
        #expect(leftWeak.band == .low)
    }

    @Test("The percentage shows only below 25 %")
    func sr_dd6dbd_ak_d47z_percentageBelow25() {
        let full = DeviceBatteryDisplay(
            main: BatteryReading(level: 41, readAt: start), partner: BatteryReading(level: 25, readAt: start),
            isConnected: true
        )
        #expect(full.shownPercent == nil)
        let di2 = DeviceBatteryDisplay(main: BatteryReading(level: 22, readAt: start), isConnected: true)
        #expect(di2.shownPercent == .init(level: 22, side: nil))
        #expect(di2.band == .low)
        let unread = DeviceBatteryDisplay(main: nil, isConnected: true)
        #expect(unread.cells.isEmpty)
        #expect(unread.shownPercent == nil)
        #expect(unread.band == nil)
    }

    @Test("Not connected: the last level shows as old, with the time it was read")
    func sr_dd6dbd_ak_xyzn_staleLevel() {
        let earlier = start.addingTimeInterval(-720)
        let asleep = DeviceBatteryDisplay(main: BatteryReading(level: 22, readAt: earlier), isConnected: false)
        #expect(asleep.isStale)
        #expect(asleep.cells == [.init(level: 22, side: nil)])
        #expect(asleep.readAt == earlier)
        let connected = DeviceBatteryDisplay(main: BatteryReading(level: 22, readAt: earlier), isConnected: true)
        #expect(!connected.isStale)
        // Never read: nothing to show, nothing old.
        #expect(!DeviceBatteryDisplay(main: nil, isConnected: false).isStale)
        // Two pedals read at different times: the older read is the one named.
        let pedals = DeviceBatteryDisplay(
            main: BatteryReading(level: 40, readAt: start), partner: BatteryReading(level: 48, readAt: earlier),
            isConnected: false
        )
        #expect(pedals.readAt == earlier)
    }

    // MARK: - SR-690896: one notification when critical

    @Test("Falling below 10 % alerts once, naming the device and the level")
    func sr_690896_ak_dwq3_alertOnFall() {
        var log = BatteryLog()
        let di2 = UUID()
        #expect(log.record(30, for: di2, at: start) == nil)
        #expect(log.record(10, for: di2, at: start) == nil)
        #expect(log.record(9, for: di2, at: start) == BatteryAlert(deviceID: di2, level: 9))
        #expect(log.reading(for: di2) == BatteryReading(level: 9, readAt: start))
        #expect(BatteryLog.decode(log.encoded()) == log)
    }

    @Test("Once told, readings of 8, 11 and 9 % stay quiet")
    func sr_690896_ak_pr2m_noRepeat() {
        var log = BatteryLog()
        let strap = UUID()
        _ = log.record(30, for: strap, at: start)
        #expect(log.record(9, for: strap, at: start) != nil)
        #expect(log.record(8, for: strap, at: start) == nil)
        #expect(log.record(11, for: strap, at: start) == nil)
        #expect(log.record(25, for: strap, at: start) == nil)
        #expect(log.record(9, for: strap, at: start) == nil)
        // The log survives a restart of the app.
        var restored = BatteryLog.decode(log.encoded())
        #expect(restored.record(7, for: strap, at: start) == nil)
    }

    @Test("Above 25 % again re-arms the alert (a charged Di2, a recovered coin cell)")
    func sr_690896_ak_jrvx_rearm() {
        var log = BatteryLog()
        let pedal = UUID()
        _ = log.record(30, for: pedal, at: start)
        #expect(log.record(9, for: pedal, at: start) != nil)
        #expect(log.record(26, for: pedal, at: start) == nil)
        #expect(log.record(9, for: pedal, at: start) == BatteryAlert(deviceID: pedal, level: 9))
    }

    @Test("A first read below 10 %, 0 % included, alerts once")
    func sr_690896_ak_tdng_firstReadCritical() {
        var log = BatteryLog()
        let strap = UUID()
        let pedal = UUID()
        #expect(log.record(5, for: strap, at: start) == BatteryAlert(deviceID: strap, level: 5))
        #expect(log.record(0, for: pedal, at: start) == BatteryAlert(deviceID: pedal, level: 0))
        #expect(log.record(0, for: pedal, at: start) == nil)
        // Each device keeps its own state.
        #expect(log.record(4, for: UUID(), at: start) != nil)
        #expect(BatteryLog.decode("") == BatteryLog())
        #expect(BatteryLog.decode("{") == BatteryLog())
    }
}
