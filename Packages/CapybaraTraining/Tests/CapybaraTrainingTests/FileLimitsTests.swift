import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #892 (review E3, E10, L30): files are read and unpacked only up to a size the phone can
/// hold, an activity gives a bounded number of points, and damaged files are refused rather than
/// ending the app.
@Suite("File limits")
struct FileLimitsTests {

    @Test("A file over its limit is refused with the limit named, before it is loaded")
    func sr_950c3fb8_ak_q3k9_oversizedFilesAreRefused() throws {
        #expect(FileLimits.activityFileBytes == 128 * 1_048_576)
        #expect(FileLimits.planBytes == 16 * 1_048_576)
        #expect(FileLimits.coachNotesBytes == 4 * 1_048_576)

        let folder = FileManager.default.temporaryDirectory.appending(path: "FileLimitsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "Week.capyplan")
        try Data(repeating: 0x7B, count: 2 * 1_048_576 + 1).write(to: file)

        #expect(throws: FileLimits.TooLarge(fileName: "Week.capyplan", limit: 2 * 1_048_576)) {
            try FileLimits.read(file, limit: 2 * 1_048_576)
        }
        let message = FileLimits.TooLarge(fileName: "Week.capyplan", limit: 2 * 1_048_576).localizedDescription
        #expect(message.contains("Week.capyplan") && message.contains("2 MB"))
        #expect(try FileLimits.read(file, limit: 3 * 1_048_576).count == 2 * 1_048_576 + 1)

        // An activity handed over in memory (an archive's file) is held to the same limit.
        #expect(throws: ActivityFileReader.ReadError.tooLarge) {
            try ActivityFileReader.read(Data(count: FileLimits.activityFileBytes + 1), fileName: "ride.fit")
        }
    }

    @Test("Unpacking stops at the limit: a gzip bomb and an oversized series are refused")
    func sr_950c3fb8_ak_svnc_unpackingStopsAtTheLimit() throws {
        let zeros = Data(count: 4 * 1_048_576)
        let deflated = try (zeros as NSData).compressed(using: .zlib) as Data
        #expect(deflated.count < 64 * 1_024)
        let gzip = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF]) + deflated + Data(count: 8)

        #expect(throws: Inflate.TooLarge.self) { try Gzip.decompress(gzip, limit: 1_048_576) }
        #expect(try Gzip.decompress(gzip, limit: 8 * 1_048_576)?.count == zeros.count)
        #expect(try Gzip.decompress(Data(count: 40), limit: 1_048_576) == nil)

        // A stored series can't unpack to more than a full day's columns (a few megabytes).
        #expect(ActivitySeries(data: Data([2]) + deflated) == nil)
        let real = ActivitySeries(
            points: (0..<60).map { ActivityPoint(time: Date(timeIntervalSince1970: 1_750_000_000 + Double($0))) },
            start: Date(timeIntervalSince1970: 1_750_000_000)
        )
        #expect(try ActivitySeries(data: real.encoded())?.count == 60)
    }

    @Test("Empty FIT messages give no points, and no file gives more points than the limit")
    func sr_950c3fb8_ak_vn52_fitPointsAreBounded() throws {
        let start = ActivityFileReaderTests.startFit
        var flood = FitFileFixture()
        flood.define(local: 1, global: 20, fields: [.init(253, 4, 0x86)])
        flood.data(local: 1, [start])
        // A record definition without fields: before #892 every following byte became a point.
        flood.define(local: 0, global: 20, fields: [])
        for _ in 0..<1_000_000 { flood.data(local: 0, [], compressedTimeOffset: UInt8(start & 0x1F)) }
        #expect(try FitActivityDecoder.decode(flood.file()).points.count == 1)

        var many = FitFileFixture()
        many.define(local: 1, global: 20, fields: [.init(253, 4, 0x86)])
        for second in 0..<UInt64(FileLimits.activityPoints + 10) { many.data(local: 1, [start + second]) }
        #expect(try FitActivityDecoder.decode(many.file()).points.count == FileLimits.activityPoints)
    }

    /// Review L30: files with random damage, from a fixed seed so a failure repeats.
    @Test("Thousands of damaged activity files are each read or refused, and none stops the app")
    func sr_950c3fb8_ak_mbt9_damagedFilesNeverStopTheApp() throws {
        let fit = ActivityFileReaderTests.deviceFile().file()
        let gpx = Data(ActivityFileReaderTests.gpx.utf8)
        let tcx = Data(ActivityFileReaderTests.tcx.utf8)
        let gzipped = try #require(Data(base64Encoded: ActivityFileReaderTests.gzippedGPX))
        let series = try #require(try ActivityFileReader.read(fit, fileName: "ride.fit").seriesData)
        let seeds: [(name: String, data: Data)] = [
            ("ride.fit", fit), ("ride.gpx", gpx), ("ride.tcx", tcx), ("ride.gpx.gz", gzipped)
        ]

        var random = Mangler(seed: 0x5EED_0892)
        var read = 0
        var refused = 0
        for seed in seeds {
            for _ in 0..<600 {
                let damaged = random.damage(seed.data)
                do {
                    let activity = try ActivityFileReader.read(damaged, fileName: seed.name)
                    read += 1
                    if let data = activity.seriesData {
                        #expect((ActivitySeries(data: data)?.count ?? 0) <= ActivitySeries.maxSeconds)
                    }
                } catch {
                    refused += 1
                }
            }
        }
        for _ in 0..<600 {
            _ = ActivitySeries(data: random.damage(series))
            _ = try? Gzip.decompress(random.damage(gzipped), limit: FileLimits.activityFileBytes)
        }
        #expect(read + refused == seeds.count * 600)
        #expect(read > 0 && refused > 0)
    }
}

/// Damages a file the ways storage and transfers do: changed bytes, a cut-off end, a repeated run.
private struct Mangler {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    private mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    private mutating func below(_ bound: Int) -> Int {
        bound <= 0 ? 0 : Int(next() % UInt64(bound))
    }

    mutating func damage(_ data: Data) -> Data {
        var bytes = [UInt8](data)
        guard !bytes.isEmpty else { return data }
        switch below(3) {
        case 0:
            for _ in 0...below(8) { bytes[below(bytes.count)] = UInt8(truncatingIfNeeded: next()) }
        case 1:
            bytes.removeLast(below(bytes.count))
        default:
            let start = below(bytes.count)
            let run = bytes[start..<min(bytes.count, start + 1 + below(64))]
            bytes.insert(contentsOf: Array(repeating: Array(run), count: 1 + below(4)).flatMap { $0 }, at: start)
        }
        return Data(bytes)
    }
}

extension FileLimitsTests {
    /// Review L28: Claude writes within these, but a hand-made file mustn't hang the app.
    @Test("Plans past the entry limits are refused at once; coach notes show only up to their limits")
    func sr_950c3fb8_ak_y8d0_entryLimits() throws {
        #expect(InterchangePlanLimits.oversized([[3, 3], [5]]) == nil)
        #expect(InterchangePlanLimits.oversized([Array(repeating: 3, count: 51)])?.code == .tooManyEntries)
        #expect(InterchangePlanLimits.oversized([[51]])?.code == .tooManyEntries)
        #expect(InterchangePlanLimits.oversized(Array(repeating: [], count: 10_001))?.code == .tooManyEntries)

        var plan = try InterchangePlanValidatorTests.fixture()
        let week = try #require(plan.weeks.indices.first)
        let day = try #require(plan.weeks[week].days.firstIndex { !($0.exercises ?? []).isEmpty })
        let set = try #require(plan.weeks[week].days[day].exercises?.first?.sets.first)
        plan.weeks[week].days[day].exercises?[0].sets = Array(repeating: set, count: 51)
        let errors = InterchangePlanValidatorTests.validate(plan).errors
        #expect(errors.map(\.code) == [.tooManyEntries])

        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let issue = CoachNotes.Issue(
            id: "knee", title: String(repeating: "t", count: 500), status: .watch,
            summary: String(repeating: "s", count: 100_000), updatedAt: now
        )
        // Issue #1073: the ceilings are technical now (20,000 characters a text); the journal keeps its
        // newest entries.
        let journal = (0..<20_000).map {
            CoachNotes.JournalEntry(id: "j\($0)", date: "2026-12-01", text: "x", updatedAt: now)
        }
        let notes = CoachNotes(
            updatedAt: now, issues: Array(repeating: issue, count: 1_000),
            decisions: Array(repeating: .init(id: "d", date: "2026-12-01", title: "x", updatedAt: now), count: 5_000),
            preferences: .init(likes: Array(repeating: "squats", count: 300), updatedAt: now),
            journal: journal
        ).boundedForDisplay()
        #expect(notes.issues.count == CoachNotesValidator.Limits.issues)
        #expect(notes.issues.allSatisfy { $0.title.count == 500 && $0.summary.count == CoachNotesValidator.Limits.text })
        #expect(notes.decisions.count == CoachNotesValidator.Limits.decisions)
        #expect(notes.preferences?.likes.count == CoachNotesValidator.Limits.preferencesPerList)
        #expect(notes.journal.count == CoachNotesValidator.Limits.journal)
        #expect(notes.journal.last?.id == "j19999")
    }
}

extension FileLimitsTests {
    /// Review re-check (L28): the lists beside the days are bounded too.
    @Test("Plans with too many new exercises, ride templates, adjustments or segments of one ride are refused")
    func sr_950c3fb8_ak_bkt8_listLimits() {
        #expect(InterchangePlanLimits.oversized(
            [[3]], newExercises: 500, rideTemplates: 200, adjustments: 1_000, segments: [300, 12]
        ) == nil)
        #expect(InterchangePlanLimits.oversized([[3]], newExercises: 501)?.code == .tooManyEntries)
        #expect(InterchangePlanLimits.oversized([[3]], rideTemplates: 201)?.code == .tooManyEntries)
        #expect(InterchangePlanLimits.oversized([[3]], adjustments: 1_001)?.code == .tooManyEntries)
        #expect(InterchangePlanLimits.oversized([[3]], segments: [12, 301])?.code == .tooManyEntries)
    }
}

extension FileLimitsTests {
    /// Review L29: entities are declared only in a document type, which GPX and TCX never need.
    @Test("A GPX or TCX with a document type is refused; an element's text is kept only up to 64 KB")
    func sr_950c3fb8_ak_ftwg_xmlDocumentTypeAndText() throws {
        let laughs = """
            <?xml version="1.0"?>
            <!-- an export -->
            <!DOCTYPE gpx [<!ENTITY lol "lol"><!ENTITY lol2 "&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;">]>
            <gpx version="1.1"><trk><name>&lol2;</name></trk></gpx>
            """
        #expect(throws: XMLActivityParsing.ParseError.documentType) { try GPXActivityParser.parse(Data(laughs.utf8)) }
        let tcx = "<?xml version=\"1.0\"?><!doctype TrainingCenterDatabase><TrainingCenterDatabase/>"
        #expect(throws: XMLActivityParsing.ParseError.documentType) { try TCXActivityParser.parse(Data(tcx.utf8)) }
        // A comment or instruction that mentions one, or an element that does later, is no document type.
        let mentioned = "<?xml version=\"1.0\"?><!-- <x> <!DOCTYPE --><?pi <!DOCTYPE ?><gpx><desc>&lt;!DOCTYPE</desc></gpx>"
        #expect(!XMLActivityParsing.declaresDocumentType(Data(mentioned.utf8)))
        // A comment that hides a `<` before the document type doesn't let it through.
        #expect(XMLActivityParsing.declaresDocumentType(Data("<!-- <gpx> --><!DOCTYPE gpx><gpx/>".utf8)))
        // UTF-16, with and without a byte-order mark (review re-check).
        let wide = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><!DOCTYPE gpx><gpx/>"
        #expect(XMLActivityParsing.declaresDocumentType(wide.data(using: .utf16LittleEndian) ?? Data()))
        #expect(XMLActivityParsing.declaresDocumentType(wide.data(using: .utf16) ?? Data()))
        #expect(!XMLActivityParsing.declaresDocumentType("<gpx/>".data(using: .utf16BigEndian) ?? Data()))

        // A name of 2 MB: 64 KB of it stays, and the points after it are read.
        let huge = String(repeating: "é", count: 1_048_576)
        let gpx = ActivityFileReaderTests.gpx.replacingOccurrences(of: "Evening Run", with: huge)
        let content = try GPXActivityParser.parse(Data(gpx.utf8))
        #expect(content.name.utf8.count <= ElementCollector.textLimit + 3)
        #expect(content.name.utf8.count >= ElementCollector.textLimit - 3)
        #expect(content.points.count == 2)
    }
}
