import Foundation

/// The `focus` section of the context file (issue #658): the newest focus (absent before the first
/// one) and, while it waits for its start day, the one in force (#1146); where each main lift and
/// the bike stand (now and best, so Claude never guesses a goal or floor); and the last 12 weeks' ride hours, rides and strength sessions (what the
/// weekly goals count). Small on purpose: the context file is read in every planning conversation.
/// Not in the history file. See `docs/interchange/export-v2.md` › "Focus".
nonisolated public struct InterchangeFocusSection: Codable, Equatable, Sendable {

    nonisolated public struct Current: Codable, Equatable, Sendable {
        public var appliedAt: Date
        public var createdBy: String?
        public var focus: AthleteFocus

        public init(appliedAt: Date, createdBy: String?, focus: AthleteFocus) {
            self.appliedAt = appliedAt
            self.createdBy = createdBy
            self.focus = focus
        }

        public var version: AthleteFocusHistory.Version {
            AthleteFocusHistory.Version(appliedAt: appliedAt, createdBy: createdBy, focus: focus)
        }
    }

    /// One main lift (kg, estimated 1RM) or the bike (W, best 20 minutes; `exerciseId` absent).
    nonisolated public struct Standing: Codable, Equatable, Sendable {
        public var exerciseId: UUID?
        public var name: String
        public var unit: String
        /// A lift with a running 1RM estimate (issue #708): the estimate, dated to its last
        /// measured day. The bike with a running FTP estimate from the heart rate (issue #748):
        /// its 20-minute equivalent, dated to the newest ride with a counted steady segment (or
        /// to the day a carried estimate comes from). Otherwise: the best of the last six weeks
        /// (strength without deload weeks), else the newest value.
        public var now: Double?
        public var nowDate: Date?
        /// False when `now` is older than six weeks; for the bike's estimate, when it is carried
        /// over a gap.
        public var nowRecent: Bool?
        /// Only when `now` is a running estimate: half the width of its spread (± kg, ± W) …
        public var nowBand: Double?
        /// … and the measured days of the last six weeks behind it (the bike: the rides behind
        /// the line from the heart rate).
        public var nowSessions: Int?
        /// The best of the last six weeks (strength without deload weeks); absent without one.
        public var recent: Double?
        public var recentDate: Date?
        /// A lift with a running estimate (issue #745): the estimate's highest state ever, dated
        /// to its day. Otherwise, and for the bike: the highest value ever.
        public var best: Double?
        public var bestDate: Date?
    }

    /// One week (Monday first), oldest first, the current week last.
    nonisolated public struct Week: Codable, Equatable, Sendable {
        public var start: Date
        public var rideHours: Double
        public var rides: Int
        public var strengthSessions: Int

        public var counts: FocusStanding.WeekCounts {
            FocusStanding.WeekCounts(
                start: start, rideSeconds: rideHours * 3_600, rideSessions: rides, strengthSessions: strengthSessions
            )
        }
    }

    /// The newest focus, Claude's latest word; with a `focus.from` still ahead it hasn't begun yet.
    public var current: Current?
    /// Issue #1146: the focus in force when it isn't `current` (while `current` waits for its start
    /// day); absent otherwise, and while none is in force yet.
    public var inForce: Current?
    public var standing: [Standing]
    public var weeks: [Week]

    public init(current: Current?, inForce: Current? = nil, standing: [Standing], weeks: [Week]) {
        self.current = current
        self.inForce = inForce
        self.standing = standing
        self.weeks = weeks
    }

    /// The section from the store's figures: `mainLifts` (id and name, in library order), their
    /// samples (`ProgressTrend.liftSamples`), every ride's best 20 minutes, the running FTP
    /// estimate (issue #748) and the training-load weeks. The bike appears once there is a ride
    /// with a 20-minute best or the focus names it.
    public static func make( // swiftlint:disable:this function_parameter_count
        current: AthleteFocusHistory.Version?, inForce: AthleteFocusHistory.Version? = nil,
        mainLifts: [(id: UUID, name: String)],
        liftSamples: [UUID: [ProgressTrend.Sample]], liftEstimates: [UUID: FocusStanding.Estimate] = [:],
        rides: [FocusStanding.RideMark], rideEstimate: FocusStanding.RideEstimate? = nil,
        weeks: [FocusStanding.WeekCounts], now: Date, calendar: Calendar
    ) -> InterchangeFocusSection {
        // Every main lift and the bike, whatever the focus says, so a first focus rests on figures.
        let all = AthleteFocus(
            lifts: mainLifts.map { AthleteFocus.LiftEntry(exerciseId: $0.id, stance: .maintain) },
            ride: rides.isEmpty && current?.focus.ride == nil ? nil : AthleteFocus.Entry(stance: .maintain)
        )
        let standing = FocusStanding.standing(
            focus: all, appliedAt: now, liftSamples: liftSamples, liftEstimates: liftEstimates,
            rides: rides, rideEstimate: rideEstimate, weeks: weeks, now: now, calendar: calendar
        )
        let names = Dictionary(mainLifts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        func entry(_ version: AthleteFocusHistory.Version) -> Current {
            Current(appliedAt: version.appliedAt, createdBy: version.createdBy, focus: version.focus)
        }
        return InterchangeFocusSection(
            current: current.map(entry),
            inForce: inForce.flatMap { $0.id == current?.id ? nil : entry($0) },
            standing: standing.items.map { item in
                let id = item.subject.liftID
                return Standing(
                    exerciseId: id, name: id.flatMap { names[$0] } ?? "Bike", unit: id == nil ? "W" : "kg",
                    now: item.current.map { rounded($0.value) }, nowDate: item.current?.date,
                    nowRecent: item.current == nil ? nil : item.currentIsRecent,
                    nowBand: item.currentBand.map { rounded($0) }, nowSessions: item.currentSessions,
                    recent: item.recent.map { rounded($0.value) }, recentDate: item.recent?.date,
                    best: item.best.map { rounded($0.value) }, bestDate: item.best?.date
                )
            },
            weeks: FocusStanding.lastWeeks(now: now, calendar: calendar, weeks: weeks).map { week in
                Week(
                    start: week.start, rideHours: rounded(week.rideSeconds / 3_600, decimals: 2),
                    rides: week.rideSessions, strengthSessions: week.strengthSessions
                )
            }
        )
    }

    /// Where the athlete stands against the current focus, from the section alone (the Claude
    /// extension has no store): the same rule as the app, with the section's values as samples.
    /// Nil without a focus.
    public func standingAgainstFocus(now: Date, calendar: Calendar) -> FocusStanding? {
        guard let current else { return nil }
        var samples: [UUID: [ProgressTrend.Sample]] = [:]
        var estimates: [UUID: FocusStanding.Estimate] = [:]
        var rides: [FocusStanding.RideMark] = []
        var rideEstimate: FocusStanding.RideEstimate?
        for entry in standing {
            // With an estimate, `now` and (since #745) a lift's `best` are no samples: they come
            // from the estimate, and the samples are only the recent value (and the bike's best,
            // which stays its highest 20 minutes, issue #748).
            let isEstimate = entry.nowBand != nil
            let bestFromEstimate = isEstimate && entry.exerciseId != nil
            let pairs: [(Double?, Date?)] = [
                isEstimate ? (nil, nil) : (entry.now, entry.nowDate), (entry.recent, entry.recentDate),
                bestFromEstimate ? (nil, nil) : (entry.best, entry.bestDate)
            ]
            let marks = pairs.compactMap { value, date in
                value.flatMap { value in date.map { ProgressTrend.Sample(date: $0, value: value) } }
            }
            if let id = entry.exerciseId, let value = entry.now, let band = entry.nowBand, let date = entry.nowDate {
                // Issue #745: the best is the estimate's highest state, as the section states it.
                let best = entry.best.flatMap { bestValue in
                    entry.bestDate.map { FocusStanding.Mark(value: bestValue, date: $0) }
                }
                estimates[id] = FocusStanding.Estimate(
                    value: value, band: band, sessions: entry.nowSessions ?? (entry.nowRecent == true ? 1 : 0),
                    lastMeasured: date, best: best
                )
            }
            if let id = entry.exerciseId {
                samples[id] = marks
            } else {
                rides = marks.map { FocusStanding.RideMark(date: $0.date, twentyMinutes: Int($0.value.rounded())) }
                if let value = entry.now, let band = entry.nowBand, let date = entry.nowDate {
                    // Issue #748: the bike's running FTP estimate as the section states it.
                    rideEstimate = FocusStanding.RideEstimate(
                        value: value, band: band, sessions: entry.nowSessions ?? 0, date: date,
                        isRecent: entry.nowRecent ?? true
                    )
                }
            }
        }
        return FocusStanding.standing(
            focus: current.focus, appliedAt: current.appliedAt, liftSamples: samples, liftEstimates: estimates,
            rides: rides, rideEstimate: rideEstimate, weeks: weeks.map(\.counts), now: now, calendar: calendar
        )
    }

    private static func rounded(_ value: Double, decimals: Int = 1) -> Double {
        let factor = pow(10, Double(decimals))
        return (value * factor).rounded() / factor
    }
}
