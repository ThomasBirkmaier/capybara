import Foundation

/// Issue #632: where the training time went, per year, month or week. Strength and ride time come
/// from `TrainingLoad`'s sessions (the same counting as the load); a ride's time is split by
/// intensity from its power zones (else heart-rate zones) of its day, plus its distance. A period
/// is compared with the one before it; a period still running only with the same stretch of it.
nonisolated public enum TrainingTime {

    /// The ride's intensity groups: easy, middle and hard (below 75 %, from 75 % and from 105 % of
    /// the FTP; without power below 84 %, from 84 % and from 100 % of the LTHR, issue #849), and the
    /// time without power or heart rate to sort.
    public enum Intensity: Int, CaseIterable, Sendable {
        case easy, middle, hard, noData
    }

    /// The scale the bars show: a year in months, a month in weeks, a week in days.
    public enum Scale: String, CaseIterable, Sendable {
        case year, month, week
    }

    /// One session: a strength day or a ride.
    public struct Entry: Equatable, Sendable {
        public var date: Date
        public var kind: TrainingLoad.Kind
        public var seconds: Double
        /// A ride's seconds per intensity (`Intensity.rawValue`), adding up to `seconds`.
        public var intensity: [Double]
        public var distanceMeters: Double?
        public var indoor: Bool

        public init(
            date: Date, kind: TrainingLoad.Kind, seconds: Double, intensity: [Double] = [],
            distanceMeters: Double? = nil, indoor: Bool = false
        ) {
            self.date = date
            self.kind = kind
            self.seconds = seconds
            self.intensity = intensity
            self.distanceMeters = distanceMeters
            self.indoor = indoor
        }
    }

    /// What a span of time adds up to.
    public struct Totals: Equatable, Sendable {
        public var strengthSeconds = 0.0
        public var rideSeconds = 0.0
        /// Ride seconds per intensity (`Intensity.rawValue`).
        public var intensity = Array(repeating: 0.0, count: Intensity.allCases.count)
        public var distanceMeters = 0.0
        public var indoorDistanceMeters = 0.0
        public var strengthSessions = 0
        public var rides = 0

        public init() {}

        public var totalSeconds: Double { strengthSeconds + rideSeconds }
        public var isEmpty: Bool { strengthSessions == 0 && rides == 0 }

        public func seconds(_ intensity: Intensity) -> Double { self.intensity[intensity.rawValue] }

        /// The indoor share of the distance, 0…1; nil without distance.
        public var indoorShare: Double? {
            distanceMeters > 0 ? indoorDistanceMeters / distanceMeters : nil
        }

        mutating func add(_ entry: Entry) {
            switch entry.kind {
            case .strength:
                strengthSeconds += entry.seconds
                strengthSessions += 1
            case .ride:
                rideSeconds += entry.seconds
                rides += 1
                for (index, seconds) in entry.intensity.enumerated() where index < intensity.count {
                    intensity[index] += seconds
                }
                if let meters = entry.distanceMeters, meters > 0 {
                    distanceMeters += meters
                    if entry.indoor { indoorDistanceMeters += meters }
                }
            }
        }
    }

    /// One bar.
    public struct Bucket: Equatable, Sendable, Identifiable {
        public var interval: DateInterval
        public var totals: Totals
        /// Starts after now: drawn empty, not selectable.
        public var isFuture: Bool

        public var id: Date { interval.start }
    }

    /// One period on screen.
    public struct Summary: Equatable, Sendable {
        public var scale: Scale
        /// The period: a calendar year, the weeks of a month (each week belongs to the month of
        /// its Thursday) or a week.
        public var interval: DateInterval
        public var buckets: [Bucket]
        public var totals: Totals
        /// The period before, or the same stretch of it while this one is running; nil without
        /// any training before this period.
        public var previous: Totals?
        public var previousInterval: DateInterval?
        /// The compared stretch of the previous period when this one is still running.
        public var comparedStretch: DateInterval?
        /// Year scale: last year's total seconds of each month, to mark on the bars.
        public var lastYear: [Double]?
        public var canGoBack: Bool
        public var canGoForward: Bool
        /// The top of the hour axis, the same for every period of this scale (issue #866): see
        /// `axisHours(entries:scale:now:calendar:)`.
        public var axisHours: Double = 1

        public var isRunning: Bool { comparedStretch != nil }
    }

    // MARK: - Periods

    /// The period of `scale` that holds `date`.
    public static func period(
        _ scale: Scale, containing date: Date, calendar: Calendar = TrainingLoad.weekCalendar
    ) -> DateInterval {
        switch scale {
        case .year:
            return calendar.dateInterval(of: .year, for: date) ?? DateInterval(start: date, duration: 0)
        case .week:
            return calendar.dateInterval(of: .weekOfYear, for: date) ?? DateInterval(start: date, duration: 0)
        case .month:
            // The month of the week's Thursday, so a week is never split between two months.
            return monthOfWeeks(month: thursday(of: date, calendar: calendar), calendar: calendar)
        }
    }

    /// The period `count` steps from the one holding `date`, as a date inside it.
    public static func step(
        _ scale: Scale, from date: Date, by count: Int, calendar: Calendar = TrainingLoad.weekCalendar
    ) -> Date {
        switch scale {
        case .year:
            return calendar.date(byAdding: .year, value: count, to: date) ?? date
        case .week:
            return calendar.date(byAdding: .day, value: 7 * count, to: date) ?? date
        case .month:
            let thursday = thursday(of: date, calendar: calendar)
            let month = calendar.dateInterval(of: .month, for: thursday)?.start ?? thursday
            let target = calendar.date(byAdding: .month, value: count, to: month) ?? month
            // The 15th's week always belongs to its month.
            return calendar.date(byAdding: .day, value: 14, to: target) ?? target
        }
    }

    /// The bars of a period.
    public static func bucketIntervals(
        _ scale: Scale, of period: DateInterval, calendar: Calendar = TrainingLoad.weekCalendar
    ) -> [DateInterval] {
        let component: Calendar.Component = switch scale {
        case .year: .month
        case .month: .weekOfYear
        case .week: .day
        }
        var result: [DateInterval] = []
        var start = period.start
        while start < period.end, let interval = calendar.dateInterval(of: component, for: start) {
            result.append(interval)
            start = interval.end
        }
        return result
    }

    private static func thursday(of date: Date, calendar: Calendar) -> Date {
        let week = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        return calendar.date(byAdding: .day, value: 3, to: week) ?? date
    }

    /// From the week of the month's first Thursday to the end of the week of its last one.
    private static func monthOfWeeks(month date: Date, calendar: Calendar) -> DateInterval {
        guard let month = calendar.dateInterval(of: .month, for: date) else {
            return DateInterval(start: date, duration: 0)
        }
        var day = month.start
        var thursdays: [Date] = []
        while day < month.end {
            if calendar.component(.weekday, from: day) == 5 { thursdays.append(day) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        guard let first = thursdays.first, let last = thursdays.last,
              let start = calendar.dateInterval(of: .weekOfYear, for: first)?.start,
              let end = calendar.dateInterval(of: .weekOfYear, for: last)?.end else { return month }
        return DateInterval(start: start, end: end)
    }

    // MARK: - Summary

    /// The period of `scale` holding `anchor`, from `entries` up to `now`.
    public static func summary(
        entries: [Entry], scale: Scale, anchor: Date, now: Date = Date(),
        calendar: Calendar = TrainingLoad.weekCalendar
    ) -> Summary {
        let past = entries.filter { $0.date <= now }
        let interval = period(scale, containing: anchor, calendar: calendar)
        let buckets = bucketIntervals(scale, of: interval, calendar: calendar).map { bucket in
            Bucket(interval: bucket, totals: totals(past, in: bucket), isFuture: bucket.start > now)
        }
        let earliest = past.map(\.date).min()
        let hasEarlier = earliest.map { $0 < interval.start } ?? false

        var previous: Totals?
        var previousInterval: DateInterval?
        var stretch: DateInterval?
        let earlier = step(scale, from: anchor, by: -1, calendar: calendar)
        let before = period(scale, containing: earlier, calendar: calendar)
        if hasEarlier {
            previousInterval = before
            if now < interval.end {
                // In calendar terms, so a leap day or a clock change doesn't shift it.
                let units: Set<Calendar.Component> = scale == .year
                    ? [.month, .day, .hour, .minute, .second] : [.day, .hour, .minute, .second]
                let elapsed = calendar.dateComponents(units, from: interval.start, to: max(now, interval.start))
                let shifted = calendar.date(byAdding: elapsed, to: before.start) ?? before.start
                let end = min(before.end, shifted)
                let compared = DateInterval(start: before.start, end: end)
                stretch = compared
                previous = totals(past, in: compared)
            } else {
                previous = totals(past, in: before)
            }
        }
        var lastYear: [Double]?
        if scale == .year, hasEarlier {
            lastYear = bucketIntervals(.year, of: before, calendar: calendar)
                .map { totals(past, in: $0).totalSeconds }
        }
        return Summary(
            scale: scale, interval: interval, buckets: buckets, totals: totals(past, in: interval),
            previous: previous, previousInterval: previousInterval, comparedStretch: stretch, lastYear: lastYear,
            canGoBack: hasEarlier, canGoForward: interval.end <= now,
            axisHours: axisHours(entries: past, scale: scale, now: now, calendar: calendar)
        )
    }

    // MARK: - Axis

    /// The top of the hour axis for every period of `scale` (issue #866): the largest bar of all
    /// training up to `now` (a month for the year, a week for the month, a day for the week),
    /// rounded up by `roundedHours`. Last year's marks are months of the same history, so they
    /// fit too. One scale for all periods, so paging never rescales the bars.
    public static func axisHours(
        entries: [Entry], scale: Scale, now: Date = Date(), calendar: Calendar = TrainingLoad.weekCalendar
    ) -> Double {
        let component: Calendar.Component = switch scale {
        case .year: .month
        case .month: .weekOfYear
        case .week: .day
        }
        var seconds: [Date: Double] = [:]
        for entry in entries where entry.date <= now {
            guard let start = calendar.dateInterval(of: component, for: entry.date)?.start else { continue }
            seconds[start, default: 0] += entry.seconds
        }
        return roundedHours(seconds.values.max() ?? 0)
    }

    /// `seconds` in hours rounded up to 1, 1.5, 2, 2.5, 3, 4, 5, 6 or 8 times a power of ten,
    /// and at least one hour.
    static func roundedHours(_ seconds: Double) -> Double {
        let hours = seconds / 3_600
        guard hours > 1 else { return 1 }
        let magnitude = pow(10, floor(log10(hours)))
        let steps: [Double] = [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10]
        let step = steps.first { $0 * magnitude >= hours - 1e-9 } ?? 10
        return step * magnitude
    }

    static func totals(_ entries: [Entry], in interval: DateInterval) -> Totals {
        var result = Totals()
        for entry in entries where entry.date >= interval.start && entry.date < interval.end {
            result.add(entry)
        }
        return result
    }

    // MARK: - Intensity

    /// A ride's `seconds` split by intensity: from its power in `powerZones` when it has power,
    /// else from its heart rate in `heartRateZones`, else all without data. Both are the three
    /// intensity bands (`TrainingZones.powerIntensityZones` / `heartRateIntensityZones`, issue
    /// #849): the first is easy, the second middle, the third hard. Seconds with a value are
    /// counted and scaled to `seconds` (the counted moving time).
    public static func intensity(
        seconds: Double, power: [Int?], heartRate: [Int?],
        powerZones: [TrainingZones.Zone], heartRateZones: [TrainingZones.Zone]
    ) -> [Double] {
        let zoneSeconds: [Int]
        if !powerZones.isEmpty, power.contains(where: { $0 != nil }) {
            zoneSeconds = RideAnalysis.zoneSeconds(power, zones: powerZones)
        } else if !heartRateZones.isEmpty, heartRate.contains(where: { $0 != nil }) {
            zoneSeconds = RideAnalysis.zoneSeconds(heartRate, zones: heartRateZones)
        } else {
            zoneSeconds = []
        }
        return intensity(seconds: seconds, zoneSeconds: zoneSeconds)
    }

    /// The same split from a ride's stored seconds per watt and per beat (`RideFingerprint`,
    /// performance review H3) instead of its series.
    public static func intensity(
        seconds: Double, power: RideFingerprint.Histogram, heartRate: RideFingerprint.Histogram,
        powerZones: [TrainingZones.Zone], heartRateZones: [TrainingZones.Zone]
    ) -> [Double] {
        let zoneSeconds: [Int]
        if !powerZones.isEmpty, !power.isEmpty {
            zoneSeconds = power.zoneSeconds(zones: powerZones)
        } else if !heartRateZones.isEmpty, !heartRate.isEmpty {
            zoneSeconds = heartRate.zoneSeconds(zones: heartRateZones)
        } else {
            zoneSeconds = []
        }
        return intensity(seconds: seconds, zoneSeconds: zoneSeconds)
    }

    private static func intensity(seconds: Double, zoneSeconds: [Int]) -> [Double] {
        var result = Array(repeating: 0.0, count: Intensity.allCases.count)
        let counted = Double(zoneSeconds.reduce(0, +))
        guard counted > 0 else {
            result[Intensity.noData.rawValue] = seconds
            return result
        }
        for (index, value) in zoneSeconds.enumerated() {
            let group: Intensity = index == 0 ? .easy : index == 1 ? .middle : .hard
            result[group.rawValue] += seconds * Double(value) / counted
        }
        return result
    }
}
