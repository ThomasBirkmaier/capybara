import CapybaraTraining
import Foundation

/// Issue #1075: the numbers around a plan that a coach reads before it is saved, worked out in
/// code so Claude doesn't add them up over five weeks in its head: per calendar week the
/// sessions, hard and free days and the planned load against the last four weeks; per day the
/// plan writes its sets, estimated minutes and planned load; heavy legs next to a hard ride on
/// the same or the next day, also against days already trained or planned around the plan; the
/// days since the last session of each sport; and for main lifts the start 1RM against the
/// running estimate and the weight of each set.
///
/// Only numbers. Nothing here becomes a warning or an error (no checkable rules from coaching
/// notes, decided with #1065): Claude reads them against the guide and the athlete judges.
struct PlanContext {

    /// Where a day of the window comes from.
    enum Source: String {
        /// Written by the plan being checked (a revision's changed or new day, a week plan's
        /// moved day).
        case plan
        /// Already trained (or an imported ride).
        case trained
        /// Planned in the export and left as it is by the plan.
        case planned
    }

    /// One session in the window around the plan, its date the start of its day.
    struct Day {
        var date: Date
        var source: Source
        var isRide: Bool
        var name: String
        /// The plan week a written day belongs to.
        var week: String?
        var sets = 0
        /// Sets at RPE ≥ 7 of a lifting exercise, as `muscleWeeks` counts them.
        var hardSets = 0
        var minutes: Double?
        var load: Double?
        /// The leg lifts trained heavy: a set at `heavyRPE` or more of a squat or deadlift
        /// (a main lift whose muscle shares lie mostly in the legs) or one of its variations.
        var heavyLegs: [String] = []
        /// A set at `heavyRPE` or more of any main lift or variation, bench and squat alike: a
        /// heavy-lift day (`heavyLiftDays`).
        var isHeavyLift = false
        /// Seconds planned at `hardRidePercentOfFTP` or more.
        var hardRideSeconds = 0

        var isHardRide: Bool { isRide && hardRideSeconds >= PlanContext.hardRideSeconds }
        /// A ride of `longRideMinutes` or more, planned, ridden or imported.
        var isLongRide: Bool { isRide && (minutes ?? 0) >= PlanContext.longRideMinutes }
        /// Issue #1140: a hard day as the guide's topic concurrent counts it: heavy legs, a hard
        /// ride or a long ride. A heavy bench day alone is a heavy-lift day, not a hard one.
        var isHard: Bool { !heavyLegs.isEmpty || isHardRide || isLongRide }
    }

    /// A week's planned load next to the weeks before the plan.
    struct RecentWeek {
        var start: Date
        var total: Double
    }

    /// The RPE from which a set counts as heavy.
    static let heavyRPE = 8.0
    /// From power zone 4 on (`TrainingZones`, 90 % of FTP), a ride's time counts as hard.
    static let hardRidePercentOfFTP = 90.0
    /// A ride with at least this much time at `hardRidePercentOfFTP` or more is a hard ride.
    static let hardRideSeconds = 300
    /// From this many minutes a ride is long and counts as a hard day (#1140), though not next to
    /// heavy legs in `legsAndHardRide`, which is about intensity.
    static let longRideMinutes = 150.0
    /// An imported ride (no segments) at this intensity or more, read back from its load, is hard.
    static let importedHardIntensity = 0.8
    /// How many weeks of `training_load` before the plan its weeks are compared with.
    static let recentWeekCount = 4

    static let weekColumns = [
        "weekStart", "planWeeks", "sessions", "hardDays", "heavyLiftDays", "freeDays", "strengthLoad", "rideLoad",
        "load", "vsRecentPercent"
    ]
    static let dayColumns = [
        "week", "date", "kind", "name", "sets", "hardSets", "minutes", "load", "hard", "heavyLift"
    ]
    static let pairColumns = ["legsDate", "legs", "legsFrom", "rideDate", "ride", "rideFrom", "rideDaysAfterLegs"]

    static let note = """
        Numbers only, no verdict: read them against the guide and show the athlete what matters. Weeks run \
        Monday to Sunday. A hard day (hardDays) has heavy legs, a hard ride or a long ride (150 minutes or \
        more), as the guide's topic concurrent counts it; heavyLiftDays counts days with a set at RPE 8 or \
        more of any main lift or variation, bench too. Heavy legs: a set of a squat or deadlift (or a \
        variation of one) at RPE 8 or more. Hard ride: at least 5 minutes at 90 % of FTP or more (an \
        imported ride: intensity 0.8 or more from its load). Minutes: time to the first set plus sets × \
        set gap, the medians of sessionTiming. Load as training_load counts it: strength = mean planned \
        RPE × minutes ÷ 6, ride = hours × (NP ÷ FTP)² × 100 from the target watts. legsFrom and rideFrom: \
        plan = written by this plan, trained = done, planned = already planned and left as it is.
        """

    var days: [Day]
    /// The weeks the plan touches, by their start.
    var touchedWeeks: Set<Date>
    /// The first day the plan writes; "lastSessions" counts back from it.
    var firstDay: Date
    /// The weekly totals of `training_load` before the plan, oldest first.
    var recentWeeks: [RecentWeek] = []
    var lastStrength: Date?
    var lastRide: Date?
    /// Testing round 2: the latest session of each sport still planned between today and the
    /// plan's first day, which the plan leaves where it is.
    var plannedStrength: Date?
    var plannedRide: Date?
    var medianMinutes: Double?
    var oneRepMaxes: JSONValue = .null
    /// Issue #1140: the planned main lifts whose estimate is stale, as a sentence.
    var staleEstimates: JSONValue = .null
    var liftSets: JSONValue = .null
    /// Issue #1117: rows that look like a ramp-up but carry an RPE, so they count as sets before.
    var rampRows: JSONValue = .null
    let calendar: Calendar

    init(days: [Day], touchedWeeks: Set<Date>, firstDay: Date, calendar: Calendar) {
        self.days = days.sorted { ($0.date, $0.isRide ? 1 : 0) < ($1.date, $1.isRide ? 1 : 0) }
        self.touchedWeeks = touchedWeeks
        self.firstDay = firstDay
        self.calendar = calendar
    }

    func json() -> JSONValue {
        let last = JSONValue.compact([
            "strength": since(lastStrength), "ride": since(lastRide),
            "plannedStrength": since(plannedStrength), "plannedRide": since(plannedRide)
        ])
        return .compact([
            "weeks": weekTable(),
            "recentWeeklyLoad": recentLoad(),
            "days": dayTable(),
            "medianSessionMinutes": .decimal(medianMinutes?.rounded()),
            "legsAndHardRide": pairTable(),
            "lastSessions": last == .object([:]) ? .null : last,
            "oneRepMaxes": oneRepMaxes,
            "staleEstimates": staleEstimates,
            "mainLiftSets": liftSets,
            "rampRowsNote": rampRows,
            "note": .string(Self.note)
        ])
    }

    // MARK: - Weeks

    func weekStart(_ date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// The mean total of the `recentWeekCount` weeks of `training_load` before the first touched
    /// week; nil without them.
    var recentMean: Double? {
        let weeks = recentUsed
        guard !weeks.isEmpty else { return nil }
        return weeks.map(\.total).reduce(0, +) / Double(weeks.count)
    }

    private var recentUsed: [RecentWeek] {
        guard let first = touchedWeeks.min() else { return [] }
        return Array(recentWeeks.filter { $0.start < first }.sorted { $0.start < $1.start }
            .suffix(Self.recentWeekCount))
    }

    private func weekTable() -> JSONValue {
        let mean = recentMean
        var grouped: [Date: [Day]] = [:]
        for day in days { grouped[weekStart(day.date), default: []].append(day) }
        let rows: [[JSONValue]] = touchedWeeks.sorted().map { start in
            let week = grouped[start] ?? []
            let strength = week.filter { !$0.isRide }.compactMap(\.load).reduce(0, +)
            let ride = week.filter(\.isRide).compactMap(\.load).reduce(0, +)
            let total = strength + ride
            var change: JSONValue = .null
            if let mean, mean > 0 { change = .integer(Int(((total / mean - 1) * 100).rounded())) }
            return [
                .string(ExchangeDates.day(start, calendar: calendar)),
                .text(Self.unique(week.compactMap(\.week)).joined(separator: ", ").nonEmpty),
                .integer(week.count),
                .integer(Set(week.filter(\.isHard).map(\.date)).count),
                .integer(Set(week.filter(\.isHeavyLift).map(\.date)).count),
                .integer(max(0, 7 - Set(week.map(\.date)).count)),
                Self.load(strength), Self.load(ride), Self.load(total), change
            ]
        }
        return ExchangeQueries.table(columns: Self.weekColumns, rows: rows)
    }

    private func recentLoad() -> JSONValue {
        let weeks = recentUsed
        guard let first = weeks.first, let last = weeks.last, let mean = recentMean else { return .null }
        return .object([
            "weeks": .integer(weeks.count),
            "from": .string(ExchangeDates.day(first.start, calendar: calendar)),
            "to": .string(ExchangeDates.day(last.start, calendar: calendar)),
            "meanLoad": Self.load(mean)
        ])
    }

    // MARK: - Days

    private func dayTable() -> JSONValue {
        let rows: [[JSONValue]] = days.filter { $0.source == .plan }.map { day in
            var hard: String?
            if !day.heavyLegs.isEmpty {
                hard = "legs"
            } else if day.isHardRide {
                hard = "ride"
            } else if day.isLongRide {
                hard = "long"
            }
            return [
                .text(day.week), .string(ExchangeDates.day(day.date, calendar: calendar)),
                .string(day.isRide ? "ride" : "strength"), .string(day.name),
                day.isRide ? .null : .integer(day.sets), day.isRide ? .null : .integer(day.hardSets),
                .decimal(day.minutes?.rounded()), day.load.map(Self.load) ?? .null, .text(hard),
                day.isHeavyLift ? .integer(1) : .null
            ]
        }
        guard !rows.isEmpty else { return .null }
        return ExchangeQueries.table(columns: Self.dayColumns, rows: rows)
    }

    /// Heavy legs and a hard ride on the same day or one day apart, at least one of them written by
    /// the plan; null without such a pair.
    private func pairTable() -> JSONValue {
        var rows: [[JSONValue]] = []
        for legs in days where !legs.heavyLegs.isEmpty {
            for ride in days where ride.isHardRide && (legs.source == .plan || ride.source == .plan) {
                guard let gap = calendar.dateComponents([.day], from: legs.date, to: ride.date).day,
                      abs(gap) <= 1 else { continue }
                rows.append([
                    .string(ExchangeDates.day(legs.date, calendar: calendar)),
                    .string(legs.heavyLegs.joined(separator: ", ")), .string(legs.source.rawValue),
                    .string(ExchangeDates.day(ride.date, calendar: calendar)), .string(ride.name),
                    .string(ride.source.rawValue), .integer(gap)
                ])
            }
        }
        guard !rows.isEmpty else { return .null }
        return ExchangeQueries.table(columns: Self.pairColumns, rows: rows)
    }

    private func since(_ date: Date?) -> JSONValue {
        guard let date else { return .null }
        let start = calendar.startOfDay(for: date)
        return .object([
            "date": .string(ExchangeDates.day(start, calendar: calendar)),
            "daysBefore": .integer(calendar.dateComponents([.day], from: start, to: firstDay).day)
        ])
    }

    // MARK: - Helpers

    /// A load with one decimal.
    static func load(_ value: Double) -> JSONValue {
        .decimal((value * 10).rounded() / 10)
    }

    static func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }
}

extension String {
    /// nil for an empty string.
    var nonEmpty: String? { isEmpty ? nil : self }
}
