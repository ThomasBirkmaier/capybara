import CapybaraTraining
import Foundation

/// Issue #856: the rows of `ride_history`: one per ride, one per series of work intervals, one per
/// work interval for a single ride, and the trend.
extension ExchangeQueries {

    static let rideColumns = [
        "ride", "date", "block", "week", "min", "form%", "np", "workW", "workHr", "wPerBeat", "decoupling%",
        "hrRecovery", "inTarget%", "intervalsInTarget", "skipped", "brakeW", "effortsByHand", "rpe",
        "strengthBefore", "openW", "openHr", "note"
    ]

    /// Issue #1144: how the athlete moved the efforts by hand during the ride ("-10 % from interval
    /// 5 of 16 (260 → 235 W), then …"); nil without a change. A move while an effort ran names its
    /// minute as well.
    static func effortsByHand(_ digest: InterchangeRideDigest) -> String? {
        guard !digest.effortSteps.isEmpty else { return nil }
        return digest.effortSteps.map { step -> String in
            let percent = step.percent == 0 ? "back to the plan" : "\(step.percent > 0 ? "+" : "")\(step.percent) %"
            let minute = "minute \(step.second / 60)"
            let place = step.interval.map {
                "interval \($0) of \(digest.intervals.count)" + (step.duringEffort ? ", \(minute)" : "")
            } ?? minute
            guard step.percent != 0, let planned = step.plannedWatts, let target = step.targetWatts else {
                return "\(percent) from \(place)"
            }
            return "\(percent) from \(place) (\(planned) → \(target) W)"
        }.joined(separator: ", then ")
    }

    /// What a single ride's row adds (`detail`).
    static let rideDetailColumns = ["ftpThen", "ergOverrides", "cadenceFades"]
    static let seriesColumns = [
        "ride", "series", "reps", "seconds", "targetW", "avgW", "minW", "maxW", "hrFirst", "hrLast", "cad",
        "inTarget%", "modes", "restW", "restHr"
    ]
    static let intervalColumns = [
        "n", "series", "seconds", "plannedSeconds", "targetW", "avgW", "hr", "cad", "inTarget%", "mode", "skipped"
    ]

    // MARK: - One unit

    /// The unit with its newest rides (`shown`, oldest first), their series and the trend.
    func unitHistory(
        _ unit: RideUnit, shown: [RiddenRide], earlier: Int, all: [RiddenRide], note: String?
    ) -> JSONValue {
        let digests = shown.map { InterchangeRideDigest($0.session) }
        let rows = zip(shown, digests).enumerated().map { offset, entry in
            rideRow(entry.0, number: offset + 1, digest: entry.1, detail: false)
        }
        let series = zip(shown, digests).enumerated().flatMap { offset, entry in
            (entry.1?.series ?? []).map { seriesRow($0, ride: offset + 1) }
        }
        let imported = importedSameName(unit.name)
        // A recording with power (it has bests) but no work values: written before #856.
        let missingWork = shown.contains { $0.result.bests != nil && $0.result.work == nil }
        let notes = [
            note,
            missingWork ? "Some rides carry no work values: open Capybara so it exports again." : nil
        ].compactMap { $0 }
        return .compact([
            "unit": unitSummary(unit, newest: shown.last, all: all),
            "rideColumns": .array(Self.rideColumns.map(JSONValue.string)),
            "rides": .array(rows.map(JSONValue.array)),
            "earlierRides": earlier > 0 ? .integer(earlier) : .null,
            "seriesColumns": series.isEmpty ? .null : .array(Self.seriesColumns.map(JSONValue.string)),
            "series": series.isEmpty ? .null : .array(series.map(JSONValue.array)),
            "trend": shown.count >= 2 ? rideTrend(shown, digests: digests) : .null,
            "formDownInRow": Self.formDownInRow(shown) > 0 ? .integer(Self.formDownInRow(shown)) : .null,
            "hint": shown.isEmpty ? .null : .string(Self.formHint),
            "importedSameName": imported > 0 ? .integer(imported) : .null,
            "importedHint": imported > 0
                ? "Imported rides of the same name are in list_activities; they are not compared here." : .null,
            "source": source,
            "note": notes.isEmpty ? .null : .string(notes.joined(separator: " "))
        ])
    }

    /// Name, template, code and structure of the unit, and its lineage's other versions by count.
    private func unitSummary(_ unit: RideUnit, newest: RiddenRide?, all: [RiddenRide]) -> JSONValue {
        let template = unit.templateId.flatMap { RideLibrary.template(id: $0, custom: data.context.rideTemplates) }
        let seconds = newest.map { $0.session.segments.map(\.seconds) } ?? template?.segmentSeconds ?? []
        var others: [JSONValue] = []
        if let root = unit.lineageRoot {
            let versions = rideUnits(all.filter { $0.unitKey != unit.key && lineageRoot($0) == root })
            others = versions.map { entry in
                .compact([
                    "name": .string(entry.unit.name), "unitKey": .text(entry.unit.key),
                    "rides": .integer(entry.rides.count),
                    "last": entry.rides.last.map { dayLabel($0.date) } ?? .null
                ])
            }
        }
        return .compact([
            "name": .string(unit.name),
            "templateId": .text(unit.templateId),
            "unitKey": .text(unit.key),
            "segments": seconds.isEmpty ? .null : .integer(seconds.count),
            "minutes": seconds.isEmpty ? .null : .integer(Int((Double(seconds.reduce(0, +)) / 60).rounded())),
            "otherVersions": others.isEmpty ? .null : .array(others),
            "otherVersionsHint": others.isEmpty ? .null
                : "Other versions of this template are units of their own; ask for one by its unitKey."
        ])
    }

    // MARK: - Rows

    func rideRow(_ ride: RiddenRide, number: Int, digest: InterchangeRideDigest?, detail: Bool) -> [JSONValue] {
        let result = ride.result
        let work = result.work
        let note = result.note.map { text in
            text.count > Self.rideNoteLength ? String(text.prefix(Self.rideNoteLength)) + "…" : text
        }
        let opening = Self.opening(result)
        let row: [JSONValue] = [
            .integer(number),
            dayLabel(ride.date),
            .string(ride.placed.block.name),
            .string(ride.placed.cycle.name),
            .integer(Int((result.durationSeconds / 60).rounded())),
            .integer(result.scaling.map(\.overallPercent).flatMap { $0 == 0 ? nil : $0 }),
            Self.whole(result.normalizedPower),
            Self.whole(work?.power),
            Self.whole(work?.heartRate),
            .decimal(work?.wattsPerBeat),
            .decimal(result.decouplingPercent),
            Self.whole(work?.heartRateRecovery),
            Self.percent(digest?.inTarget),
            digest.flatMap { made -> JSONValue? in
                made.intervalCount > 0 ? JSONValue.string("\(made.intervalsInTarget)/\(made.intervalCount)") : nil
            } ?? .null,
            .integer(digest.flatMap { $0.skippedSegments > 0 ? $0.skippedSegments : nil }),
            .integer(digest.flatMap { $0.brakeWatts < 0 ? $0.brakeWatts : nil }),
            .text(digest.flatMap(Self.effortsByHand)),
            .decimal(result.rpe),
            .text(strengthBefore(ride)),
            Self.whole(opening.watts),
            Self.whole(opening.heartRate),
            .text(note)
        ]
        guard detail else { return row }
        return row + [
            .integer(result.scaling?.profile?.thresholdWatts),
            .integer(digest.flatMap { $0.ergOverrides > 0 ? $0.ergOverrides : nil }),
            work?.cadenceFades == true ? .integer(1) : .null
        ]
    }

    func seriesRow(_ series: InterchangeRideDigest.Series, ride: Int) -> [JSONValue] {
        [
            .integer(ride),
            .integer(series.number),
            .string("\(series.done)/\(series.planned)"),
            .integer(series.plannedSeconds),
            Self.target(series.targetWatts),
            Self.whole(series.avgPower),
            Self.whole(series.minPower),
            Self.whole(series.maxPower),
            Self.whole(series.firstHeartRate),
            Self.whole(series.lastHeartRate),
            Self.whole(series.avgCadence),
            Self.percent(series.inTarget),
            series.modes.isEmpty ? .null : .string(series.modes.map(\.rawValue).joined(separator: "/")),
            Self.whole(series.restPower),
            Self.whole(series.restHeartRate)
        ]
    }

    func intervalRow(_ interval: InterchangeRideDigest.Interval, number: Int) -> [JSONValue] {
        [
            .integer(number),
            .integer(interval.series),
            .integer(interval.seconds),
            .integer(interval.plannedSeconds),
            .integer(interval.targetWatts),
            Self.whole(interval.avgPower),
            Self.whole(interval.avgHeartRate),
            Self.whole(interval.avgCadence),
            Self.percent(interval.inTarget),
            .text(interval.modeUsed?.rawValue),
            interval.skipped ? .integer(1) : .null
        ]
    }

    // MARK: - One ride

    /// `detail`: the newest of `rides` (all ridden on one day) with every work interval.
    func rideDetail(_ rides: [RiddenRide], note: String?) -> JSONValue {
        guard let ride = rides.last else { return .compact(["note": .text(note)]) }
        let digest = InterchangeRideDigest(ride.session)
        let intervals = (digest?.intervals ?? []).enumerated().map { intervalRow($1, number: $0 + 1) }
        return .compact([
            "unit": .compact([
                "name": .string(ride.session.name), "templateId": .text(ride.session.templateId),
                "unitKey": .text(ride.unitKey)
            ]),
            "rideColumns": .array((Self.rideColumns + Self.rideDetailColumns).map(JSONValue.string)),
            "rides": .array([.array(rideRow(ride, number: 1, digest: digest, detail: true))]),
            "intervalColumns": intervals.isEmpty ? .null : .array(Self.intervalColumns.map(JSONValue.string)),
            "intervals": intervals.isEmpty ? .null : .array(intervals.map(JSONValue.array)),
            "otherRidesThatDay": rides.count > 1 ? .integer(rides.count - 1) : .null,
            "hint": .string(Self.formHint),
            "source": source,
            "note": .text(note)
        ])
    }

    // MARK: - Trend

    /// Issue #856: whether the athlete got fitter in the unit, by the app's verdict on watts per
    /// beat (`RideTrend.efficiencyChange`, `headline`) over the rides listed, plus the first and
    /// last time in target and work watts; since #1140 with caveats on a verdict of fitter or
    /// less fit (`trendCaveats`).
    func rideTrend(_ rides: [RiddenRide], digests: [InterchangeRideDigest?]) -> JSONValue {
        let figures = rides.map { ride in
            RideTrend.Figures(
                efficiency: ride.result.work?.wattsPerBeat, workPower: ride.result.work?.power,
                workHeartRate: ride.result.work?.heartRate, decouplingPercent: ride.result.decouplingPercent
            )
        }
        let change = RideTrend.efficiencyChange(of: figures)
        let threshold = RideTrend.efficiencyThreshold(of: figures)
        let inTarget = digests.compactMap { $0?.inTarget }
        let workWatts = rides.compactMap { $0.result.work?.power }
        var trend: [String: JSONValue] = [
            "basis": """
                The rides listed, trained in Capybara, over their work intervals (else the whole ride): \
                first against last, from 4 rides with watts per beat the first two against the last two.
                """,
            "wPerBeatFirst": .decimal(change?.first),
            "wPerBeatLast": .decimal(change?.last),
            "changePercent": .decimal(change.flatMap { $0.first > 0 ? ($0.last - $0.first) / $0.first * 100 : nil }),
            "thresholdPercent": .decimal(threshold.map { $0 * 100 }),
            "inTargetFirst%": Self.percent(inTarget.first),
            "inTargetLast%": Self.percent(inTarget.count >= 2 ? inTarget.last : nil),
            "workWFirst": Self.whole(workWatts.first),
            "workWLast": Self.whole(workWatts.count >= 2 ? workWatts.last : nil)
        ]
        switch RideTrend.headline(of: figures) {
        case .fitter(let power, let heartRate, let halved):
            trend["verdict"] = "fitter"
            trend["workWDelta"] = .integer(power)
            trend["workHrDelta"] = .integer(heartRate)
            trend["decouplingHalved"] = halved ? .bool(true) : .null
        case .lessFit(let power, let heartRate):
            trend["verdict"] = "lessFit"
            trend["workWDelta"] = .integer(power)
            trend["workHrDelta"] = .integer(heartRate)
        case .same:
            trend["verdict"] = "same"
        case .tooFew:
            trend["verdict"] = "tooFew"
        }
        if let verdict = trend["verdict"]?.stringValue, verdict == "fitter" || verdict == "lessFit" {
            let caveats = Self.trendCaveats(rides, digests: digests)
            trend["caveats"] = caveats.isEmpty ? .null : .array(caveats)
            trend["caveatHint"] = caveats.isEmpty ? .null : .string(Self.trendCaveatHint)
        }
        return .compact(trend)
    }

    // MARK: - Values

    /// A whole number, or null.
    static func whole(_ value: Double?) -> JSONValue {
        guard let value, value.isFinite else { return .null }
        return .integer(Int(value.rounded()))
    }

    /// A share 0–1 as a whole percentage, or null.
    static func percent(_ share: Double?) -> JSONValue {
        whole(share.map { $0 * 100 })
    }

    /// A target as one number, or "low–high" when it moved during the series.
    static func target(_ range: ClosedRange<Int>?) -> JSONValue {
        guard let range else { return .null }
        return range.lowerBound == range.upperBound
            ? .integer(range.lowerBound) : .string("\(range.lowerBound)–\(range.upperBound)")
    }
}
