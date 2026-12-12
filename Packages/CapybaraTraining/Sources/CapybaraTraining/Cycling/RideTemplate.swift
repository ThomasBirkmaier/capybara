import Foundation

/// A ride from the interval library (issue #463): named segments whose power targets are
/// relative to one value of the `PowerProfile`. Resolved to watts only when a ride starts, so a
/// profile change or the day's form always applies.
///
/// Built-in templates live in code (`RideLibrary`); the athlete's own ones are JSON on
/// `AthleteProfile.customRideTemplatesData`. Every field beyond the basics is optional so later
/// additions decode against older blobs.
nonisolated public struct RideTemplate: Codable, Equatable, Identifiable, Sendable {

    nonisolated public enum Category: String, Codable, CaseIterable, Sendable {
        case endurance
        case sweetSpot
        case threshold
        case vo2max
        case anaerobic
        case sprint
        case test
        /// Saved by the athlete from a ridden or planned day.
        case custom
    }

    /// One segment with relative targets.
    nonisolated public struct Segment: Codable, Equatable, Sendable {
        public var name: String
        public var seconds: Int
        public var mode: RideSegment.Mode
        public var power: RelativePowerTarget?
        /// Absolute cadence range in rpm; cadence doesn't depend on the profile.
        public var cadence: TargetCorridor.Range?
        /// Heart rate in % of `heartRateReference`.
        public var heartRatePercent: TargetCorridor.Range?
        /// What `heartRatePercent` is relative to (issue #631); nil = the maximum heart rate, as
        /// in every template from before.
        public var heartRateReference: PowerProfile.HeartRateReference?
        public var note: String?
        /// Issue #936: the trainer holds the heart rate in `heartRatePercent` of the LTHR instead
        /// of the watts; `power` is the start target. nil (or false in a plan) for every other segment.
        public var heartRateHold: Bool?

        public init(
            _ name: String, seconds: Int, mode: RideSegment.Mode = .erg, power: RelativePowerTarget? = nil,
            cadence: TargetCorridor.Range? = nil, heartRatePercent: TargetCorridor.Range? = nil,
            heartRateReference: PowerProfile.HeartRateReference? = nil, note: String? = nil,
            heartRateHold: Bool? = nil
        ) {
            self.name = name
            self.seconds = seconds
            self.mode = mode
            self.power = power
            self.cadence = cadence
            self.heartRatePercent = heartRatePercent
            self.heartRateReference = heartRateReference
            self.note = note
            self.heartRateHold = heartRateHold == true ? true : nil
        }
    }

    /// Stable id Claude and the plan refer to ("threshold-3x8"); custom ones start "custom-".
    public var id: String
    public var name: String
    public var category: Category
    public var segments: [Segment]
    public var note: String?
    /// Issue #856: the id of the template this one is a variant of (a built-in one, an own one
    /// or one from the same plan); nil for a template of its own. A variant shares the history of
    /// its base's lineage as long as its segments keep the same durations (`RideHistory`). Once
    /// set on an own template it never changes, so the lineage stays stable.
    public var basedOn: String?

    public init(
        id: String, name: String, category: Category, segments: [Segment], note: String? = nil,
        basedOn: String? = nil
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.segments = segments
        self.note = note
        self.basedOn = basedOn
    }

    // A field added here also goes into `init(from:)`, or saving any template drops it from the
    // stored library (the synthesized encoder writes it, this decoder would not read it back).
    private enum CodingKeys: String, CodingKey {
        case id, name, category, segments, note, basedOn
    }

    /// Tolerant decoding: a missing or unknown `category` (a newer app's, or one Claude made up)
    /// becomes `.custom` instead of failing the whole plan or library.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        let categoryRaw = try container.decodeIfPresent(String.self, forKey: .category)
        category = categoryRaw.flatMap(Category.init(rawValue:)) ?? .custom
        segments = try container.decodeIfPresent([Segment].self, forKey: .segments) ?? []
        note = try container.decodeIfPresent(String.self, forKey: .note)
        let base = try container.decodeIfPresent(String.self, forKey: .basedOn)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        basedOn = base?.isEmpty == false ? base : nil
    }

    /// Issue #856: the durations of the segments in order, what makes two versions of a template
    /// the same unit (`RideHistory`).
    public var segmentSeconds: [Int] { segments.map(\.seconds) }

    public var totalSeconds: Int { segments.reduce(0) { $0.saturatingAdd(max(0, $1.seconds)) } }

    /// The reference value the hard work is written against ("FTP", "MAP") — the "Bezug" in
    /// the list: the reference with the most seconds among the work segments (anything but easy
    /// riding below 80 % FTP). Nil for a template without power targets.
    public var mainReference: PowerProfile.Reference? {
        var seconds: [PowerProfile.Reference: Int] = [:]
        for segment in segments {
            guard let power = segment.power else { continue }
            if power.reference == .threshold, power.upperPercent < 80 { continue }
            seconds[power.reference, default: 0] += segment.seconds
        }
        // Ties go to the shorter reference, so the pick never depends on dictionary order.
        let best = seconds.max { lhs, rhs in
            (lhs.value, -lhs.key.referenceSeconds) < (rhs.value, -rhs.key.referenceSeconds)
        }
        if let best { return best.key }
        return segments.contains { $0.power != nil } ? .threshold : nil
    }

    // MARK: - Resolution

    /// The result of resolving a template: absolute segments plus the indices of segments whose
    /// reference value is missing from the profile (they ride free without a power target).
    nonisolated public struct Resolution: Equatable, Sendable {
        public var segments: [RideSegment]
        public var unresolved: [Int]
        /// Issue #936: segments marked to hold the heart rate that got no heart-rate target (no
        /// LTHR in the profile); they ride their start target.
        public var unheld: [Int] = []
    }

    /// Absolute segments for a ride: profile × (1 + planPercent) × the day's form, rounded to
    /// 5 W (#462). `planPercent` is the block's or plan's own adjustment (#465); heart rate comes
    /// from the maximum heart rate or the LTHR, as the segment says (without that value it rides
    /// without a heart-rate target), cadence as written.
    public func resolve(
        profile: PowerProfile?, scaling: DailyScaling = DailyScaling(), planPercent: Int = 0
    ) -> Resolution {
        var unresolved: [Int] = []
        // The plan's percentage multiplies on top, like a second "all values".
        let planFactor = 1 + Double(planPercent) / 100
        let resolved = segments.enumerated().map { index, segment -> RideSegment in
            var power: TargetCorridor.Range?
            if let target = segment.power {
                if let base = profile?.scaledWatts(for: target.reference, scaling: scaling) {
                    let watts = base * planFactor
                    power = TargetCorridor.Range(
                        Double(PowerProfile.roundedToFive(watts * target.lowerPercent / 100)),
                        Double(PowerProfile.roundedToFive(watts * target.upperPercent / 100))
                    )
                } else {
                    unresolved.append(index)
                }
            }
            var heartRate = segment.heartRatePercent.flatMap {
                profile?.resolveHeartRate(
                    lowerPercent: $0.lower, upperPercent: $0.upper,
                    of: segment.heartRateReference ?? .maxHeartRate
                )
            }
            // Issue #936: a hold segment (only against the LTHR, and with watts to start from)
            // gets a band of at least 8 bpm and a start target on the 5-W grid the hold steps on.
            let holds = segment.heartRateHold == true && segment.heartRateReference == .thresholdHeartRate
                && power != nil
            var ergWatts: Int?
            if holds {
                heartRate = heartRate.map(HeartRateHold.widenedBand)
                ergWatts = power.map { PowerProfile.roundedToFive($0.midpoint) }
            }
            // Every segment rides as planned (ERG by default, also short ones — Thomas' call);
            // only a segment without resolvable watts has nothing for ERG to hold.
            return RideSegment(
                name: segment.name,
                seconds: segment.seconds,
                mode: segment.mode == .erg && power != nil ? .erg : .free,
                power: power,
                ergWatts: ergWatts,
                cadence: segment.cadence,
                heartRate: heartRate,
                note: segment.note,
                heartRateHold: holds ? true : nil
            )
        }
        let unheld = segments.indices.filter { segments[$0].heartRateHold == true && !resolved[$0].holdsHeartRate }
        return Resolution(segments: resolved, unresolved: unresolved, unheld: unheld)
    }

    // MARK: - Structure strip

    /// One bar of the structure strip (issue #463): width ∝ duration, height ∝ intensity,
    /// colour = power zone. Needs no profile.
    nonisolated public struct StripBar: Equatable, Sendable {
        /// Share of the strip's width, 0–1; all bars sum to 1.
        public var width: Double
        /// Share of the strip's height, 0–1.
        public var height: Double
        /// Power zone 1–6.
        public var zone: Int
    }

    /// Typical ratio of each reference value to FTP, so targets on other values can be placed
    /// on one intensity axis without a profile.
    static func typicalShareOfFTP(_ reference: PowerProfile.Reference) -> Double {
        switch reference {
        case .threshold: return 1
        case .map: return 1.2
        case .anaerobic: return 1.7
        case .sprint: return 3
        }
    }

    /// The strip: each segment's intensity as % of FTP (midpoint of its target; 50 % without
    /// one), height on a 0–150 % scale, at least `minimumWidth` wide so 10-s sprints stay visible.
    public func strip(minimumWidth: Double = 0.015) -> [StripBar] {
        let total = Double(totalSeconds)
        guard total > 0 else { return [] }
        let raw = segments.map { segment -> (width: Double, percent: Double) in
            let percent = segment.power.map {
                ($0.lowerPercent + $0.upperPercent) / 2 * Self.typicalShareOfFTP($0.reference)
            } ?? 50
            return (max(minimumWidth, Double(max(0, segment.seconds)) / total), percent)
        }
        let widthSum = raw.reduce(0) { $0 + $1.width }
        return raw.map {
            StripBar(
                width: $0.width / widthSum,
                height: min(1, max(0.12, $0.percent / 150)),
                zone: TrainingZones.powerZoneNumber(forPercentOfFTP: $0.percent)
            )
        }
    }

    // MARK: - Saving as a template

    /// An own template from absolute segments (a ridden or Claude-planned day): every power
    /// target becomes % FTP of `profile` at the time of the ride, heart rate % of its LTHR when it
    /// has one (the heart-rate zones then come from it too, issue #631), else of its max HR.
    /// Nil without an FTP to relate to.
    public static func custom(
        id: String, name: String, from segments: [RideSegment], profile: PowerProfile?
    ) -> RideTemplate? {
        guard let ftp = profile?.watts(for: .threshold), !segments.isEmpty else { return nil }
        let ftpWatts = Double(ftp)
        let heartRateReference: PowerProfile.HeartRateReference =
            profile?.value(.thresholdHeartRate) != nil ? .thresholdHeartRate : .maxHeartRate
        let heartRateBase = profile?.value(heartRateReference.value).map(Double.init)
        func percent(_ value: Double, of base: Double) -> Double { (value / base * 100).rounded() }
        let relative = segments.map { segment in
            Segment(
                segment.name, seconds: segment.seconds, mode: segment.mode,
                power: segment.power.map {
                    RelativePowerTarget(.threshold, percent($0.lower, of: ftpWatts), percent($0.upper, of: ftpWatts))
                },
                cadence: segment.cadence,
                heartRatePercent: segment.heartRate.flatMap { range in
                    heartRateBase.map {
                        TargetCorridor.Range(percent(range.lower, of: $0), percent(range.upper, of: $0))
                    }
                },
                heartRateReference: segment.heartRate != nil && heartRateBase != nil
                    && heartRateReference == .thresholdHeartRate ? .thresholdHeartRate : nil,
                note: segment.note,
                // Issue #936: the mark only goes along where the target is relative to the LTHR.
                heartRateHold: segment.holdsHeartRate && heartRateReference == .thresholdHeartRate
                    && heartRateBase != nil ? true : nil
            )
        }
        return RideTemplate(id: id, name: name, category: .custom, segments: relative)
    }
}

// The segment's coding lives here, so `CodingKeys` stays within SwiftLint's nesting depth.
nonisolated extension RideTemplate.Segment {
    private enum CodingKeys: String, CodingKey {
        case name, seconds, mode, power, cadence, heartRatePercent, heartRateReference, note, heartRateHold
    }

    /// Tolerant decoding: a segment Claude writes may leave out `mode` (ERG by default).
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        seconds = try container.decodeIfPresent(Int.self, forKey: .seconds) ?? 0
        mode = try container.decodeIfPresent(RideSegment.Mode.self, forKey: .mode) ?? .erg
        power = try container.decodeIfPresent(RelativePowerTarget.self, forKey: .power)
        cadence = try container.decodeIfPresent(TargetCorridor.Range.self, forKey: .cadence)
        heartRatePercent = try container.decodeIfPresent(TargetCorridor.Range.self, forKey: .heartRatePercent)
        // Strict on purpose: a misspelt reference must not quietly ride against the wrong value.
        heartRateReference = try container.decodeIfPresent(
            PowerProfile.HeartRateReference.self, forKey: .heartRateReference
        )
        note = try container.decodeIfPresent(String.self, forKey: .note)
        // Issue #936: `false` counts as no mark.
        heartRateHold = try container.decodeIfPresent(Bool.self, forKey: .heartRateHold) == true ? true : nil
    }
}
