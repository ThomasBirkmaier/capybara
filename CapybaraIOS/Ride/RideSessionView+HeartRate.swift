import SwiftUI
import CapybaraTraining

// The live ride's heart-rate control: the brake on watt segments (issue #852) and the hold on
// heart-rate segments (issue #936). Both run once a second from `RideSessionView.tick`, so they
// work while the ride screen is up (it keeps the display awake, #897).

// MARK: - Heart-rate brake (issue #852)

extension RideSessionView {
    private var brakeMemory: HeartRateBrake.Memory {
        ActiveRideState.heartRateBrake(in: rideStateRaw, forDayID: day.id)
    }

    /// Whether the brake works in segment `index` as the ride runs it now.
    func brakeWorks(in index: Int) -> Bool {
        let planned = day.rideSegmentsBeforeBrake
        guard planned.indices.contains(index) else { return false }
        return HeartRateBrake.applies(
            to: planned[index], mode: mode(planned, index: index), profile: zoneProfile, memory: brakeMemory
        )
    }

    /// The brake's cut in the running segment and whether it sits at its floor; nil while it
    /// hasn't cut anything there.
    func brakeBar(position: RideTimeline.Position) -> (cut: Int, atFloor: Bool)? {
        guard !position.isFinished, brakeWorks(in: position.index) else { return nil }
        let cut = HeartRateBrake.cut(in: day.rideFormChanges, segment: position.index)
        guard cut < 0 else { return nil }
        let planned = day.rideSegmentsBeforeBrake[position.index]
        return (cut, brakeMemory.floorNoticeShown && cut <= HeartRateBrake.floorWatts(of: planned))
    }

    /// Once a second: the brake takes a step when one is due, and the trainer follows at once.
    func checkHeartRateBrake(position: RideTimeline.Position) {
        guard !isReady, !isPaused, !position.isFinished else { return }
        let planned = day.rideSegmentsBeforeBrake
        guard planned.indices.contains(position.index) else { return }
        let recording = sensors.recording(for: day.id)
        let brakePosition = HeartRateBrake.Position(
            planned: planned[position.index], index: position.index, mode: mode(planned, index: position.index),
            intoSegment: Int(position.intoSegment), second: recording.count
        )
        let result = RideDayActions.checkBrake(
            at: brakePosition, reading: (recording, zoneProfile), on: day, memory: brakeMemory,
            context: modelContext
        )
        storeBrakeMemory(result.memory)
        if result.changed { followNewTargets() }
    }

    /// "Off": the segment running at the tap returns to its plan and the brake rests for the ride.
    func switchBrakeOff() {
        let position = currentPosition(at: Date())
        guard !position.isFinished else { return }
        let second = sensors.recording(for: day.id).count
        let result = RideDayActions.switchBrakeOff(
            in: position.index, at: second, on: day, memory: brakeMemory, context: modelContext
        )
        storeBrakeMemory(result.memory)
        if result.changed { followNewTargets() }
    }

    private func storeBrakeMemory(_ memory: HeartRateBrake.Memory) {
        guard brakeMemory != memory else { return }
        flow.updateRideState(dayID: day.id) { $0.heartRateBrake = memory }
    }

    /// The corridors and the trainer pick up the changed targets.
    func followNewTargets() {
        trackedSegment = nil
        sensors.updatePlan(day.effectiveRideSegments)
        sensors.steerNow()
    }
}

// MARK: - Heart-rate hold (issue #936)

extension RideSessionView {
    private var holdMemory: HeartRateHold.Memory {
        ActiveRideState.heartRateHold(in: rideStateRaw, forDayID: day.id)
    }

    /// The running segment as the hold sees it: planned without steps, ridden in today's mode.
    private func holdPosition(_ position: RideTimeline.Position, second: Int) -> HeartRateControl.Position? {
        let planned = day.rideSegmentsBeforeBrake
        guard !position.isFinished, planned.indices.contains(position.index),
              planned[position.index].holdsHeartRate
        else { return nil }
        return HeartRateControl.Position(
            planned: planned[position.index], index: position.index, mode: mode(planned, index: position.index),
            intoSegment: Int(position.intoSegment), second: second
        )
    }

    /// Whether the hold steers segment `index` now: marked, ERG, an FTP, not switched off.
    func holdSteers(_ index: Int) -> Bool {
        let planned = day.rideSegmentsBeforeBrake
        guard planned.indices.contains(index) else { return false }
        return HeartRateHold.applies(
            to: planned[index], mode: mode(planned, index: index), profile: zoneProfile, memory: holdMemory
        )
    }

    /// The hold's status line for the running segment; nil where it doesn't work.
    func holdStatus(position: RideTimeline.Position) -> HeartRateHold.Status? {
        let recording = sensors.recording(for: day.id)
        guard let hold = holdPosition(position, second: recording.count) else { return nil }
        return HeartRateHold.status(
            at: hold, samples: recording, profile: zoneProfile, changes: day.rideFormChanges, memory: holdMemory
        )
    }

    /// Once a second: the hold takes a step when one is due, and the trainer follows at once. A
    /// check after a gap of clock time (a pause, the background) lets it rest for a minute first.
    func checkHeartRateHold(position: RideTimeline.Position, at date: Date) {
        // Only while the trainer holds ERG: steps it doesn't follow would jump in when it does.
        guard !isReady, !isPaused, sensors.trainerStatus == .erg else {
            lastHoldCheck = nil
            return
        }
        let recording = sensors.recording(for: day.id)
        guard let hold = holdPosition(position, second: recording.count) else { return }
        let gap = lastHoldCheck.map { date.timeIntervalSince($0) }
        lastHoldCheck = date
        let result = RideDayActions.checkHold(
            at: hold, reading: .init(recording, zoneProfile, gap: gap), on: day, memory: holdMemory,
            context: modelContext
        )
        storeHoldMemory(result.memory)
        if result.changed { followNewTargets() }
    }

    /// "Off": the running segment keeps the watts it was held at, and the hold rests for the ride.
    func switchHoldOff() {
        storeHoldMemory(RideDayActions.switchHoldOff(memory: holdMemory))
    }

    private func storeHoldMemory(_ memory: HeartRateHold.Memory) {
        guard holdMemory != memory else { return }
        flow.updateRideState(dayID: day.id) { $0.heartRateHold = memory }
    }

    /// The power card's suffix while the hold steers `segment` (the running one at `index`, with
    /// its steps): the target the heart rate set; nil otherwise. The heart-rate card then "leads".
    func holdPowerSuffix(_ segment: RideSegment, index: Int) -> String? {
        guard holdSteers(index) else { return nil }
        return segment.ergTarget.map { String(localized: "♥ ERG \($0)") }
    }
}
