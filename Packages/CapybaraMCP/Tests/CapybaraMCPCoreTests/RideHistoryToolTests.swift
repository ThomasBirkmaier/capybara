import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Issue #856: `ride_history`. The fixture adds two versions of a tempo ride (an own template
/// "Tempo 20" and its variant "Tempo 2 × 20" with other durations), a ride written in watts and a
/// free ride to both files of `ExchangeFixture`.
@Suite("ride_history (#856)")
struct RideHistoryToolTests {

    /// The own templates: the old version and its variant with two intervals.
    static let templateList = #"""
    [
     {"id":"custom-tempo-old","name":"Tempo 20","category":"custom","segments":[
       {"name":"Warm-up","seconds":600,"mode":"free","power":{"reference":"threshold","lowerPercent":55,"upperPercent":65}},
       {"name":"Tempo","seconds":1200,"mode":"erg","power":{"reference":"threshold","lowerPercent":85,"upperPercent":90}},
       {"name":"Cool-down","seconds":600,"mode":"free","power":{"reference":"threshold","lowerPercent":50,"upperPercent":60}}]},
     {"id":"custom-tempo","name":"Tempo 2 × 20","category":"custom","basedOn":"custom-tempo-old","segments":[
       {"name":"Warm-up","seconds":600,"mode":"free","power":{"reference":"threshold","lowerPercent":55,"upperPercent":65}},
       {"name":"Tempo","seconds":1200,"mode":"erg","power":{"reference":"threshold","lowerPercent":85,"upperPercent":90}},
       {"name":"Easy","seconds":300,"mode":"free","power":{"reference":"threshold","lowerPercent":50,"upperPercent":60}},
       {"name":"Tempo","seconds":1200,"mode":"erg","power":{"reference":"threshold","lowerPercent":85,"upperPercent":90}},
       {"name":"Cool-down","seconds":600,"mode":"free","power":{"reference":"threshold","lowerPercent":50,"upperPercent":60}}]}]
    """#

    static let templates = #""rideTemplates":"# + templateList

    static var templateValues: [RideTemplate] {
        (try? JSONDecoder().decode([RideTemplate].self, from: Data(templateList.utf8))) ?? []
    }

    /// The code the app exports for rides of `templateId` as it is written now.
    static func code(_ templateId: String) -> String {
        let all = templateValues
        guard let template = all.first(where: { $0.id == templateId }),
              let key = RideHistory.key(of: template, custom: all) else { return "" }
        return RideHistory.unitCode(ofKey: key)
    }

    static let newTempo: [Int] = [600, 1200, 300, 1200, 600]
    static let newWatts: [Int] = [150, 240, 150, 240, 150]

    /// One ridden day as the export writes it. `legacy` leaves out what the export has since #856.
    static func ride(
        _ number: Int, day: String, name: String, templateId: String?, origin: String? = nil,
        unitKey: String?, seconds: [Int], watts: [Int], wattsPerBeat: Double?, inTarget: Double = 0.95,
        brakeStep: Int? = nil, efforts: String? = nil, bests: Bool = false, legacy: Bool = false
    ) -> String {
        let segments = zip(seconds, watts).enumerated().map { index, entry -> String in
            let mode = entry.1 >= 200 ? "erg" : "free"
            return #"{"name":"S\#(index)","seconds":\#(entry.0),"mode":"\#(mode)","power":[\#(entry.1 - 5),\#(entry.1 + 5)],"#
                + #""ergWatts":\#(entry.1)}"#
        }
        let results = zip(seconds, watts).enumerated().map { index, entry -> String in
            #"{"index":\#(index),"actualSeconds":\#(entry.0),"skipped":false,"modeUsed":"erg","avgPower":\#(entry.1),"#
                + #""avgHeartRate":\#(entry.1 >= 200 ? 150 : 120),"timeInTarget":{"power":\#(inTarget)}}"#
        }
        let total = seconds.reduce(0, +)
        var cycling = #"{"name":"\#(name)","segments":[\#(segments.joined(separator: ","))]"#
        if let templateId { cycling += #","templateId":"\#(templateId)""# }
        if !legacy, let origin { cycling += #","origin":"\#(origin)""# }
        if !legacy, let unitKey { cycling += #","unitKey":"\#(unitKey)""# }
        cycling += #","result":{"startedAt":"\#(day)T18:00:00.000+02:00","finishedAt":"\#(day)T19:00:00.000+02:00","#
            + #""durationSeconds":\#(total),"source":"trainer","normalizedPower":210,"rpe":7,"note":"Ride \#(number)","#
            + #""segments":[\#(results.joined(separator: ","))]"#
        if let brakeStep { cycling += #","formChanges":[{"segmentIndex":3,"atSecond":2400,"percent":0,"watts":\#(brakeStep)}]"# }
        if let efforts { cycling += #","formChanges":[\#(efforts)]"# }
        if bests { cycling += #","bests":{"fiveSecondsWatts":420,"oneMinuteWatts":300}"# }
        if !legacy, let wattsPerBeat {
            cycling += #","work":{"power":240,"heartRate":\#(240 / wattsPerBeat),"wattsPerBeat":\#(wattsPerBeat)}"#
        }
        cycling += "}}"
        let id = String(format: "DA200000-0000-4000-8000-%012d", number)
        return #"{"id":"\#(id)","date":"\#(day)T00:00:00.000+02:00","iteration":0,"type":"cycling","status":"completed","#
            + #""startedAt":"\#(day)T18:00:00.000+02:00","cycling":\#(cycling)}"#
    }

    static func block(id: String, name: String, start: String, status: String, days: [String]) -> String {
        #"{"id":"\#(id)","name":"\#(name)","startDate":"\#(start)T00:00:00.000+02:00","#
            + #""createdAt":"\#(start)T00:00:00.000+02:00","status":"\#(status)","trainingWeekdays":[4],"cycles":["#
            + #"{"id":"\#(id.replacingOccurrences(of: "B10C", with: "C1C1"))","name":"W1","iterations":1,"isRoot":true,"#
            + ExchangeFixture.progression + #","days":[\#(days.joined(separator: ","))]}]}"#
    }

    /// A folder with the rides; `legacy` writes them as an export from before #856, `workless`
    /// writes the newest tempo ride with a recording (bests) but without work values; `efforts` gives
    /// it these moves of the efforts by hand in place of its brake step.
    static func makeFolder(
        legacy: Bool = false, coached: Bool = false, workless: Bool = false, efforts: String? = nil
    ) throws -> URL {
        let new = code("custom-tempo")
        let old = code("custom-tempo-old")
        let summer = block(
            id: "B10C0002-0000-4000-8000-000000000001", name: "Summer bike", start: "2026-09-07", status: "closed",
            days: [
                ride(1, day: "2026-09-10", name: "Tempo 20", templateId: "custom-tempo-old", unitKey: old,
                     seconds: [600, 1200, 600], watts: [150, 240, 150], wattsPerBeat: 1.55, legacy: legacy),
                ride(2, day: "2026-09-17", name: "Tempo 2 × 20", templateId: "custom-tempo", unitKey: new,
                     seconds: newTempo, watts: newWatts, wattsPerBeat: 1.60, inTarget: 0.8, legacy: legacy),
                ride(3, day: "2026-09-24", name: "Tempo 2 × 20", templateId: "custom-tempo", unitKey: new,
                     seconds: newTempo, watts: newWatts, wattsPerBeat: 1.62, legacy: legacy)
            ]
        )
        let autumn = block(
            id: "B10C0003-0000-4000-8000-000000000001", name: "Autumn bike", start: "2026-09-28", status: "active",
            days: [
                ride(4, day: "2026-10-01", name: "Tempo 2 × 20", templateId: "custom-tempo", unitKey: new,
                     seconds: newTempo, watts: newWatts, wattsPerBeat: 1.68, legacy: legacy),
                ride(5, day: "2026-10-03", name: "Sonntagsrunde", templateId: nil,
                     unitKey: RideHistory.unitCode(ofKey: "plan:sonntagsrunde|3600"),
                     seconds: [3600], watts: [180], wattsPerBeat: 1.5, legacy: legacy),
                ride(6, day: "2026-10-05", name: "Free ride", templateId: nil, origin: "free", unitKey: nil,
                     seconds: [1800], watts: [160], wattsPerBeat: nil, legacy: legacy),
                ride(7, day: "2026-10-08", name: "Tempo 2 × 20", templateId: "custom-tempo", unitKey: new,
                     seconds: newTempo, watts: newWatts, wattsPerBeat: workless ? nil : 1.70, inTarget: 0.9,
                     brakeStep: efforts == nil ? -10 : nil, efforts: efforts, bests: workless, legacy: legacy)
            ]
        )
        let folder = try ExchangeFixture.makeFolder(withActivities: true)
        let contextURL = ExchangeFixture.contextFile(in: folder)
        var context = try String(contentsOf: contextURL, encoding: .utf8)
            .replacingOccurrences(of: #""rideTemplates":[]"#, with: templates)
            .replacingOccurrences(of: #""blocks":["#, with: #""blocks":["# + autumn + ",")
        if coached { context = context.replacingOccurrences(of: #""name":"Alex"}"#, with: #""name":"Alex","coached":true}"#) }
        try Data(context.utf8).write(to: contextURL)
        let historyURL = ExchangeFixture.historyFile(in: folder)
        let history = try String(contentsOf: historyURL, encoding: .utf8)
            .replacingOccurrences(of: #""blocks":["#, with: #""blocks":["# + summer + ",")
        try Data(history.utf8).write(to: historyURL)
        return folder
    }

    static func call(_ arguments: JSONValue, folder: URL? = nil) throws -> JSONValue {
        try ExchangeFixture.tools(folder: folder ?? makeFolder()).call("ride_history", arguments: arguments)
    }

    static func rows(_ answer: JSONValue, _ key: String = "rides") -> [[JSONValue]] {
        guard case .array(let rows)? = answer[key] else { return [] }
        return rows.compactMap { row -> [JSONValue]? in
            if case .array(let cells) = row { return cells }
            return nil
        }
    }

    /// The value in `column` of each row.
    static func column(_ answer: JSONValue, _ name: String, table: String = "rides") -> [JSONValue] {
        let columnsKey = table == "rides" ? "rideColumns" : table == "series" ? "seriesColumns" : "intervalColumns"
        guard case .array(let columns)? = answer[columnsKey],
              let index = columns.firstIndex(of: .string(name)) else { return [] }
        return rows(answer, table).map { index < $0.count ? $0[index] : .null }
    }

    // MARK: - Units

    @Test("A template is pinned to its current version; its other versions are only counted")
    func sr_db1c2de4_ak_rqw3_groupsByAppKey() throws {
        let folder = try Self.makeFolder()
        let answer = try Self.call(["ride": "custom-tempo"], folder: folder)
        // Two rides from the history, two from the context.
        #expect(Self.column(answer, "date") == ["2026-09-17", "2026-09-24", "2026-10-01", "2026-10-08"])
        #expect(Self.column(answer, "block") == ["Summer bike", "Summer bike", "Autumn bike", "Autumn bike"])
        #expect(answer["unit"]?["unitKey"]?.stringValue == Self.code("custom-tempo"))
        #expect(answer["unit"]?["segments"]?.intValue == 5)
        guard case .array(let others)? = answer["unit"]?["otherVersions"] else {
            Issue.record("No other versions")
            return
        }
        #expect(others.count == 1)
        #expect(others.first?["name"]?.stringValue == "Tempo 20")
        #expect(others.first?["rides"]?.intValue == 1)
        #expect(answer["earlierRides"] == nil)

        // By name, the same; the newest two with the two before counted.
        let limited = try Self.call(["ride": "Tempo 2 × 20", "limit": 2], folder: folder)
        #expect(Self.column(limited, "date") == ["2026-10-01", "2026-10-08"])
        #expect(limited["earlierRides"]?.intValue == 2)

        // The old template's id names its own version, with the new one as the other.
        let old = try Self.call(["ride": "custom-tempo-old"], folder: folder)
        #expect(Self.column(old, "date") == ["2026-09-10"])
        guard case .array(let newer)? = old["unit"]?["otherVersions"] else {
            Issue.record("No other versions")
            return
        }
        #expect(newer.first?["rides"]?.intValue == 4)
    }

    @Test("A ride date names the unit ridden that day; with detail, that ride with each work interval")
    func sr_db1c2de4_ak_q327_byDateAndDetail() throws {
        let folder = try Self.makeFolder()
        let byDate = try Self.call(["ride": "2026-09-24"], folder: folder)
        #expect(byDate["unit"]?["name"]?.stringValue == "Tempo 2 × 20")
        #expect(Self.rows(byDate).count == 4)

        let detail = try Self.call(["ride": "2026-10-08", "detail": true], folder: folder)
        #expect(Self.rows(detail).count == 1)
        #expect(Self.column(detail, "note") == ["Ride 7"])
        // Both work intervals hold 90 %, green since #1059.
        #expect(Self.column(detail, "intervalsInTarget") == ["2/2"])
        #expect(Self.rows(detail, "intervals").count == 2)
        #expect(Self.column(detail, "targetW", table: "intervals") == [240, 230])
        #expect(Self.column(detail, "plannedSeconds", table: "intervals") == [1200, 1200])

        #expect(throws: ExchangeError.self) { try Self.call(["ride": "2026-10-02"], folder: folder) }
        #expect(throws: ExchangeError.self) { try Self.call(["ride": "Tempo 2 × 20", "detail": true], folder: folder) }
    }

    @Test("A name that fits several units names them all; without ride, the units of 12 weeks")
    func sr_db1c2de4_ak_vmh0_ambiguousAndOverview() throws {
        let folder = try Self.makeFolder()
        do {
            _ = try Self.call(["ride": "tempo"], folder: folder)
            Issue.record("An ambiguous name must not answer")
        } catch let error as ExchangeError {
            #expect(error.message.contains("Tempo 20 (custom-tempo-old)"))
            #expect(error.message.contains("Tempo 2 × 20 (custom-tempo)"))
        }
        let overview = try Self.call([:], folder: folder)
        guard case .array(let units)? = overview["units"]?["rows"] else {
            Issue.record("No units")
            return
        }
        let names = units.compactMap { row -> String? in
            if case .array(let cells) = row { return cells.first?.stringValue }
            return nil
        }
        #expect(names == ["Tempo 2 × 20", "Sonntagsrunde", "Tempo 20"])
        #expect(overview["freeRides"]?.intValue == 1)
    }

    // MARK: - Rows

    @Test("Two equal intervals with their recovery form one series with done/planned, power and heart rate")
    func sr_db1c2de4_ak_rfb0_seriesRows() throws {
        let answer = try Self.call(["ride": "custom-tempo", "limit": 1])
        #expect(Self.column(answer, "reps", table: "series") == ["2/2"])
        #expect(Self.column(answer, "seconds", table: "series") == [1200])
        #expect(Self.column(answer, "avgW", table: "series") == [240])
        #expect(Self.column(answer, "hrFirst", table: "series") == [150])
        #expect(Self.column(answer, "restW", table: "series") == [150])
        #expect(Self.column(answer, "inTarget%", table: "series") == [90])
    }

    @Test("A brake step lowers the ridden target of its interval and shows in the ride's row")
    func sr_db1c2de4_ak_jktf_brakeInRows() throws {
        let answer = try Self.call(["ride": "custom-tempo", "limit": 1])
        #expect(Self.column(answer, "targetW", table: "series") == ["230–240"])
        #expect(Self.column(answer, "brakeW") == [-10])
        #expect(Self.column(answer, "effortsByHand") == [.null])
    }

    @Test("Efforts turned far down by hand stay work intervals, and the row says from which one")
    func sr_db1c2de4_ak_jktf_effortsByHand() throws {
        let folder = try Self.makeFolder(efforts: #"""
            {"segmentIndex":2,"atSecond":1900,"percent":0,"effortPercent":-30,"effortSegments":[3]}
            """#)
        let answer = try Self.call(["ride": "custom-tempo", "limit": 1], folder: folder)
        #expect(Self.column(answer, "effortsByHand") == ["-30 % from interval 2 of 2 (240 → 170 W)"])
        #expect(Self.column(answer, "targetW", table: "series") == ["170–240"])
        #expect(Self.column(answer, "reps", table: "series") == ["2/2"])
        #expect(Self.column(answer, "brakeW") == [.null])
    }

    // MARK: - Trend

    @Test("Two rides: the last against the first, a verdict only from 6 %")
    func sr_db1c2de4_ak_gbw6_trendOfTwo() throws {
        // 1.68 → 1.70 W per beat is 1.2 %.
        let answer = try Self.call(["ride": "custom-tempo", "limit": 2])
        #expect(answer["trend"]?["thresholdPercent"]?.doubleValue == 6)
        #expect(answer["trend"]?["wPerBeatFirst"]?.doubleValue == 1.68)
        #expect(answer["trend"]?["verdict"]?.stringValue == "same")
    }

    @Test("Four rides: the first two against the last two, a verdict from 4 %, time in target and watts")
    func sr_db1c2de4_ak_h7b9_trendOfFour() throws {
        // (1.68 + 1.70) / 2 against (1.60 + 1.62) / 2: 4.97 %.
        let trend = try Self.call(["ride": "custom-tempo"])["trend"]
        #expect(trend?["thresholdPercent"]?.doubleValue == 4)
        #expect(trend?["wPerBeatFirst"]?.doubleValue == 1.61)
        #expect(trend?["wPerBeatLast"]?.doubleValue == 1.69)
        #expect(trend?["verdict"]?.stringValue == "fitter")
        #expect(trend?["inTargetFirst%"]?.intValue == 80)
        #expect(trend?["inTargetLast%"]?.intValue == 90)
        #expect(trend?["workWFirst"]?.intValue == 240)
        #expect(trend?["workWLast"]?.intValue == 240)
    }

    @Test("A fitter verdict on higher watts, an all-out last ride or missed intervals carries caveats")
    func sr_db1c2de4_ak_kd08_trendCaveats() throws {
        // The four tempo rides at 240 W, RPE 7 and every interval in target: no caveat.
        let plain = try Self.call(["ride": "custom-tempo"])["trend"]
        #expect(plain?["verdict"]?.stringValue == "fitter")
        #expect(plain?["caveats"] == nil)
        #expect(plain?["caveatHint"] == nil)

        // The newest ride at 260 W of work, RPE 10, both intervals half in target.
        let folder = try Self.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        var text = try String(contentsOf: url, encoding: .utf8)
        let note = try #require(text.range(of: #""rpe":7,"note":"Ride 7""#))
        text.replaceSubrange(note, with: #""rpe":10,"note":"Ride 7""#)
        let after = try #require(text.range(of: #""note":"Ride 7""#))
        let work = try #require(text.range(of: #""work":{"power":240,"#, range: after.upperBound..<text.endIndex))
        text.replaceSubrange(work, with: #""work":{"power":260,"#)
        text = text.replacingOccurrences(of: #""timeInTarget":{"power":0.9}"#, with: #""timeInTarget":{"power":0.5}"#)
        try Data(text.utf8).write(to: url)

        let trend = try Self.call(["ride": "custom-tempo"], folder: folder)["trend"]
        #expect(trend?["verdict"]?.stringValue == "fitter")
        guard case .array(let caveats)? = trend?["caveats"] else {
            Issue.record("No caveats")
            return
        }
        #expect(caveats.compactMap { $0["kind"]?.stringValue }
            == ["workWattsChanged", "lastRideAllOut", "intervalsMissed"])
        // (240 + 240) / 2 against (240 + 260) / 2.
        #expect(caveats.first?["text"]?.stringValue?.hasPrefix("work watts rose 240 → 250 W (+4 %)") == true)
        #expect(caveats.last?["text"]?.stringValue?.contains("2 of 2 work intervals not in target") == true)
        #expect(trend?["caveatHint"]?.stringValue?.contains("before calling the athlete fitter") == true)
    }

    // MARK: - Missing data

    @Test("An export from before #856 says to export again")
    func sr_db1c2de4_ak_zv6b_oldExport() throws {
        let folder = try Self.makeFolder(legacy: true)
        let overview = try Self.call([:], folder: folder)
        #expect(overview["note"]?.stringValue?.contains("Open Capybara so it exports again") == true)
        do {
            _ = try Self.call(["ride": "2026-10-08"], folder: folder)
            Issue.record("A ride without a unit key must not answer")
        } catch let error as ExchangeError {
            #expect(error.message.contains("Open Capybara so it exports again"))
        }

        // Keyed rides with a recording but without work values: written before #856 too.
        let workless = try Self.call(["ride": "custom-tempo"], folder: Self.makeFolder(workless: true))
        #expect(Self.rows(workless).count == 4)
        #expect(workless["note"]?.stringValue?.contains("open Capybara so it exports again") == true)
        let complete = try Self.call(["ride": "custom-tempo"], folder: Self.makeFolder())
        #expect(complete["note"] == nil)
    }

    @Test("A coached athlete gets no rides and a note")
    func sr_db1c2de4_ak_yfpz_coachedAthlete() throws {
        let answer = try Self.call(["ride": "custom-tempo"], folder: Self.makeFolder(coached: true))
        #expect(answer["rides"] == .array([]))
        #expect(answer["note"]?.stringValue?.contains("Coached athletes") == true)
    }

    @Test("Free rides form no unit; imported rides of the same name are only counted")
    func sr_db1c2de4_ak_n6s3_freeAndImported() throws {
        let folder = try Self.makeFolder()
        #expect(throws: ExchangeError.self) { try Self.call(["ride": "2026-10-05"], folder: folder) }
        #expect(throws: ExchangeError.self) { try Self.call(["ride": "Free ride"], folder: folder) }
        let sunday = try Self.call(["ride": "Sonntagsrunde"], folder: folder)
        #expect(Self.column(sunday, "date") == ["2026-10-03"])
        #expect(sunday["importedSameName"]?.intValue == 1)
    }
}
