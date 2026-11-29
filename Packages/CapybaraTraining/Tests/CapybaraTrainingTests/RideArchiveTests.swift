import Testing
import Foundation
@testable import CapybaraTraining

/// Thomas' own rides through the app (issue #666): every FIT, GPX or TCX file under
/// `CAPYBARA_RIDE_ARCHIVE` (the unpacked Strava archive, say) is analysed as an import and ridden
/// three times on the virtual trainer — in ERG with device faults (`RideReplay`), as a free ride
/// whose recording has to come to the ride's own figures, and as a free ride with pauses and
/// faults (`RideRecordingReplay`).
///
/// Runs only where the rides are, with `CAPYBARA_RIDE_ARCHIVE` set to their folder. The files
/// stay where they are; the report holds totals and, for a ride that fails, its number in the
/// sorted list of files — no names, dates or curves.
@Suite("RideArchive")
@MainActor
struct RideArchiveTests {
    static let reportName = "capybara-ride-archive.md"

    private struct Totals {
        var files = 0
        var notCycling = 0
        var unreadable = 0
        var withoutPower = 0
        var analysed = 0
        var erg = RideReplay.Outcome()
        var ergRides = 0
        var undisturbedRides = 0
        var undisturbedSeconds = 0
        var disturbedRides = 0
        var disturbedSeconds = 0
        var pauses = 0
        var disturbedFaults = 0
        var workDeviation = 0.0
        var weightedDeviation = 0.0
        var bestDeviation = 0.0
        var heartRateDeviation = 0.0
        var decouplingDeviation = 0.0
        var ergTook = Duration.zero
        var undisturbedTook = Duration.zero
        var disturbedTook = Duration.zero
        var problems: [String] = []
    }

    /// What must hold for the figures of any ride file, whatever is in it.
    static func analysisProblems(_ series: ActivitySeries) -> [String] {
        let summary = ActivityAnalysis.summarize(
            figures: ActivityAnalysis.Figures(elapsedSeconds: Double(series.count)), series: series, profile: nil
        )
        var problems: [String] = []
        // The best of a longer window can't beat a shorter one's: each longer window is made of
        // whole shorter ones.
        let bests = RideBests.windows.map { summary.bests.power(window: $0) }
        for (index, longer) in bests.enumerated().dropFirst() {
            if let longer, (bests[index - 1] ?? 0) < longer {
                problems.append("best over \(RideBests.windows[index]) s above the shorter window's")
            }
        }
        if let five = bests.first.flatMap({ $0 }), let peak = summary.maxPower, Double(five) > peak + 0.5 {
            problems.append("best 5 s \(five) W above the maximum \(peak) W")
        }
        if let weighted = summary.normalizedPower, let peak = summary.maxPower, weighted > peak + 0.5 {
            problems.append("weighted power \(weighted) W above the maximum \(peak) W")
        }
        let values = [
            summary.averagePower, summary.normalizedPower, summary.kilojoules, summary.decouplingPercent,
            summary.averageHeartRate, summary.averageCadence, summary.distanceMeters, summary.ascentMeters
        ]
        if values.contains(where: { $0.map { !$0.isFinite } == true }) {
            problems.append("a figure that is no number")
        }
        if summary.powerZoneSeconds.reduce(0, +) > series.count
            || summary.heartRateZoneSeconds.reduce(0, +) > series.count {
            problems.append("more seconds in the zones than the ride has")
        }
        // The history of a unit measures an imported ride as a recording (#627): the same bests.
        if series.count <= RideSamples.maxSeconds,
           RideBests.bests(RideSamples(activitySeries: series)) != summary.bests {
            problems.append("bests as a recording differ from the activity page's")
        }
        return problems
    }

    private static func percent(_ share: Double) -> String {
        String(format: "%.2f %%", share * 100)
    }

    private static func hours(_ seconds: Int) -> String {
        String(format: "%.1f h", Double(seconds) / 3_600)
    }

    private static func report(_ totals: Totals) -> String {
        let erg = totals.erg
        var lines = [
            "## Ride archive replay",
            "",
            "\(totals.files) files: \(totals.analysed) rides analysed, \(totals.notCycling) not cycling, "
                + "\(totals.unreadable) unreadable, \(totals.withoutPower) rides without power to replay.",
            "",
            "| Pass | Rides | Ridden | Took | What happened |",
            "| --- | --- | --- | --- | --- |",
            "| ERG with device faults | \(totals.ergRides) | \(hours(erg.seconds)) | \(totals.ergTook) | "
                + "\(erg.ergSeconds) s under a target, \(erg.pedalStops) pedal stops, \(erg.faults) faults; "
                + "unheld \(erg.unheld) s, over target \(erg.overTarget) s, stray commands \(erg.strayCommands) |",
            "| Free ride, undisturbed | \(totals.undisturbedRides) | \(hours(totals.undisturbedSeconds)) | "
                + "\(totals.undisturbedTook) | largest deviation of the recording from the ride: "
                + "work \(percent(totals.workDeviation)), weighted power \(percent(totals.weightedDeviation)), "
                + "bests \(percent(totals.bestDeviation)), "
                + "heart rate \(String(format: "%.1f", totals.heartRateDeviation)) bpm, "
                + "decoupling \(String(format: "%.2f", totals.decouplingDeviation)) points |",
            "| Free ride with pauses and faults | \(totals.disturbedRides) | \(hours(totals.disturbedSeconds)) | "
                + "\(totals.disturbedTook) | \(totals.pauses) pauses, \(totals.disturbedFaults) faults |",
            "",
            "### Problems",
            ""
        ]
        lines += totals.problems.isEmpty ? ["None."] : totals.problems.map { "- \($0)" }
        return lines.joined(separator: "\n") + "\n"
    }

    /// One ride through the three passes; `number` names it in the report and seeds its faults.
    private static func replay(_ series: ActivitySeries, number: Int, into totals: inout Totals) {
        let clock = ContinuousClock()
        let seed = UInt64(number)
        let length = min(series.power.count, RideReplay.limit)

        var erg: RideReplay.Outcome?
        totals.ergTook += clock.measure { erg = RideReplay.replay(series, seed: seed) }
        if let erg {
            totals.ergRides += 1
            RideReplayTests.add(erg, to: &totals.erg)
            if !erg.holds(length: length) { totals.problems.append("ride \(number), ERG: \(erg)") }
        }

        var undisturbed: RideRecordingReplay.Outcome?
        totals.undisturbedTook += clock.measure {
            undisturbed = RideRecordingReplay.replay(series, seed: seed, disturbed: false)
        }
        if let undisturbed {
            totals.undisturbedRides += 1
            totals.undisturbedSeconds += undisturbed.seconds
            totals.workDeviation = max(totals.workDeviation, undisturbed.workDeviation)
            totals.weightedDeviation = max(totals.weightedDeviation, undisturbed.weightedDeviation)
            totals.bestDeviation = max(totals.bestDeviation, undisturbed.bestDeviation)
            totals.heartRateDeviation = max(totals.heartRateDeviation, undisturbed.heartRateDeviation ?? 0)
            totals.decouplingDeviation = max(totals.decouplingDeviation, undisturbed.decouplingDeviation ?? 0)
            totals.problems += undisturbed.problems.map { "ride \(number), free: \($0)" }
        }

        var disturbed: RideRecordingReplay.Outcome?
        totals.disturbedTook += clock.measure {
            disturbed = RideRecordingReplay.replay(series, seed: seed, disturbed: true)
        }
        if let disturbed {
            totals.disturbedRides += 1
            totals.disturbedSeconds += disturbed.seconds
            totals.pauses += disturbed.pauses
            totals.disturbedFaults += disturbed.faults
            totals.problems += disturbed.problems.map { "ride \(number), free with pauses: \($0)" }
        }
    }

    @Test(
        "Recorded rides from CAPYBARA_RIDE_ARCHIVE: analysed, and ridden again in ERG and free",
        .enabled(if: ProcessInfo.processInfo.environment["CAPYBARA_RIDE_ARCHIVE"] != nil)
    )
    func sr_4e5d0012_ak_p9qc_recordedRides() throws {
        let directory = try #require(ProcessInfo.processInfo.environment["CAPYBARA_RIDE_ARCHIVE"])
        let root = URL(fileURLWithPath: directory)
        var files: [URL] = []
        if let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let url as URL in walker {
                if ActivityFileReader.format(ofFileNamed: url.lastPathComponent) != nil { files.append(url) }
            }
        }
        files.sort { $0.path < $1.path }

        var totals = Totals()
        totals.files = files.count
        for (index, url) in files.enumerated() {
            let number = index + 1
            guard let data = try? Data(contentsOf: url),
                  let activity = try? ActivityFileReader.read(data, fileName: url.lastPathComponent)
            else {
                totals.unreadable += 1
                continue
            }
            guard activity.sport.isCycling, let series = activity.seriesData.flatMap({ ActivitySeries(data: $0) })
            else {
                totals.notCycling += 1
                continue
            }
            totals.analysed += 1
            totals.problems += Self.analysisProblems(series).map { "ride \(number), analysis: \($0)" }
            let before = totals.ergRides + totals.undisturbedRides
            Self.replay(series, number: number, into: &totals)
            if totals.ergRides + totals.undisturbedRides == before { totals.withoutPower += 1 }
        }

        let report = Self.report(totals)
        print(report)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(Self.reportName)
        try report.write(to: file, atomically: true, encoding: .utf8)
        #expect(totals.undisturbedRides > 0)
        #expect(totals.problems.isEmpty, "\(totals.problems.joined(separator: "\n"))")
    }

    @Test("The checks of a ride file hold on a made-up ride")
    func sr_4e5d0012_ak_p9qc_analysisOfMadeUpRide() {
        let series = RideReplay.outdoorLike(seed: 3, minutes: 45)
        #expect(Self.analysisProblems(series) == [])
    }
}
