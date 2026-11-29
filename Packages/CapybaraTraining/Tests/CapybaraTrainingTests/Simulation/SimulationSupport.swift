import Foundation
@testable import CapybaraTraining

/// A small, seedable random source (SplitMix64), so a simulated year is the same on every run
/// and a failing week can be replayed with its seed (issue #660).
nonisolated struct SimulationRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// True with the given probability (0…1).
    mutating func chance(_ probability: Double) -> Bool {
        Double.random(in: 0..<1, using: &self) < probability
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        Int.random(in: range, using: &self)
    }

    mutating func pick<Element>(_ elements: [Element]) -> Element? {
        guard !elements.isEmpty else { return nil }
        return elements[Int.random(in: 0..<elements.count, using: &self)]
    }
}

/// The calendars of the simulated athlete: an iPhone in Germany. Europe/Berlin has both clock
/// changes; every date the simulation hands to the code goes through these, never `.current`.
nonisolated enum SimulationCalendar {
    static let timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt

    /// What `Calendar.current` is on that iPhone: Gregorian, Monday first.
    static let local: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "de_DE")
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }()

    /// `TrainingLoad.weekCalendar` with the athlete's time zone instead of the test machine's.
    static let weeks: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "de_DE")
        return calendar
    }()

    /// Local midnight of a calendar day.
    static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        local.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
    }

    /// `days` calendar days after `date` (wall-clock days, so a clock change keeps midnight).
    static func adding(days: Int, to date: Date) -> Date {
        local.date(byAdding: .day, value: days, to: date) ?? date
    }

    /// The given wall-clock time on the calendar day of `date`.
    static func at(_ hour: Int, _ minute: Int = 0, on date: Date) -> Date {
        local.date(bySettingHour: hour, minute: minute, second: 0, of: local.startOfDay(for: date)) ?? date
    }

    /// Whole calendar days from `start` to `end`.
    static func days(from start: Date, to end: Date) -> Int {
        local.dateComponents([.day], from: local.startOfDay(for: start), to: local.startOfDay(for: end)).day ?? 0
    }

    /// The date as a plan or export writes it: ISO 8601 with the offset valid on that day.
    static func iso(_ date: Date) -> String {
        InterchangeExportEncoder.formatDate(date, timeZone: timeZone)
    }
}

/// Wall-clock timings of one kind of work, collected over a run.
nonisolated struct SimulationTimings {
    private(set) var samples: [String: [Double]] = [:]
    private(set) var order: [String] = []
    /// The labels measured once per checkpoint of the report (`measureAtCheckpoint`).
    private(set) var checkpointLabels: Set<String> = []

    /// Runs `work` and files how long it took (in milliseconds) under `label`.
    mutating func measure<Result>(_ label: String, _ work: () throws -> Result) rethrows -> Result {
        let clock = ContinuousClock()
        let start = clock.now
        let result = try work()
        let elapsed = clock.now - start
        let milliseconds = Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
        if samples[label] == nil { order.append(label) }
        samples[label, default: []].append(milliseconds)
        return result
    }

    /// As `measure`, for work done once at every checkpoint of the report: its row shows that one
    /// sample. A median over the checkpoints would show the timing of an earlier year.
    mutating func measureAtCheckpoint<Result>(
        _ label: String, _ work: () throws -> Result
    ) rethrows -> Result {
        checkpointLabels.insert(label)
        return try measure(label, work)
    }

    /// The median of the newest samples of every label, in first-seen order; one sample alone
    /// says more about what else the Mac was doing than about the work. A label measured once
    /// per checkpoint shows its newest sample.
    var latest: [(label: String, milliseconds: Double)] {
        order.compactMap { label -> (label: String, milliseconds: Double)? in
            guard let all = samples[label], let last = all.last else { return nil }
            if checkpointLabels.contains(label) { return (label, last) }
            let newest = all.suffix(9).sorted()
            return (label, newest[newest.count / 2])
        }
    }

    func last(_ label: String) -> Double? { samples[label]?.last }
}
