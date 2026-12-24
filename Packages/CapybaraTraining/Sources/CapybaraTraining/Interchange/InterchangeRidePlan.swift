import Foundation

/// The bridge between the exchange format's cycling part (`InterchangeCyclingSession`, issue
/// #441/#442) and a cycling `TrainingDay` (issue #446): segment validation for the plan import,
/// filling a day from a planned session, and turning a day back into the exported plan.
///
/// The plan importer (#442) calls `validate` for every `sessionType == "cycling"` day and, once
/// the whole plan passed, `apply` while it creates the day. The export builder calls `plan(of:)`.
nonisolated public enum InterchangeRidePlan {

    /// One rule a planned ride breaks. `path` locates it inside the day ("segments[2].power"),
    /// so the importer can prefix its own day path.
    nonisolated public struct Issue: Equatable, Sendable {
        public let path: String
        public let message: String

        public init(path: String, message: String) {
            self.path = path
            self.message = message
        }
    }

    /// Every rule `session` breaks; empty = importable. Rules (plan doc "Validation: all or nothing"):
    /// at least one segment; `0 < seconds <= 6 h`, at most 24 h in all; ranges are `[min, max]`
    /// with `0 < min <= max` and no value beyond the unit's `Plausible` limit (issue #891); `erg`
    /// needs a power range; `0 < ergWatts <= 3000` when given; non-empty name.
    public static func validate(_ session: InterchangeCyclingSession) -> [Issue] {
        var issues: [Issue] = []
        if let templateId = session.templateId {
            // A library day (issue #463) is resolved by the app; it carries no segments.
            if !session.segments.isEmpty {
                issues.append(Issue(
                    path: "segments", message: "A ride with templateId \"\(templateId)\" carries no segments."
                ))
            }
            if let percent = session.scalePercent, !scalePercentRange.contains(percent) {
                let range = "\(scalePercentRange.lowerBound) and \(scalePercentRange.upperBound)"
                issues.append(Issue(path: "scalePercent", message: "scalePercent must be between \(range)."))
            }
            return issues
        }
        if session.scalePercent != nil {
            issues.append(Issue(path: "scalePercent", message: "scalePercent only applies with a \"templateId\"."))
        }
        if session.segments.isEmpty {
            issues.append(Issue(path: "segments", message: "A ride needs at least one segment."))
        }
        for (index, segment) in session.segments.enumerated() {
            issues += segmentIssues(segment, base: "segments[\(index)]")
        }
        if session.segments.allSatisfy({ $0.seconds <= Plausible.maxSegmentSeconds }),
           session.segments.map({ max(0, $0.seconds) }).reduce(0, +) > Plausible.maxRideSeconds {
            issues.append(Issue(
                path: "segments", message: "A ride lasts at most \(Plausible.maxRideSeconds / 3_600) hours."
            ))
        }
        return issues
    }

    /// The rules one segment breaks (`base` is its path, "segments[2]").
    private static func segmentIssues(_ segment: InterchangeCyclingSession.Segment, base: String) -> [Issue] {
        var issues: [Issue] = []
        if segment.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(Issue(path: "\(base).name", message: "Segment name is empty."))
        }
        if segment.seconds <= 0 {
            issues.append(Issue(
                path: "\(base).seconds", message: "Duration must be greater than 0 seconds."
            ))
        } else if segment.seconds > Plausible.maxSegmentSeconds {
            issues.append(Issue(
                path: "\(base).seconds",
                message: "A segment lasts at most \(Plausible.maxSegmentSeconds / 3_600) hours."
            ))
        }
        issues += rangeIssues(segment.power, path: "\(base).power", unit: "W", max: Double(Plausible.maxWatts))
        issues += rangeIssues(
            segment.cadence, path: "\(base).cadence", unit: "rpm", max: Double(Plausible.maxCadence)
        )
        issues += rangeIssues(
            segment.heartRate, path: "\(base).heartRate", unit: "bpm", max: Double(Plausible.maxHeartRate)
        )
        if segment.mode == .erg, segment.power == nil {
            issues.append(Issue(
                path: "\(base).power", message: "An ERG segment needs a power range [min, max]."
            ))
        }
        // Issue #936: holding the heart rate is planned against the LTHR, which only a template has.
        if segment.heartRateHold == true {
            issues.append(Issue(
                path: "\(base).heartRateHold",
                message: "\"heartRateHold\" only works in a ride template (\"rideTemplates\") "
                    + "with \"heartRatePercent\" of the LTHR."
            ))
        }
        if let erg = segment.ergWatts, erg <= 0 || erg > Plausible.maxWatts {
            issues.append(Issue(
                path: "\(base).ergWatts", message: "ERG target must lie between 1 and \(Plausible.maxWatts) W."
            ))
        }
        return issues
    }

    /// The plan's adjustment of a library day, in percent (issue #463).
    public static let scalePercentRange = -20...10

    /// `percent` within `scalePercentRange`.
    public static func clampedPercent(_ percent: Int) -> Int {
        min(scalePercentRange.upperBound, max(scalePercentRange.lowerBound, percent))
    }

    private static func rangeIssues(_ pair: [Double]?, path: String, unit: String, max: Double) -> [Issue] {
        guard let pair else { return [] }
        guard pair.count == 2 else {
            return [Issue(path: path, message: "A range is exactly two values [min, max].")]
        }
        var issues: [Issue] = []
        if pair.contains(where: { !$0.isFinite || $0 <= 0 }) {
            issues.append(Issue(path: path, message: "Range values must be greater than 0 \(unit)."))
        } else if pair.contains(where: { $0 > max }) {
            issues.append(Issue(path: path, message: "Range values must be at most \(Int(max)) \(unit)."))
        }
        if pair[0] > pair[1] {
            issues.append(Issue(path: path, message: "Range minimum is above its maximum."))
        }
        return issues
    }

    /// The day's segments for an already-validated session. A malformed range (not exactly two
    /// values) maps to "no target" rather than trapping — `validate` is what rejects it.
    public static func segments(from session: InterchangeCyclingSession) -> [RideSegment] {
        session.segments.map { segment in
            RideSegment(
                name: segment.name,
                seconds: segment.seconds,
                mode: segment.mode == .erg ? .erg : .free,
                power: range(segment.power),
                ergWatts: segment.ergWatts,
                cadence: range(segment.cadence),
                heartRate: range(segment.heartRate),
                note: segment.note,
                heartRateHold: segment.heartRateHold
            )
        }
    }

    private static func range(_ pair: [Double]?) -> TargetCorridor.Range? {
        guard let pair, pair.count == 2 else { return nil }
        return TargetCorridor.Range(pair[0], pair[1])
    }

    /// Turns `day` into a cycling day carrying `session`'s plan. Leaves status, date, note and any
    /// exercises alone — the importer creates the day fresh, so there are none.
    @MainActor
    public static func apply(_ session: InterchangeCyclingSession, to day: TrainingDay) {
        day.sessionType = .cycling
        day.rideName = session.name.trimmingCharacters(in: .whitespacesAndNewlines)
        day.rideSegments = segments(from: session)
        day.rideTemplateId = session.templateId
        day.ridePlanPercent = session.templateId == nil ? nil : session.scalePercent
        if day.rideName.isEmpty, let template = day.rideTemplate {
            day.rideName = template.name
        }
    }

    /// The exported plan of a cycling day; `nil` for a strength day. Carries the ridden `result`
    /// (issue #448) only while the day is completed — a reopened or skipped day keeps its stored
    /// result for the next finish, but it no longer counts as ridden.
    @MainActor
    public static func plan(of day: TrainingDay) -> InterchangeCyclingSession? {
        guard day.isCycling else { return nil }
        var session = InterchangeCyclingSession(
            name: day.rideName,
            segments: day.rideSegments.map { segment in
                InterchangeCyclingSession.Segment(
                    name: segment.name,
                    seconds: segment.seconds,
                    mode: segment.mode == .erg ? .erg : .free,
                    power: segment.power.map { [$0.lower, $0.upper] },
                    ergWatts: segment.ergWatts,
                    cadence: segment.cadence.map { [$0.lower, $0.upper] },
                    heartRate: segment.heartRate.map { [$0.lower, $0.upper] },
                    note: segment.note,
                    heartRateHold: segment.heartRateHold == true ? true : nil
                )
            },
            templateId: day.rideTemplateId,
            scalePercent: day.ridePlanPercent,
            result: exportedResult(of: day)
        )
        // Review L2: say that the day still holds a result, so the MCP server locks it like the app.
        if day.status != .completed, day.rideResult != nil { session.resultKept = true }
        // Issue #856: a ridden session says where it came from and which unit it is, so the MCP
        // server compares rides as the app does. Only then: a planned day's key would follow its
        // template and change the day's checksum with every edit of it.
        if session.result != nil {
            session.origin = day.rideOrigin
            session.unitKey = RideHistory.key(of: day).map(RideHistory.unitCode(ofKey:))
        }
        return session
    }

    /// The ridden result of a completed day, with the form changes taken during the ride and the
    /// heart-rate decoupling of its work seconds (issue #468); nil otherwise. Worked out once per
    /// state of the ride and kept (`RideExportCache`, issue #702).
    @MainActor
    static func exportedResult(of day: TrainingDay) -> InterchangeCyclingSession.Result? {
        guard day.status == .completed, day.rideResultData != nil else { return nil }
        return RideExportCache.result(of: day) { computedResult(of: day) }
    }

    /// `exportedResult(of:)` from the day's stored result and its recording.
    @MainActor
    private static func computedResult(of day: TrainingDay) -> InterchangeCyclingSession.Result? {
        guard let ridden = day.rideResult else { return nil }
        let samples = ridden.source == .trainer ? day.rideSamplesReadOnce : nil
        var exported = result(from: ridden, samples: samples, scaling: day.rideScaling)
        let changes = day.rideFormChanges
        exported.formChanges = changes.isEmpty ? nil : changes.map {
            InterchangeCyclingSession.FormChange(
                segmentIndex: $0.segment, atSecond: $0.second, percent: $0.percent, watts: $0.watts,
                effortPercent: $0.effortPercent, effortSegments: $0.effortSegments
            )
        }
        let summary = samples == nil ? nil : RideAnalysis.summarize(day, profile: nil)
        exported.decouplingPercent = summary?.decouplingPercent.map(Self.rounded)
        exported.work = summary.flatMap(exportedWork)
        return exported
    }

    /// Issue #856: the figures over the work seconds; nil when the recording gave none.
    static func exportedWork(_ summary: RideAnalysis.Summary) -> InterchangeCyclingSession.Work? {
        guard summary.workPower != nil || summary.workHeartRate != nil || summary.workCadence != nil else {
            return nil
        }
        return InterchangeCyclingSession.Work(
            power: summary.workPower.map(Self.rounded),
            heartRate: summary.workHeartRate.map(Self.rounded),
            cadence: summary.workCadence.map(Self.rounded),
            // Three decimals: the app's verdicts work with changes of a few percent of about 2 W/beat.
            wattsPerBeat: summary.efficiency.map { ($0 * 1000).rounded() / 1000 },
            heartRateRecovery: summary.heartRateRecovery.map(Self.rounded),
            cadenceFades: summary.cadenceFades ? true : nil
        )
    }

    /// The exported result; a recorded ride (issue #449) adds its measured figures and the
    /// recording as 10-second means and its best efforts (#469), and with two-sided pedals its
    /// left/right balance (#495).
    static func result(
        from result: RideResult, samples: RideSamples? = nil, scaling: AppliedRideScaling? = nil
    ) -> InterchangeCyclingSession.Result {
        let balanceLeft = samples.flatMap { RideBalance.leftShare($0) }.map(Self.rounded)
        let spans = Dictionary(
            RideAnalysis.spans(result).map { ($0.index, Int($0.start)..<Int($0.end)) },
            uniquingKeysWith: { first, _ in first }
        )
        func segmentBalance(_ index: Int) -> Double? {
            guard balanceLeft != nil, let samples, let span = spans[index] else { return nil }
            return RideBalance.leftShare(samples, in: span).map(Self.rounded)
        }
        return InterchangeCyclingSession.Result(
            startedAt: result.startedAt,
            finishedAt: result.finishedAt,
            durationSeconds: result.durationSeconds,
            source: result.source == .trainer ? .trainer : .manual,
            powerSource: sensorSource(result.powerSource),
            cadenceSource: sensorSource(result.cadenceSource),
            rpe: result.rpe,
            note: result.note,
            avgPower: result.avgPower,
            normalizedPower: result.normalizedPower,
            maxPower: result.maxPower,
            kilojoules: result.kilojoules,
            avgCadence: result.avgCadence,
            avgHeartRate: result.avgHeartRate,
            maxHeartRate: result.maxHeartRate,
            segments: result.segments.map {
                InterchangeCyclingSession.SegmentResult(
                    index: $0.index, actualSeconds: $0.seconds, skipped: $0.skipped,
                    modeUsed: $0.modeUsed.flatMap { InterchangeCyclingSession.ModeUsed(rawValue: $0.rawValue) },
                    avgPower: $0.avgPower, avgCadence: $0.avgCadence,
                    avgHeartRate: $0.avgHeartRate,
                    timeInTarget: $0.timeInTarget.map {
                        InterchangeCyclingSession.TimeInTarget(
                            power: $0.power, cadence: $0.cadence, heartRate: $0.heartRate
                        )
                    },
                    balanceLeft: segmentBalance($0.index)
                )
            },
            samples: samples.flatMap(exportedSamples),
            scaling: scaling.flatMap(exportedScaling),
            balanceLeft: balanceLeft,
            bests: samples.flatMap(exportedBests)
        )
    }

    /// Issue #469: the ride's best efforts; nil when it has none.
    private static func exportedBests(_ samples: RideSamples) -> InterchangeCyclingSession.Bests? {
        let bests = RideBests.bests(samples)
        guard bests.fiveSeconds != nil else { return nil }
        return InterchangeCyclingSession.Bests(
            fiveSecondsWatts: bests.fiveSeconds, oneMinuteWatts: bests.oneMinute,
            fiveMinutesWatts: bests.fiveMinutes, twentyMinutesWatts: bests.twentyMinutes
        )
    }

    /// The recording as 10-second means; nil when it holds no values.
    private static func exportedSamples(_ samples: RideSamples) -> InterchangeCyclingSession.Samples? {
        guard samples.hasValues else { return nil }
        return InterchangeCyclingSession.Samples(
            intervalSeconds: 10,
            power: RideMetrics.tenSecondMeans(samples.power),
            cadence: RideMetrics.tenSecondMeans(samples.cadence),
            heartRate: RideMetrics.tenSecondMeans(samples.heartRate)
        )
    }

    /// One decimal, e.g. 48.7 — finer than the pedals measure.
    private static func rounded(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    /// The day's form as exported; nil when the ride ran without any adjustment and no profile.
    static func exportedScaling(_ applied: AppliedRideScaling) -> InterchangeCyclingSession.Scaling? {
        guard !applied.scaling.isNeutral || applied.profile != nil else { return nil }
        let scaling = applied.scaling
        return InterchangeCyclingSession.Scaling(
            overallPercent: scaling.overallPercent,
            sprintPercent: scaling.sprintPercent,
            anaerobicPercent: scaling.anaerobicPercent,
            mapPercent: scaling.mapPercent,
            thresholdPercent: scaling.thresholdPercent,
            profile: applied.profile.map(InterchangeExport.PowerValues.init),
            maxHeartRate: applied.profile?.maxHeartRate
        )
    }

    private static func sensorSource(_ source: RideSensorSource?) -> InterchangeCyclingSession.SensorSource? {
        switch source {
        case .pedals: .pedals
        case .trainer: .trainer
        case .strap, nil: nil
        }
    }
}
