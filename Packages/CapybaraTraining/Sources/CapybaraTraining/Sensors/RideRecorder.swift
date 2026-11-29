import Foundation

/// Writes a ride's live values into its 1 Hz recording (issue #449), driven by the ride's
/// elapsed time rather than a timer: every call records each second not yet recorded up to
/// `elapsed`, so a late or skipped tick leaves no hole and a doubled tick no duplicate. Seconds
/// further back than `RideLiveReadings.staleAfter` become gaps — after the app was away, the
/// newest value says nothing about them. Issue #479 adds the trainer's speed (`speedKmh`), issue
/// #495 the pedals' left/right balance (`balanceLeft`).
///
/// Called on every device notification (which also arrive with the screen locked) and on the
/// ride screen's tick; paused time doesn't advance `elapsed`, so nothing is recorded then.
nonisolated public struct RideRecorder: Equatable, Sendable {
    public let dayID: UUID
    public private(set) var samples: RideSamples

    public init(dayID: UUID, resuming samples: RideSamples = RideSamples()) {
        self.dayID = dayID
        self.samples = samples
    }

    /// Records the seconds up to `Int(elapsed)`; `values` gives the current value per metric,
    /// `erg` whether the trainer holds a power target now (nil without a controlled trainer).
    public mutating func advance(
        to elapsed: TimeInterval, erg: Bool? = nil, speedKmh: Double? = nil, balanceLeft: Double? = nil,
        values: (TargetCorridor.Metric) -> RideLiveReadings.Value?
    ) {
        guard elapsed.isFinite, elapsed >= 0 else { return }
        let current = min(Int(elapsed.rounded(.down)), RideSamples.maxSeconds - 1)
        let start = samples.count
        guard current >= start else { return }
        let power = values(.power)
        let cadence = values(.cadence)
        let heartRate = values(.heartRate)
        let freshFrom = current - Int(RideLiveReadings.staleAfter)
        for second in start...current {
            let fresh = second >= freshFrom
            samples.record(
                second: second,
                power: fresh ? power : nil,
                cadence: fresh ? cadence : nil,
                heartRate: fresh ? heartRate : nil,
                erg: fresh ? erg : nil,
                speedKmh: fresh ? speedKmh : nil,
                balanceLeft: fresh ? balanceLeft : nil
            )
        }
    }
}
