import CapybaraMCPCore
import Foundation
import Testing

/// Issue #579: coached athletes in `Athletes/<folder>/`, `list_athletes` and the `athlete` argument.
@Suite("Coached athletes (#579)")
struct AthleteToolsTests {

    static let annaID = "A77A0000-0000-4000-8000-000000000001"

    /// The fixture folder plus Anna's folder, holding the same context under her profile.
    private func makeFolder(legacyLayout: Bool = false) throws -> URL {
        let folder = try ExchangeFixture.makeFolder(legacyLayout: legacyLayout)
        let anna = folder.appending(path: legacyLayout ? "athletes/Anna" : "Athletes/Anna/Export")
        try FileManager.default.createDirectory(at: anna, withIntermediateDirectories: true)
        let ownProfile = #""id":"0B7E1C5A-2D4F-4E8A-9C3B-6A1D2E3F4A01","name":"Alex""#
        let context = ExchangeFixture.context.replacingOccurrences(
            of: ownProfile, with: #""coached":true,"id":"\#(Self.annaID)","name":"Anna""#
        )
        #expect(context != ExchangeFixture.context)
        try Data(context.utf8).write(to: anna.appending(path: "capybara-context.json"))
        return folder
    }

    private func plan(athleteID: String?) -> JSONValue {
        guard case .object(var members) = ExchangeFixture.validBlockPlan else { return .null }
        members["athleteId"] = athleteID.map(JSONValue.string)
        return .object(members)
    }

    private func errorCodes(_ result: JSONValue) -> [String] {
        guard case .array(let errors)? = result["errors"] else { return [] }
        return errors.compactMap { $0["code"]?.stringValue }
    }

    private func planFiles(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".capyplan") }
    }

    @Test("list_athletes names the own profile and every coached athlete with id and folder")
    func sr_a9db715b_ak_qrhp_listAthletes() throws {
        let result = try ExchangeFixture.tools(folder: try makeFolder()).call("list_athletes", arguments: [:])
        guard case .array(let athletes)? = result["athletes"] else {
            Issue.record("no athletes")
            return
        }
        #expect(athletes.map { $0["name"]?.stringValue } == ["Alex", "Anna"])
        #expect(athletes.map { $0["folder"]?.stringValue } == [".", "Athletes/Anna"])
        #expect(athletes.map { $0["coached"]?.boolValue } == [false, true])
        #expect(athletes.last?["id"]?.stringValue == Self.annaID)
    }

    @Test("A coached athlete's plan needs their id; saved, it lands in their folder")
    func sr_a9db715b_ak_d449_coachedPlan() throws {
        let folder = try makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let missing = try tools.call("validate_plan", arguments: ["plan": plan(athleteID: nil), "athlete": "anna"])
        #expect(errorCodes(missing) == ["athleteMissing"])

        let valid = try tools.call("validate_plan", arguments: ["plan": plan(athleteID: Self.annaID)])
        #expect(valid["valid"]?.boolValue == true)

        // Without "athlete" the plan's athleteId picks the folder.
        let saved = try tools.call("save_plan", arguments: ["plan": plan(athleteID: Self.annaID)])
        #expect(saved["saved"]?.boolValue == true)
        #expect(planFiles(in: folder.appending(path: "Athletes/Anna/Plans")) == ["Test Block.capyplan"])
        #expect(planFiles(in: folder.appending(path: "Plans")).isEmpty)
        #expect(planFiles(in: folder).isEmpty)
    }

    @Test("Issue #625: a coached athlete in the layout before #625 is still found")
    func sr_a9db715b_ak_qrhp_legacyAthleteFolder() throws {
        let folder = try makeFolder(legacyLayout: true)
        let tools = ExchangeFixture.tools(folder: folder)
        let result = try tools.call("list_athletes", arguments: [:])
        guard case .array(let athletes)? = result["athletes"] else {
            Issue.record("no athletes")
            return
        }
        #expect(athletes.map { $0["name"]?.stringValue } == ["Alex", "Anna"])
        let saved = try tools.call("save_plan", arguments: ["plan": plan(athleteID: Self.annaID)])
        #expect(saved["saved"]?.boolValue == true)
        #expect(planFiles(in: folder.appending(path: "athletes/Anna/Plans")) == ["Test Block.capyplan"])
    }

    @Test("A plan naming another athlete is rejected; the own plan may leave the id out")
    func sr_a9db715b_ak_d449_wrongAthlete() throws {
        let tools = ExchangeFixture.tools(folder: try makeFolder())
        let wrong = try tools.call(
            "validate_plan", arguments: ["plan": plan(athleteID: Self.annaID), "athlete": "Alex"]
        )
        #expect(errorCodes(wrong) == ["wrongAthlete"])
        let own = try tools.call("validate_plan", arguments: ["plan": plan(athleteID: nil)])
        #expect(own["valid"]?.boolValue == true)
    }

    @Test("The athlete argument switches every query; an unknown one names who exists")
    func sr_a9db715b_ak_qrhp_athleteArgument() throws {
        let tools = ExchangeFixture.tools(folder: try makeFolder())
        let own = try tools.call("export_status", arguments: [:])
        #expect(own["coachedAthletes"] == ["Anna"])
        let anna = try tools.call("export_status", arguments: ["athlete": .string(Self.annaID)])
        #expect(anna["profile"]?.stringValue == "Anna")
        #expect(anna["coached"]?.boolValue == true)
        // Anna's folder has no history file, so only the context's block; the own one has both.
        func blockCount(_ arguments: JSONValue) throws -> Int? {
            guard case .array(let blocks)? = try tools.call("list_blocks", arguments: arguments)["blocks"] else {
                return nil
            }
            return blocks.count
        }
        #expect(try blockCount(["athlete": "Ann"]) == 1)
        #expect(try blockCount([:]) == 2)
        #expect(throws: ExchangeError.self) { try tools.call("list_blocks", arguments: ["athlete": "Jonas"]) }
    }
}
