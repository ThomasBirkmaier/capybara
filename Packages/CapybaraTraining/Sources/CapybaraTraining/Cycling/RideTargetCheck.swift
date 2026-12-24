import Foundation

/// Issue #1062: a ride's target in watts against the last ride of the same workout, so whoever
/// plans sees the watts a ride will ask for and a jump the plan didn't mean. A 30/15 held at
/// 260 W rode at 275 W because a week's percentage raised every ride of the week, and nothing
/// showed the watts before it was ridden.
///
/// The target of a ride is its highest ERG target (`RideSegment.ergTarget`): the same segment of
/// the same workout in every ride of it, since two rides are the same workout only with the same
/// structure (`RideHistory.key(of:)`).
nonisolated public enum RideTargetCheck {

    /// A rise of more than this, in percent, warns.
    public static let jumpPercent = 3.0
    /// A rise of at most this many watts never warns: targets are rounded to 5 W, so one step of
    /// the grid is more than 3 % below 167 W.
    public static let jumpWatts = 5

    /// The target of a ridden ride of a workout.
    nonisolated public struct Ridden: Equatable, Sendable {
        public var date: Date
        public var watts: Int

        public init(date: Date, watts: Int) {
            self.date = date
            self.watts = watts
        }
    }

    /// One planned ride with its target and the last ride of the same workout.
    nonisolated public struct Line: Equatable, Sendable {
        public var name: String
        /// The comparison code (`RideHistory.unitCode(ofKey:)`); nil when the workout has none.
        public var unitCode: String?
        /// The highest target in watts; nil without a power target (or without the profile value
        /// a library ride needs).
        public var watts: Int?
        /// The ride's own percentage (a library ride's, the week's of an old store included); nil
        /// for a ride written in watts.
        public var percent: Int?
        public var last: Ridden?

        public init(name: String, unitCode: String?, watts: Int?, percent: Int?, last: Ridden?) {
            self.name = name
            self.unitCode = unitCode
            self.watts = watts
            self.percent = percent
            self.last = last
        }

        /// The change against the last ride in percent; nil without both targets.
        public var changePercent: Double? {
            guard let watts, let last else { return nil }
            return RideTargetCheck.changePercent(from: last.watts, to: watts)
        }

        /// Whether the target rises by more than `jumpPercent` and more than `jumpWatts`.
        public var isJump: Bool {
            guard let watts, let last else { return false }
            return RideTargetCheck.isJump(from: last.watts, to: watts)
        }
    }

    /// The highest ERG target of `segments`; nil when none has a power target.
    public static func peakWatts(_ segments: [RideSegment]) -> Int? {
        segments.compactMap(\.ergTarget).max()
    }

    /// `to` against `from` in percent; nil for a `from` of 0 or less.
    public static func changePercent(from: Int, to: Int) -> Double? {
        guard from > 0 else { return nil }
        return (Double(to) / Double(from) - 1) * 100
    }

    public static func isJump(from: Int, to: Int) -> Bool {
        guard to - from > jumpWatts, let change = changePercent(from: from, to: to) else { return false }
        return change > jumpPercent
    }

    /// A ridden ride's segments with the day's form taken out of their ERG targets, so a ride on a
    /// tired day at −5 % doesn't make the next plan look like a jump (the planned target never has
    /// the form in it). `references` are the template's segment references.
    ///
    /// Issue #1112 (review CR9, CR21): only a library ride carries the form in its segments; a
    /// ride written in watts (`references` empty) rides them as written, so it is left alone. The
    /// target comes back on the 5 W grid the plan's own targets are rounded to.
    public static func withoutForm(
        _ segments: [RideSegment], references: [PowerProfile.Reference?], scaling: DailyScaling?
    ) -> [RideSegment] {
        guard let scaling, !scaling.isNeutral, !references.isEmpty else { return segments }
        return segments.enumerated().map { index, segment in
            guard let watts = segment.ergTarget else { return segment }
            let reference = references.indices.contains(index) ? references[index] : nil
            let factor = reference.map { scaling.factor(for: $0) } ?? (1 + Double(scaling.overallPercent) / 100)
            guard factor > 0 else { return segment }
            var plain = segment
            plain.ergWatts = PowerProfile.roundedToFive(Double(watts) / factor)
            return plain
        }
    }

    /// A ridden ride: its comparison code, when it was ridden, and its segments as ridden.
    nonisolated public struct RiddenRide: Sendable {
        public var code: String
        public var date: Date
        public var segments: [RideSegment]

        public init(code: String, date: Date, segments: [RideSegment]) {
            self.code = code
            self.date = date
            self.segments = segments
        }
    }

    /// The newest ride per comparison code among `rides`.
    public static func lastRidden(_ rides: [RiddenRide]) -> [String: Ridden] {
        var newest: [String: Ridden] = [:]
        for ride in rides {
            guard let watts = peakWatts(ride.segments) else { continue }
            if let known = newest[ride.code], known.date >= ride.date { continue }
            newest[ride.code] = Ridden(date: ride.date, watts: watts)
        }
        return newest
    }

    /// A plan's ride as the app will ride it: a library ride resolved with `profile` and its
    /// percentage (the day's plus `weekPercent`, within −20…+10), without the day's form; a ride
    /// in watts as written. `templates` are the plan's new ones before the athlete's own; `last`
    /// holds the newest ridden target per comparison code.
    public static func line(
        _ session: InterchangeCyclingSession, profile: PowerProfile?, templates: [RideTemplate],
        weekPercent: Int = 0, last: [String: Ridden]
    ) -> Line {
        let name = session.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = session.templateId else {
            let segments = InterchangeRidePlan.segments(from: session)
            let source = RideUnitSource(templateId: nil, name: name, segmentSeconds: segments.map(\.seconds))
            let key = RideHistory.key(of: source)
            let code = key.map(RideHistory.unitCode(ofKey:))
            return Line(
                name: name, unitCode: code, watts: peakWatts(segments), percent: nil, last: code.flatMap { last[$0] }
            )
        }
        let percent = InterchangeRidePlan.clampedPercent((session.scalePercent ?? 0) + weekPercent)
        guard let template = RideLibrary.template(id: id, custom: templates) else {
            return Line(name: name.isEmpty ? id : name, unitCode: nil, watts: nil, percent: percent, last: nil)
        }
        let code = RideHistory.key(of: template, custom: templates).map(RideHistory.unitCode(ofKey:))
        let segments = template.resolve(profile: profile, planPercent: percent).segments
        return Line(
            name: name.isEmpty ? template.name : name, unitCode: code, watts: peakWatts(segments),
            percent: percent, last: code.flatMap { last[$0] }
        )
    }

    /// The warning's text: "275 W is 3.8 % above the 265 W of the last ride of this workout
    /// (2026-12-09)".
    public static func jumpMessage(_ line: Line, calendar: Calendar) -> String {
        guard let watts = line.watts, let last = line.last, let change = line.changePercent else { return "" }
        let percent = (change * 10).rounded() / 10
        let date = InterchangePlanValidator.dayLabel(last.date, calendar: calendar)
        return "\(watts) W is \(percent) % above the \(last.watts) W of the last ride of this workout (\(date)). "
            + "Check that the ride is meant to rise this much; set its own scalePercent otherwise."
    }
}
