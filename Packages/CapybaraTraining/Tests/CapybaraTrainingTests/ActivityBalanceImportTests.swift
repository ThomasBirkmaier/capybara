import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #593: the left/right balance of imported rides: read from FIT, kept in the series
/// (version 2, version 1 still read), shown like a ride in Capybara, and added to rides imported
/// before by importing their files again.
@MainActor
@Suite("ActivityBalanceImport")
struct ActivityBalanceImportTests {
    private let start = Date(timeIntervalSince1970: 1_748_757_600)

    // MARK: - FIT

    @Test("FIT's left_right_balance: the high bit marks the right leg, without it the side is read as left")
    func sr_99a1f0b0_ak_rrgx_fitBalanceValue() {
        #expect(FitActivityDecoder.leftShare(0x80 | 52) == 48)
        #expect(FitActivityDecoder.leftShare(47) == 47)
        #expect(FitActivityDecoder.leftShare(0x80 | 101) == nil)
        #expect(FitActivityDecoder.leftShare(0x80) == 100)
    }

    @Test("A ride's FIT file with a balance gives it to its points and the series")
    func sr_99a1f0b0_ak_rrgx_fitBalanceRead() throws {
        let startFit = UInt64(start.timeIntervalSince1970 - FitActivityDecoder.fitEpochOffset)
        var fit = FitFileFixture()
        fit.define(local: 0, global: 0, fields: [.init(0, 1, 0x00), .init(4, 4, 0x86)])
        fit.data(local: 0, [4, startFit])
        fit.define(local: 1, global: 12, fields: [.init(0, 1, 0x00), .init(1, 1, 0x00)])
        fit.data(local: 1, [2, 0])
        fit.define(
            local: 2, global: 20, fields: [.init(253, 4, 0x86), .init(7, 2, 0x84), .init(30, 1, 0x02)]
        )
        fit.data(local: 2, [startFit, 200, 0x80 | 51])
        fit.data(local: 2, [startFit + 1, 210, 0xFF])
        fit.data(local: 2, [startFit + 2, 220, 0x80 | 50])
        let data = fit.file()

        let content = try FitActivityDecoder.decode(data)
        #expect(content.points.map(\.balanceLeft) == [49, nil, 50])

        let parsed = try ActivityFileReader.read(data, fileName: "ride.fit")
        #expect(parsed.sport.isCycling)
        #expect(parsed.hasBalance)
        let series = try #require(parsed.seriesData.flatMap(ActivitySeries.init(data:)))
        #expect(series.balance == [490, nil, 500])
    }

    // MARK: - Series

    @Test("The series keeps the balance; a version-1 blob still reads, without one")
    func sr_315f414f_ak_my6y_seriesVersions() throws {
        let points = (0..<3).map { second in
            ActivityPoint(
                time: start.addingTimeInterval(TimeInterval(second)), power: 200,
                balanceLeft: second == 1 ? nil : 48.25
            )
        }
        let series = ActivitySeries(points: points, start: start)
        #expect(series.balance == [483, nil, 483])
        #expect(series.hasBalance)
        let data = try series.encoded()
        #expect(data.first == 2)
        #expect(ActivitySeries(data: data) == series)

        // Version 1: the same layout with eight columns.
        let legacy = try Self.versionOneBlob(power: [200, 210])
        let decoded = try #require(ActivitySeries(data: legacy))
        #expect(decoded.power == [200, 210])
        #expect(decoded.balance == [nil, nil])
        #expect(!decoded.hasBalance)
        // A version-1 series written again is version 2 and reads back the same.
        #expect(ActivitySeries(data: try decoded.encoded()) == decoded)
    }

    /// A blob as the app wrote it before #593: version byte 1, eight columns.
    private static func versionOneBlob(power: [Int]) throws -> Data {
        var payload = Data()
        func append(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { payload.append(contentsOf: $0) }
        }
        append(UInt32(power.count))
        append(0)
        for column in 0..<8 {
            for second in power.indices {
                append(column == 0 ? UInt32(power[second]) : UInt32(bitPattern: Int32.min))
            }
        }
        var data = Data([1])
        data.append(try (payload as NSData).compressed(using: .zlib) as Data)
        return data
    }

    @Test("An imported ride's balance is worked out like a ride in Capybara's")
    func sr_94bfc6e0_ak_zb48_summaryBalance() {
        let points = (0..<120).map { second in
            ActivityPoint(
                time: start.addingTimeInterval(TimeInterval(second)), power: second < 60 ? 100 : 300,
                balanceLeft: second < 60 ? 40 : 50
            )
        }
        let summary = ActivityAnalysis.summarize(
            figures: ActivityAnalysis.Figures(elapsedSeconds: 120),
            series: ActivitySeries(points: points, start: start), profile: nil
        )
        // Weighted by power: (100 × 40 + 300 × 50) / 400.
        #expect(summary.balanceLeft.map { abs($0 - 47.5) < 0.001 } == true)
        #expect(summary.balanceTrace.count == 12)
        #expect(summary.balanceTrace.first == 40)

        let without = ActivityAnalysis.summarize(
            figures: ActivityAnalysis.Figures(elapsedSeconds: 2),
            series: ActivitySeries(points: [ActivityPoint(time: start, power: 100)], start: start), profile: nil
        )
        #expect(without.balanceLeft == nil)
        #expect(without.balanceTrace.isEmpty)
    }

    // MARK: - Importing again

    private func parsed(externalID: String, hasBalance: Bool, seriesData: Data? = Data([2, 1])) -> ParsedActivity {
        ParsedActivity(
            source: .stravaArchive, fileFormat: .fit, sport: .ride, name: "", notes: "", start: start,
            elapsedSeconds: 3_600, movingSeconds: 3_500, distanceMeters: 30_000, ascentMeters: nil,
            averagePower: 190, maxPower: nil, averageHeartRate: nil, maxHeartRate: nil, averageCadence: nil,
            calories: nil, sourceFileName: "activities/1.fit.gz", externalID: externalID,
            seriesData: seriesData, hasBalance: hasBalance
        )
    }

    @Test("A duplicate with a balance is offered for an imported ride, never for a ride trained in Capybara")
    func sr_e4700df9_ak_ryjh_previewOffersRefresh() {
        let id = UUID()
        let known = [
            KnownActivity(start: start, durationSeconds: 3_600, externalID: "1", activityID: id),
            KnownActivity(start: start.addingTimeInterval(86_400), durationSeconds: 3_600)
        ]
        var trained = parsed(externalID: "", hasBalance: true)
        trained.start = start.addingTimeInterval(86_400)
        let preview = ActivityImport.preview(
            [parsed(externalID: "1", hasBalance: true), trained], known: known
        )
        #expect(preview.toImport.isEmpty)
        #expect(preview.duplicateCount == 2)
        #expect(preview.toRefresh == [ActivityRefresh(activityID: id, seriesData: Data([2, 1]))])
        #expect(preview.hasChanges)

        let plain = ActivityImport.preview([parsed(externalID: "1", hasBalance: false)], known: known)
        #expect(plain.toRefresh.isEmpty)
        #expect(!plain.hasChanges)
    }

    @Test("Importing again gives a ride without a balance its new series, in one save; one with a balance is left alone")
    func sr_e4700df9_ak_ryjh_refreshReplacesSeries() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let plainSeries = ActivitySeries(points: [ActivityPoint(time: start, power: 200)], start: start)
        let balancedSeries = ActivitySeries(
            points: [ActivityPoint(time: start, power: 200, balanceLeft: 49)], start: start
        )
        var old = parsed(externalID: "1", hasBalance: false, seriesData: try plainSeries.encoded())
        var done = parsed(externalID: "2", hasBalance: true, seriesData: try balancedSeries.encoded())
        done.start = start.addingTimeInterval(86_400)
        let stored = try ActivityImport.insert([old, done], into: context)
        let oldID = try #require(stored.first { $0.externalID == "1" }?.id)
        let doneID = try #require(stored.first { $0.externalID == "2" }?.id)

        let known = try ActivityImport.knownActivities(in: context)
        old.hasBalance = true
        old.seriesData = try balancedSeries.encoded()
        let preview = ActivityImport.preview([old, done], known: known)
        #expect(Set(preview.toRefresh.map(\.activityID)) == [oldID, doneID])
        let needed = try ActivityImport.neededRefreshes(preview.toRefresh, in: context)
        #expect(needed.map(\.activityID) == [oldID])

        try ActivityImport.insert([], refreshing: needed, into: context)
        let activities = try context.fetch(FetchDescriptor<ExternalActivity>())
        #expect(activities.count == 2)
        let refreshed = try #require(activities.first { $0.id == oldID })
        #expect(refreshed.series?.hasBalance == true)
        #expect(refreshed.averagePower == 190)
        #expect(try ActivityImport.neededRefreshes(preview.toRefresh, in: context).isEmpty)
    }
}
