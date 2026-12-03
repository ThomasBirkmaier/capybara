import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #631: the power profile over time — the history's entries, the values of a day (entered,
/// ridden with, estimated, oldest known), the LTHR zones and their use in the training load.
@Suite("PowerProfileTimeline")
@MainActor
struct PowerProfileTimelineTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// 2020-01-01 00:00 UTC plus `day` days and `hour` hours.
    private func date(_ day: Int, hour: Double = 10) -> Date {
        Date(timeIntervalSince1970: 1_577_836_800 + Double(day) * 86_400 + hour * 3_600)
    }

    private func entry(_ day: Int, _ values: PowerProfile) -> PowerProfileHistory.Entry {
        PowerProfileHistory.Entry(validFrom: date(day, hour: 0), values: values)
    }

    // MARK: - History

    @Test("Without a stored history the entered profile is one entry from its test day")
    func sr_08cbd5e3_ak_j8st_seeded() throws {
        let profile = PowerProfile(thresholdWatts: 250, maxHeartRate: 188, testedAt: date(10))
        let history = PowerProfileHistory.seeded(from: profile, since: date(0), calendar: calendar)
        let only = try #require(history.entries.first)
        #expect(history.entries.count == 1)
        #expect(only.validFrom == date(10, hour: 0))
        #expect(only.values.testedAt == nil)
        #expect(only.values.value(.threshold) == 250)
        let untested = PowerProfileHistory.seeded(from: PowerProfile(thresholdWatts: 250), since: date(3))
        #expect(untested.entries.first?.validFrom == date(3))
        #expect(PowerProfileHistory.seeded(from: nil, since: date(0)).entries.isEmpty)
    }

    @Test("Saving records the profile from its test day; the same day is replaced, no change adds nothing")
    func sr_08cbd5e3_ak_j8st_recording() {
        let first = PowerProfile(thresholdWatts: 250, testedAt: date(10))
        var history = PowerProfileHistory().recording(first, previous: nil, calendar: calendar)
        #expect(history.entries.count == 1)
        #expect(history.recording(first, previous: first, calendar: calendar) == history)

        var corrected = first
        corrected.thresholdWatts = 255
        history = history.recording(corrected, previous: first, calendar: calendar)
        #expect(history.entries.count == 1)
        #expect(history.entries.first?.values.value(.threshold) == 255)

        var retested = corrected
        retested.thresholdWatts = 265
        retested.testedAt = date(40)
        history = history.recording(retested, previous: corrected, calendar: calendar)
        #expect(history.entries.map(\.validFrom) == [date(10, hour: 0), date(40, hour: 0)])
    }

    @Test("Earlier values merge into their day and only change what they hold")
    func sr_08cbd5e3_ak_p11h_adding() {
        var history = PowerProfileHistory(entries: [entry(100, PowerProfile(thresholdWatts: 260, maxHeartRate: 190))])
        history = history.adding(PowerProfile(thresholdWatts: 240), from: date(20, hour: 0), calendar: calendar)
        history = history.adding(PowerProfile(maxHeartRate: 192), from: date(20, hour: 12), calendar: calendar)
        #expect(history.entries.count == 2)
        let earlier = history.entries[0]
        #expect(earlier.validFrom == date(20, hour: 0))
        #expect(earlier.values.value(.threshold) == 240)
        #expect(earlier.values.value(.maxHeartRate) == 192)
        #expect(history.adding(PowerProfile(), from: date(30), calendar: calendar) == history)
        #expect(history.removing(earlier.id).entries.count == 1)
    }

    @Test("The list shows what an entry changes against the one before")
    func sr_08cbd5e3_ak_p11h_changes() {
        let history = PowerProfileHistory(entries: [
            entry(10, PowerProfile(thresholdWatts: 250, maxHeartRate: 188)),
            entry(40, PowerProfile(thresholdWatts: 260, maxHeartRate: 188))
        ])
        let changes = history.changes(in: history.entries[1])
        #expect(changes.map(\.value) == [.threshold])
        #expect(changes.map(\.amount) == [260])
        #expect(history.changes(in: history.entries[0]).count == 2)
    }

    @Test("The history survives the round trip through JSON")
    func sr_08cbd5e3_ak_p11h_codable() throws {
        let history = PowerProfileHistory(entries: [
            entry(40, PowerProfile(thresholdWatts: 260, thresholdHeartRate: 172)),
            entry(10, PowerProfile(thresholdWatts: 250))
        ])
        let decoded = try JSONDecoder().decode(PowerProfileHistory.self, from: JSONEncoder().encode(history))
        #expect(decoded == history)
        #expect(decoded.entries.first?.validFrom == date(10, hour: 0))
        let old = try JSONDecoder().decode(PowerProfile.self, from: Data(#"{"thresholdWatts":250}"#.utf8))
        #expect(old.thresholdHeartRate == nil)
    }

    // MARK: - Values of a day

    @Test("The newest entry or ride start applies; the oldest value is the last resort")
    func sr_08cbd5e3_ak_sxfk_knownValues() {
        let timeline = PowerProfileTimeline(
            history: PowerProfileHistory(entries: [entry(100, PowerProfile(thresholdWatts: 260))]),
            rideStarts: [
                .init(date: date(50), values: PowerProfile(thresholdWatts: 240)),
                .init(date: date(120), values: PowerProfile(thresholdWatts: 250))
            ],
            evidence: [], current: PowerProfile(thresholdWatts: 270), calendar: calendar
        )
        #expect(timeline.profile(at: date(110)).profile.value(.threshold) == 260)
        #expect(timeline.profile(at: date(130)).profile.value(.threshold) == 250)  // the newer start
        #expect(timeline.profile(at: date(60)).profile.value(.threshold) == 240)
        #expect(!timeline.profile(at: date(60)).isEstimated(.threshold))
        let before = timeline.profile(at: date(10))
        #expect(before.profile.value(.threshold) == 240)                         // oldest known
        #expect(before.isEstimated(.threshold))
        #expect(before.isBorrowed(.threshold))
    }

    @Test("Today's profile applies from its test day; a value cleared there is gone from then on")
    func sr_08cbd5e3_ak_sxfk_currentProfile() {
        let timeline = PowerProfileTimeline(
            history: PowerProfileHistory(entries: [entry(10, PowerProfile(thresholdWatts: 250, maxHeartRate: 190))]),
            rideStarts: [.init(date: date(20), values: PowerProfile(thresholdWatts: 255, maxHeartRate: 190))],
            evidence: [], current: PowerProfile(thresholdWatts: 280), currentSince: date(10, hour: 0),
            calendar: calendar
        )
        // The ride's start is newer than the test day: what the app really used then.
        #expect(timeline.profile(at: date(30)).profile.value(.threshold) == 255)
        #expect(timeline.profile(at: date(30)).profile.value(.maxHeartRate) == 190)
        let later = PowerProfileTimeline(
            history: PowerProfileHistory(entries: [entry(10, PowerProfile(thresholdWatts: 250, maxHeartRate: 190))]),
            rideStarts: [], evidence: [], current: PowerProfile(thresholdWatts: 280),
            currentSince: date(40, hour: 0), calendar: calendar
        )
        #expect(later.profile(at: date(50)).profile.value(.threshold) == 280)
        #expect(later.profile(at: date(50)).profile.value(.maxHeartRate) == nil)
        #expect(later.profile(at: date(20)).profile.value(.maxHeartRate) == 190)
    }

    @Test("Over time: the estimate on every ride's day and the entered values")
    func sr_08cbd5e3_ak_ywkn_overTime() {
        let evidence = (0..<4).map {
            PowerProfileTimeline.Evidence(date: date($0 * 10), twentyMinutePower: 200 + $0 * 10, fiveMinutePower: 300)
        }
        let timeline = PowerProfileTimeline(
            history: PowerProfileHistory(entries: [
                entry(5, PowerProfile(thresholdWatts: 250)), entry(25, PowerProfile(thresholdWatts: 250)),
                entry(35, PowerProfile(thresholdWatts: 260))
            ]),
            rideStarts: [], evidence: evidence, current: PowerProfile(thresholdWatts: 270),
            currentSince: date(45, hour: 0), calendar: calendar
        )
        #expect(timeline.estimates(of: .threshold).map(\.amount) == [209, 219])   // 95 % of 220, 230 W
        #expect(timeline.estimates(of: .map).map(\.amount) == [300, 300])
        #expect(timeline.enteredValues(of: .threshold).map(\.amount) == [250, 260, 270])
        #expect(timeline.enteredValues(of: .threshold).last?.date == date(45, hour: 0))
    }

    @Test("A ride from before the first entry is estimated from the rides of its time")
    func sr_08cbd5e3_ak_ywkn_estimates() {
        let evidence = [
            PowerProfileTimeline.Evidence(date: date(5), twentyMinutePower: 220, twentyMinuteHeartRate: 170, maxHeartRate: 180),
            PowerProfileTimeline.Evidence(date: date(20), twentyMinutePower: 200, twentyMinuteHeartRate: 160),
            PowerProfileTimeline.Evidence(date: date(40), twentyMinutePower: 210, twentyMinuteHeartRate: 165, maxHeartRate: 192),
            // More than 90 days before the rides asked about: its FTP fades (issue #746), and it
            // counts as a hard ride of the year before for the LTHR (issue #743).
            PowerProfileTimeline.Evidence(date: date(-100), twentyMinutePower: 400, twentyMinuteHeartRate: 190)
        ]
        let timeline = PowerProfileTimeline(
            history: PowerProfileHistory(entries: [entry(1_000, PowerProfile(thresholdWatts: 300))]),
            rideStarts: [], evidence: evidence,
            current: PowerProfile(thresholdWatts: 300, maxHeartRate: 185, thresholdHeartRate: 175),
            calendar: calendar
        )
        let resolved = timeline.profile(at: date(60))
        #expect(resolved.profile.value(.threshold) == 361)                       // 95 % of 400, 160 days old: 5 % off
        #expect(resolved.profile.value(.thresholdHeartRate) == 181)              // 95 % of 190
        #expect(resolved.profile.value(.maxHeartRate) == 192)                    // highest of 2020
        #expect(resolved.estimated == [.threshold, .thresholdHeartRate, .maxHeartRate])
        #expect(resolved.heartRateZoneValue == .thresholdHeartRate)
        // Two rides in the year are too few: the oldest known value instead.
        let early = timeline.profile(at: date(19))
        #expect(early.profile.value(.threshold) == 300)
        #expect(early.isEstimated(.threshold))
    }

    @Test("The LTHR counts only while today's profile has one")
    func sr_fc6b9058_ak_sj3t_thresholdHeartRateChoice() {
        let evidence = (0..<3).map {
            PowerProfileTimeline.Evidence(date: date($0 * 10), twentyMinuteHeartRate: 170)
        }
        let without = PowerProfileTimeline(
            history: PowerProfileHistory(), rideStarts: [], evidence: evidence,
            current: PowerProfile(maxHeartRate: 190), calendar: calendar
        )
        #expect(without.profile(at: date(30)).profile.value(.thresholdHeartRate) == nil)
        #expect(without.profile(at: date(30)).heartRateZoneValue == .maxHeartRate)
        let started = without.profile(startedWith: PowerProfile(thresholdHeartRate: 168), at: date(30))
        #expect(started.profile.value(.thresholdHeartRate) == nil)
    }

    /// Issue #743: an FTP of 200 W from day 0, an LTHR entered later (day 1000), one hard ride
    /// (195 W, 172 bpm) on day 10, easy rides after it, one of them with a high heart rate.
    private func easyWeeksTimeline(hardHeartRate: Int = 172, currentSince: Int = 1_000) -> PowerProfileTimeline {
        var evidence = [
            PowerProfileTimeline.Evidence(date: date(10), twentyMinutePower: 195, twentyMinuteHeartRate: hardHeartRate)
        ]
        evidence += stride(from: 20, through: 200, by: 10).map {
            PowerProfileTimeline.Evidence(
                date: date($0), twentyMinutePower: 120, twentyMinuteHeartRate: $0 == 50 ? 185 : 140
            )
        }
        return PowerProfileTimeline(
            history: PowerProfileHistory(entries: [entry(0, PowerProfile(thresholdWatts: 200))]),
            rideStarts: [], evidence: evidence,
            current: PowerProfile(thresholdWatts: 200, maxHeartRate: 185, thresholdHeartRate: 170),
            currentSince: date(currentSince, hour: 0), calendar: calendar
        )
    }

    @Test("Issues #743, #756, #758: easy weeks keep the LTHR of the last hard ride; it fades a beat a year after one")
    func sr_fc6b9058_ak_ssb7_thresholdHeartRateFromHardRides() {
        let timeline = easyWeeksTimeline(currentSince: 3_000)
        // 95 % of 172 (163.4); neither the easy rides (140 bpm) nor the easy one at 185 bpm count.
        let resolved = timeline.profile(at: date(150))
        #expect(resolved.profile.value(.thresholdHeartRate) == 163)
        #expect(resolved.isEstimated(.thresholdHeartRate))
        #expect(!resolved.isBorrowed(.thresholdHeartRate))
        let curve = timeline.estimates(of: .thresholdHeartRate)
        #expect(curve.count == 20)
        #expect(curve.allSatisfy { $0.amount == 163 })
        // A year after the hard ride it still holds, then loses a beat over the second year.
        let yearLater = timeline.profile(at: date(380))
        #expect(yearLater.profile.value(.thresholdHeartRate) == 163)
        #expect(!yearLater.isBorrowed(.thresholdHeartRate))
        #expect(timeline.profile(at: date(739)).profile.value(.thresholdHeartRate) == 162)   // 163.4 − 364/365
        // Issue #758: two years after it no cliff, it goes on sinking a beat a year.
        let twoYears = timeline.profile(at: date(741))
        #expect(twoYears.profile.value(.thresholdHeartRate) == 162)
        #expect(!twoYears.isBorrowed(.thresholdHeartRate))
        #expect(timeline.profile(at: date(1_835)).profile.value(.thresholdHeartRate) == 159)  // 163.4 − 4
        // Five years after it: today's value, borrowed.
        let later = timeline.profile(at: date(1_837))
        #expect(later.profile.value(.thresholdHeartRate) == 170)
        #expect(later.isBorrowed(.thresholdHeartRate))
    }

    @Test("Issue #756: a newer, lower hard ride doesn't lower the LTHR; a higher one raises it at once")
    func sr_fc6b9058_ak_ssb7_thresholdHeartRateHeldAgainstLowerRides() {
        let timeline = PowerProfileTimeline(
            history: PowerProfileHistory(entries: [entry(0, PowerProfile(thresholdWatts: 200))]),
            rideStarts: [],
            evidence: [
                .init(date: date(10), twentyMinutePower: 210, twentyMinuteHeartRate: 172),
                // Hard against the FTP, but not all-out: 164 bpm.
                .init(date: date(420), twentyMinutePower: 195, twentyMinuteHeartRate: 164),
                .init(date: date(600), twentyMinutePower: 212, twentyMinuteHeartRate: 175)
            ],
            current: PowerProfile(thresholdWatts: 200, maxHeartRate: 185, thresholdHeartRate: 170),
            currentSince: date(1_000, hour: 0), calendar: calendar
        )
        // Day 450: 163.4 − 75/365 of the first ride, not 156 of the second.
        #expect(timeline.profile(at: date(450)).profile.value(.thresholdHeartRate) == 163)
        let learned = timeline.hardRideThresholdHeartRate(at: date(450))
        #expect(learned?.date == date(10))
        // Day 600: 95 % of 175.
        #expect(timeline.profile(at: date(600)).profile.value(.thresholdHeartRate) == 166)
        #expect(PowerProfileTimeline.thresholdHeartRateFade(ageDays: 365) == 0)
        #expect(PowerProfileTimeline.thresholdHeartRateFade(ageDays: 730) == 1)
    }

    @Test("Issue #743: an LTHR below 85 % of the day's maximum doesn't count")
    func sr_fc6b9058_ak_ssb7_thresholdHeartRateGuard() {
        // 95 % of 150 is 143, below 85 % of 185 (157).
        let resolved = easyWeeksTimeline(hardHeartRate: 150).profile(at: date(150))
        #expect(resolved.profile.value(.thresholdHeartRate) == 170)
        #expect(resolved.isBorrowed(.thresholdHeartRate))
    }

    @Test("Issues #743, #746: the rides of the span around a day give that day's profile")
    func sr_a79c4d45_ak_kpq3_evidenceSpanSuffices() {
        var evidence = (-100..<100).map {
            PowerProfileTimeline.Evidence(
                date: date($0 * 10), twentyMinutePower: 180 + ($0 * 7) % 40,
                twentyMinuteHeartRate: 150 + ($0 * 3) % 25, maxHeartRate: 175 + $0 % 10,
                fiveMinutePower: 240 + ($0 * 11) % 50
            )
        }
        // 600 days before day 380: a strong ride whose held FTP decides which rides of the year
        // before day 380 count as hard; 700 days before: the highest maximum heart rate, faded by
        // 335/365 of a beat (issue #758).
        evidence.append(.init(date: date(-220, hour: 12), twentyMinutePower: 260, fiveMinutePower: 330))
        evidence.append(.init(date: date(-320, hour: 12), maxHeartRate: 189))
        func timeline(_ rides: [PowerProfileTimeline.Evidence]) -> PowerProfileTimeline {
            PowerProfileTimeline(
                history: PowerProfileHistory(), rideStarts: [], evidence: rides,
                current: PowerProfile(thresholdWatts: 200, maxHeartRate: 185, thresholdHeartRate: 170),
                currentSince: date(2_000, hour: 0), calendar: calendar
            )
        }
        let all = timeline(evidence)
        #expect(all.profile(at: date(380)).profile.value(.maxHeartRate) == 188)
        #expect(!all.profile(at: date(380)).isBorrowed(.thresholdHeartRate))
        for day in [date(30), date(380), date(700, hour: 3)] {
            let span = PowerProfileTimeline.evidenceSpan(around: day, calendar: calendar)
            let full = all.profile(at: day)
            #expect(full.profile.value(.thresholdHeartRate) != nil)
            #expect(full.isEstimated(.threshold) && !full.isBorrowed(.threshold))
            #expect(timeline(evidence.filter { span.contains($0.date) }).profile(at: day) == full)
        }
    }

    // MARK: - Issue #746: estimates held through easy phases

    /// Two easy rides, a test ride at 221 W (172 bpm) on day 0, then eight months of weekly easy
    /// rides at 130–150 W with a higher 20-minute heart rate (175 bpm); no FTP entered for that time.
    private func easyPhaseEvidence() -> [PowerProfileTimeline.Evidence] {
        var evidence = [
            PowerProfileTimeline.Evidence(date: date(-2), twentyMinutePower: 140),
            PowerProfileTimeline.Evidence(date: date(-1), twentyMinutePower: 140),
            PowerProfileTimeline.Evidence(date: date(0), twentyMinutePower: 221, twentyMinuteHeartRate: 172)
        ]
        evidence += stride(from: 7, to: 245, by: 7).map {
            PowerProfileTimeline.Evidence(date: date($0), twentyMinutePower: 130 + $0 % 21, twentyMinuteHeartRate: 175)
        }
        return evidence
    }

    private func easyPhaseTimeline(_ evidence: [PowerProfileTimeline.Evidence]) -> PowerProfileTimeline {
        PowerProfileTimeline(
            history: PowerProfileHistory(), rideStarts: [], evidence: evidence,
            current: PowerProfile(thresholdWatts: 250, maxHeartRate: 185, thresholdHeartRate: 170),
            currentSince: date(1_000, hour: 0), calendar: calendar
        )
    }

    @Test("Issue #746: an easy phase keeps the FTP of the test, fading slowly, and no easy ride is hard")
    func sr_a79c4d45_ak_mtbd_easyPhaseHoldsTheTest() throws {
        let evidence = easyPhaseEvidence()
        let timeline = easyPhaseTimeline(evidence)
        var previous: Int?
        for ride in evidence.dropFirst(2) {
            let resolved = timeline.profile(at: ride.date)
            let watts = try #require(resolved.profile.value(.threshold))
            #expect(resolved.isEstimated(.threshold) && !resolved.isBorrowed(.threshold))
            let age = ride.date.timeIntervalSince(date(0)) / 86_400
            let fade = age <= 90 ? 1 : max(0.9, 1 - 0.005 * (age - 90) / 7)
            #expect(watts >= Int((0.95 * 221 * fade).rounded()))
            if let previous {
                #expect(Double(previous - watts) <= 0.01 * Double(previous) + 0.5)
            }
            previous = watts
            // The test ride alone is hard: an easy ride at 175 bpm would raise the LTHR above 163.
            let learned = try #require(timeline.hardRideThresholdHeartRate(at: ride.date))
            #expect(learned.date == date(0))
            #expect(learned.heartRate == 163)                                      // 95 % of 172
            #expect(resolved.profile.value(.thresholdHeartRate) == 163)
        }
        // The chart shows the same held curve.
        let curve = timeline.estimates(of: .threshold)
        #expect(curve.first?.amount == 210)                                        // 95 % of 221
        #expect(curve.allSatisfy { $0.amount >= 175 })
    }

    @Test("Issue #746: a new best effort raises the estimate on its own day")
    func sr_a79c4d45_ak_mtbd_newBestRaisesTheEstimate() {
        var evidence = easyPhaseEvidence()
        evidence.append(.init(date: date(120, hour: 18), twentyMinutePower: 240))
        let timeline = easyPhaseTimeline(evidence)
        let before = timeline.profile(at: date(120, hour: 17)).profile.value(.threshold) ?? 0
        #expect(before < 210)
        #expect(timeline.profile(at: date(120, hour: 18)).profile.value(.threshold) == 228)   // 95 % of 240
    }

    @Test("Issues #746, #758: an estimate fades after 90 days to 90 % for the year, then on; the floor keeps 90")
    func sr_a79c4d45_ak_mtbd_heldForAYear() {
        let evidence = (0..<3).map { PowerProfileTimeline.Evidence(date: date($0), twentyMinutePower: 300) }
        let timeline = PowerProfileTimeline(
            history: PowerProfileHistory(), rideStarts: [], evidence: evidence,
            current: PowerProfile(thresholdWatts: 250), currentSince: date(1_000, hour: 0), calendar: calendar
        )
        #expect(timeline.profile(at: date(91)).profile.value(.threshold) == 285)   // the newest 89 days old
        // The newest ride 160 days old: 70 days past the 90 at 0.5 % a week.
        let fade = 1 - 0.005 * 70 / 7
        #expect(timeline.profile(at: date(162)).profile.value(.threshold) == Int((0.95 * 300 * fade).rounded()))
        // Issue #758: from 90 % on it holds for the year (256.5 W), then fades on from there.
        func held(_ age: Double) -> Int { Int((0.95 * 300 * PowerProfileTimeline.fade(ageDays: age)).rounded()) }
        #expect(PowerProfileTimeline.fade(ageDays: 298) == 0.9)
        #expect(PowerProfileTimeline.fade(ageDays: 364) == 0.9)
        #expect(abs(PowerProfileTimeline.fade(ageDays: 398) - (0.9 - 0.005 * 33 / 7)) < 1e-12)
        #expect(timeline.profile(at: date(300)).profile.value(.threshold) == held(298))
        #expect(timeline.profile(at: date(366)).profile.value(.threshold) == held(364))
        let faded = timeline.profile(at: date(400))
        #expect(faded.profile.value(.threshold) == 250)                                 // 0.95 × 300 × 0.876
        #expect(!faded.isBorrowed(.threshold))
        #expect(timeline.profile(at: date(729)).profile.value(.threshold) == 183)       // 0.95 × 300 × 0.641
        // Fewer than three rides with the figure in the 730 days: borrowed.
        let late = timeline.profile(at: date(731))
        #expect(late.profile.value(.threshold) == 250)
        #expect(late.isBorrowed(.threshold))
        // The floor of the running estimate still needs the rides of the last 90 days.
        #expect(timeline.recentThresholdEstimate(at: date(89)) == 285)
        #expect(timeline.recentThresholdEstimate(at: date(91)) == nil)
    }

    @Test("Issues #746, #758: the maximum heart rate holds over a year change, then sinks a beat a year")
    func sr_a79c4d45_ak_f6kv_maxHeartRateOverYears() {
        // 2020-07-09: a held 183; from 2021-01-04 only easy rides, 150–160 bpm, weekly.
        var evidence = [PowerProfileTimeline.Evidence(date: date(190), maxHeartRate: 183)]
        evidence += (0..<120).map {
            PowerProfileTimeline.Evidence(date: date(369 + $0 * 7), maxHeartRate: 150 + $0 % 11)
        }
        let timeline = PowerProfileTimeline(
            history: PowerProfileHistory(), rideStarts: [], evidence: evidence,
            current: PowerProfile(thresholdWatts: 250), currentSince: date(3_000, hour: 0), calendar: calendar
        )
        let january = timeline.profile(at: date(375))                              // 2021-01-10
        #expect(january.profile.value(.maxHeartRate) == 183)
        #expect(january.isEstimated(.maxHeartRate) && !january.isBorrowed(.maxHeartRate))
        #expect(timeline.profile(at: date(588)).profile.value(.maxHeartRate) == 183)   // 2021-08-11
        // 2022-08-11: 763 days on, a beat less, not the easy rides' 160.
        #expect(timeline.profile(at: date(953)).profile.value(.maxHeartRate) == 182)
        #expect(timeline.profile(at: date(2_010)).profile.value(.maxHeartRate) == 179)
        // More than five years on: only the easy rides of the span, faded too.
        #expect(timeline.profile(at: date(2_020)).profile.value(.maxHeartRate) == 159)
    }

    @Test("A ride trained in Capybara keeps its start values; the rest comes from its day")
    func sr_08cbd5e3_ak_sxfk_startedWith() {
        let timeline = PowerProfileTimeline(
            history: PowerProfileHistory(entries: [entry(0, PowerProfile(maxHeartRate: 190, thresholdHeartRate: 170))]),
            rideStarts: [], evidence: [], current: PowerProfile(thresholdHeartRate: 172), calendar: calendar
        )
        let resolved = timeline.profile(startedWith: PowerProfile(thresholdWatts: 250), at: date(5))
        #expect(resolved.profile.value(.threshold) == 250)
        #expect(resolved.profile.value(.thresholdHeartRate) == 170)
        #expect(resolved.estimated.isEmpty)
    }

    @Test("The span an estimate reads covers the five years of hard rides, the FTP years before them and the year")
    func sr_a79c4d45_ak_kpq3_evidenceSpan() {
        let span = PowerProfileTimeline.evidenceSpan(around: date(30), calendar: calendar)
        #expect(span.start == date(-2_526))       // the five years of hard rides and the two FTP years before them
        #expect(span.end == date(366, hour: 0))   // 2020 is a leap year
    }

    // MARK: - Zones

    @Test("Heart-rate zones come from the LTHR when entered (Coggan), else the maximum")
    func sr_36fa9862_ak_yfdm_thresholdHeartRateZones() {
        let profile = PowerProfile(maxHeartRate: 200, thresholdHeartRate: 170)
        let zones = TrainingZones.heartRateZones(profile: profile)
        #expect(zones.count == 5)
        #expect(zones.map(\.lower) == [0, 117.3, 142.8, 161.5, 180.2])
        #expect(TrainingZones.heartRateZone(for: 181, profile: profile)?.number == 5)
        #expect(TrainingZones.heartRateZone(for: 165, profile: profile)?.number == 4)
        #expect(TrainingZones.heartRateZones(profile: PowerProfile(maxHeartRate: 200)).map(\.lower)
            == [0, 120, 140, 160, 180])
        #expect(TrainingZones.heartRateZones(profile: nil).isEmpty)
    }

    @Test("With an LTHR of 163 bpm, zones 2 to 5 start at 113, 137, 155 and 173 bpm (Coggan)")
    func sr_36fa9862_ak_fj8h_cogganZonesFromThreshold() {
        // #849: 69, 84, 95 and 106 % of 163 bpm are 112.47, 136.92, 154.85 and 172.78 bpm.
        let profile = PowerProfile(maxHeartRate: 183, thresholdHeartRate: 163)
        let cases: [(Double, Int)] = [
            (112, 1), (113, 2), (136, 2), (137, 3), (154, 3), (155, 4), (172, 4), (173, 5), (190, 5)
        ]
        for (bpm, zone) in cases {
            #expect(TrainingZones.heartRateZone(for: bpm, profile: profile)?.number == zone, "\(bpm) bpm")
        }
        // 140 bpm, upper zone 2 after Friel, is tempo after Coggan.
        #expect(TrainingZones.heartRateZone(for: 140, profile: profile)?.number == 3)
    }

    @Test("Heart-rate load against the LTHR when given")
    func sr_36fa9862_ak_yfdm_heartRateLoad() throws {
        let load = try #require(TrainingLoad.heartRateLoad(
            seconds: 3_600, averageHeartRate: 170, maxHeartRate: 200, thresholdHeartRate: 170
        ))
        #expect(abs(load - 100) < 0.0001)
        #expect(TrainingLoad.heartRateLoad(seconds: 3_600, averageHeartRate: 170, maxHeartRate: nil) == nil)
    }

    // MARK: - From the models

    @Test("The models' timeline: the profile's history, its rides' starts and an imported ride's series")
    func sr_08cbd5e3_ak_ywkn_fromModels() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let athlete = AthleteProfile()
        athlete.createdAt = date(500)
        athlete.powerProfile = PowerProfile(thresholdWatts: 300, maxHeartRate: 190, testedAt: date(400))
        context.insert(athlete)

        // Three imported rides around day 100: 20 minutes at 250 W and 170 bpm each.
        let points = (0..<1_300).map { second in
            ActivityPoint(time: date(0).addingTimeInterval(Double(second)), heartRate: 170, power: 250)
        }
        let data = try ActivitySeries(points: points, start: date(0)).encoded()
        var rides: [ExternalActivity] = []
        for day in [80, 90, 100] {
            let ride = ExternalActivity()
            ride.sport = .ride
            ride.startDate = date(day)
            ride.elapsedSeconds = 1_300
            ride.seriesData = data
            context.insert(ride)
            rides.append(ride)
        }
        let timeline = PowerProfileTimeline(
            profile: athlete, days: [], activities: rides, around: date(100), calendar: calendar
        )
        let resolved = timeline.profile(at: date(100))
        #expect(resolved.profile.value(.threshold) == 238)                       // 95 % of 250
        #expect(resolved.isEstimated(.threshold))
        #expect(resolved.profile.value(.maxHeartRate) == 170)
        #expect(timeline.profile(at: date(450)).profile.value(.threshold) == 300)

        // Saving a new profile keeps the old one in the history.
        athlete.savePowerProfile(
            PowerProfile(thresholdWatts: 310, maxHeartRate: 190, testedAt: date(600)), calendar: calendar
        )
        #expect(athlete.powerProfileHistory.entries.map { $0.values.value(.threshold) } == [300, 310])
        athlete.applyPowerProfileValue(
            .map, of: PowerProfile(mapWatts: 380, thresholdWatts: 310), from: date(610), calendar: calendar
        )
        #expect(athlete.powerProfileHistory.entries.last?.values == PowerProfile(mapWatts: 380))
        #expect(athlete.powerProfile?.value(.map) == 380)
    }

    @Test("The export carries the history and each imported ride's values of its day")
    func sr_08cbd5e3_ak_ywkn_export() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let athlete = AthleteProfile()
        athlete.createdAt = date(400)
        athlete.powerProfile = PowerProfile(thresholdWatts: 300, maxHeartRate: 190, testedAt: date(400))
        context.insert(athlete)
        let ride = ExternalActivity()
        ride.sport = .ride
        ride.startDate = date(10)
        ride.elapsedSeconds = 3_600
        context.insert(ride)

        let snapshot = InterchangeExportBuilder.build(
            profile: athlete, exercises: [], snapshots: [], blocks: [], activities: [ride],
            metadata: .init(exportedAt: date(500), appVersion: "1.0 (1)", unitPreference: .kg)
        )
        #expect(snapshot.profile.powerHistory?.map(\.thresholdWatts) == [300])
        let exported = try #require(snapshot.activities?.first)
        #expect(exported.thresholdWattsThen == 300)
        #expect(exported.estimatedThen == [.threshold, .maxHeartRate])

        let history = InterchangeCompactExport.history(from: snapshot, generation: 1)
        let columns = try #require(history.columns.activities)
        let row = try #require(history.activities?.first)
        #expect(row.count == columns.count)
        #expect(columns.firstIndex(of: "ftpThen").map { row[$0] } == .int(300))
        #expect(columns.firstIndex(of: "estimatedThen").map { row[$0] } == .string("threshold,maxHeartRate"))
    }
}
