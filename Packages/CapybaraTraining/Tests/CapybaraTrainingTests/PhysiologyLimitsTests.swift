import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #758: the estimates of a day may not fall faster than a body can. The limits from the
/// literature (docs/interchange/calculation-rules.md, "Limits from physiology"): FTP and MAP lose
/// at most about 0.5 % a week without training and keep 90 % of the best of the last year; the
/// LTHR and the maximum heart rate sink by about a beat a year. Each check walks every day of a
/// synthetic athlete's history, through a full stop and through months of easy rides only.
@Suite("Physiology limits")
@MainActor
struct PhysiologyLimitsTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// 2024-01-01 00:00 UTC plus `day` days and `hour` hours.
    private func date(_ day: Int, hour: Double = 10) -> Date {
        Date(timeIntervalSince1970: 1_704_067_200 + Double(day) * 86_400 + hour * 3_600)
    }

    /// Two weeks of hard rides (250 W for 20 minutes at 172 bpm, 300 W for 5 minutes, 185 bpm at
    /// most), then weekly easy rides (`easyRides`) or nothing at all.
    private func athlete(easyRides: Bool) -> PowerProfileTimeline {
        var evidence = stride(from: 0, through: 14, by: 2).map {
            PowerProfileTimeline.Evidence(
                date: date($0), twentyMinutePower: 250, twentyMinuteHeartRate: 172, maxHeartRate: 185,
                fiveMinutePower: 300
            )
        }
        if easyRides {
            evidence += stride(from: 21, through: 1_400, by: 7).map {
                PowerProfileTimeline.Evidence(
                    date: date($0), twentyMinutePower: 120, twentyMinuteHeartRate: 140, maxHeartRate: 152,
                    fiveMinutePower: 140
                )
            }
        }
        return PowerProfileTimeline(
            history: PowerProfileHistory(), rideStarts: [], evidence: evidence,
            current: PowerProfile(thresholdWatts: 240, maxHeartRate: 185, thresholdHeartRate: 165),
            currentSince: date(9_000, hour: 0), calendar: calendar
        )
    }

    /// The day's value of `value` while it is still estimated from the rides, not borrowed.
    private func series(_ timeline: PowerProfileTimeline, _ value: PowerProfile.Value, days: ClosedRange<Int>) -> [Int: Int] {
        var found: [Int: Int] = [:]
        for day in days {
            let resolved = timeline.profile(at: date(day, hour: 20))
            guard !resolved.isBorrowed(value), let amount = resolved.profile.value(value) else { continue }
            found[day] = amount
        }
        return found
    }

    @Test("FTP and MAP fall at most 0.5 % a week and keep 90 % of the best for a year", arguments: [false, true])
    func sr_a79c4d45_ak_tkb6_powerFallsSlowly(easyRides: Bool) throws {
        let timeline = athlete(easyRides: easyRides)
        for (value, best) in [(PowerProfile.Value.threshold, 0.95 * 250), (.map, 300.0)] {
            // Until the hard rides leave after two years, the end of what they prove.
            let days = series(timeline, value, days: 14...738)
            #expect(days.count == 725, "\(value) never borrowed")
            for (day, amount) in days {
                if let yesterday = days[day - 1] {
                    #expect(Double(yesterday - amount) <= 0.001 * Double(yesterday) + 1, "\(value) day \(day)")
                }
                if let weekAgo = days[day - 7] {
                    #expect(Double(weekAgo - amount) <= 0.005 * best + 1, "\(value) week to day \(day)")
                }
                if day <= 14 + PowerProfileTimeline.estimatePlateauDays {
                    #expect(Double(amount) >= 0.9 * best - 1, "\(value) plateau day \(day)")
                }
            }
        }
    }

    @Test("The LTHR and the maximum heart rate sink by about a beat a year", arguments: [false, true])
    func sr_a79c4d45_ak_f6kv_heartRateSinksSlowly(easyRides: Bool) throws {
        let timeline = athlete(easyRides: easyRides)
        for (value, start) in [(PowerProfile.Value.thresholdHeartRate, 163), (.maxHeartRate, 185)] {
            // Until the hard rides leave after five years.
            let days = series(timeline, value, days: 14...1_830)
            #expect(days.count == 1_817, "\(value) never borrowed")
            for (day, amount) in days {
                if let yesterday = days[day - 1] {
                    #expect(yesterday - amount <= 1, "\(value) day \(day)")
                }
                if let yearAgo = days[day - 365] {
                    #expect(yearAgo - amount <= 2, "\(value) year to day \(day)")
                }
                // Five years on, at most five beats down from the hard rides.
                #expect(amount >= start - 5, "\(value) day \(day)")
            }
        }
    }

    @Test("The running FTP estimate carried over a gap falls no faster than a day's estimate")
    func sr_a79c4d45_ak_tkb6_carriedEstimateFallsSlowly() throws {
        // Six rides on the line 60 + 0.5 × W up to day 45, then a two-year gap; from day 102 fewer
        // than five lie in the window, so the estimate of day 45 is carried.
        let rides = (0..<6).map { index in
            let day = Double(10 + index * 7)
            let offset: Double = index.isMultiple(of: 2) ? 4 : -4
            return ThresholdEstimate.Ride(date: date(Int(day)), segments: [
                SteadySegment(start: 0, seconds: 600, watts: 120, heartRate: 120 + offset),
                SteadySegment(start: 900, seconds: 600, watts: 190, heartRate: 155 + offset)
            ])
        }
        var previous: Int?
        for day in 102...(44 + ThresholdEstimate.maximumCarryDays) {
            let current = try #require(
                ThresholdEstimate.current(rides: rides, floorWatts: nil, thresholdHeartRate: 163, at: date(day, hour: 20))
            )
            #expect(current.carriedFrom != nil)
            if let previous {
                #expect(Double(previous - current.watts) <= 0.001 * Double(previous) + 1, "day \(day)")
            }
            previous = current.watts
        }
        let start = try #require(
            ThresholdEstimate.current(rides: rides, floorWatts: nil, thresholdHeartRate: 163, at: date(102))
        )
        let yearOn = try #require(
            ThresholdEstimate.current(rides: rides, floorWatts: nil, thresholdHeartRate: 163, at: date(45 + 365))
        )
        #expect(Double(yearOn.watts) >= 0.9 * Double(start.watts) - 1)
        #expect(ThresholdEstimate.current(rides: rides, floorWatts: nil, thresholdHeartRate: 163, at: date(776)) == nil)
    }
}
