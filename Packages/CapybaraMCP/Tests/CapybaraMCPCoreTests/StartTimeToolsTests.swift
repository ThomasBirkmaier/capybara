import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Issue #942: a planned session's start time in `week_details`, and the check of a plan's
/// `startTime` in `validate_plan`.
@Suite("Start times (#942)")
struct StartTimeToolsTests {

    /// The fixture folder with week 2's planned Monday at 18:30, as the app exports it.
    private func folderWithStartTime() throws -> URL {
        let folder = try ExchangeFixture.makeFolder()
        let file = ExchangeFixture.contextFile(in: folder)
        let text = try String(contentsOf: file, encoding: .utf8)
        let marked = #""status":"planned","checksum":"\#(ExchangeFixture.plannedDayChecksum)""#
        #expect(text.contains(marked))
        try Data(text.replacingOccurrences(of: marked, with: marked + #","startTime":"18:30""#).utf8)
            .write(to: file)
        return folder
    }

    private func weekPlan(startTime: String) -> JSONValue {
        let text = ExchangeFixture.weekPlan.encodedString()
            .replacingOccurrences(
                of: #""note":"Homeoffice""#, with: #""note":"Homeoffice","startTime":"\#(startTime)""#
            )
        return JSONValue.decode(fromText: text)
    }

    @Test("week_details names the start time of a planned day that has one")
    func sr_de00e2fe_ak_bc8b_weekDetailsStartTime() throws {
        let tools = ExchangeFixture.tools(folder: try folderWithStartTime())
        let week = try tools.call("week_details", arguments: ["week": "2"])
        guard case .array(let days)? = week["days"], let day = days.first else {
            Issue.record("no days")
            return
        }
        #expect(day["startTime"]?.stringValue == "18:30")

        // Without one the day names none.
        let plain = try ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
            .call("week_details", arguments: ["week": "2"])
        guard case .array(let plainDays)? = plain["days"] else {
            Issue.record("no days")
            return
        }
        #expect(plainDays.first?["startTime"] == nil)
    }

    @Test("validate_plan takes a week plan's start time and refuses one that is no time of day")
    func sr_79b11e03_ak_yzxx_sr_79b11e03_ak_drgz_validateStartTime() throws {
        let tools = ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
        let valid = try tools.call("validate_plan", arguments: ["plan": weekPlan(startTime: "07:15")])
        #expect(valid["valid"]?.boolValue == true)
        guard case .array(let changes)? = valid["summary"]?["changes"] else {
            Issue.record("no changes")
            return
        }
        #expect(changes.first?["startTime"]?.stringValue == "07:15")

        let invalid = try tools.call("validate_plan", arguments: ["plan": weekPlan(startTime: "7:15")])
        #expect(invalid["valid"]?.boolValue == false)
        guard case .array(let errors)? = invalid["errors"] else {
            Issue.record("no errors")
            return
        }
        #expect(errors.contains { $0["code"]?.stringValue == "invalidStartTime" })
    }
}
