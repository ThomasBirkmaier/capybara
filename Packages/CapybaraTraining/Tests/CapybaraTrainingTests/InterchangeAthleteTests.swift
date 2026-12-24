import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #579: whose plan a `.capyplan` is, and where a coached athlete's files live.
@Suite("InterchangeAthlete")
struct InterchangeAthleteTests {

    private let own = InterchangeAthlete(id: UUID(), name: "Alex", isCoached: false)
    private let anna = InterchangeAthlete(id: UUID(), name: "Anna", isCoached: true)

    @Test("The own profile accepts a plan without an athlete id or with its own")
    func sr_b2932a1c_ak_j54q_ownPlans() {
        #expect(own.issue(forPlanAthleteID: nil) == nil)
        #expect(own.issue(forPlanAthleteID: own.id) == nil)
        #expect(own.issue(forPlanAthleteID: anna.id)?.code == .wrongAthlete)
    }

    @Test("A coached athlete's plan must carry exactly their id")
    func sr_b2932a1c_ak_j54q_coachedPlans() {
        #expect(anna.issue(forPlanAthleteID: nil)?.code == .athleteMissing)
        #expect(anna.issue(forPlanAthleteID: own.id)?.code == .wrongAthlete)
        #expect(anna.issue(forPlanAthleteID: anna.id) == nil)
        #expect(anna.issue(forPlanAthleteID: nil)?.message.contains(anna.id.uuidString) == true)
    }

    @Test("The athlete id is read from a plan without validating it")
    func sr_b2932a1c_ak_j54q_peek() {
        let id = UUID()
        #expect(InterchangeAthlete.peekAthleteID(in: Data(#"{"athleteId":"\#(id.uuidString)","x":1}"#.utf8)) == id)
        #expect(InterchangeAthlete.peekAthleteID(in: Data(#"{"format":"capybara.plan"}"#.utf8)) == nil)
        #expect(InterchangeAthlete.peekAthleteID(in: Data("not json".utf8)) == nil)
    }

    @Test("Folder names drop characters a file system rejects")
    func sr_b2932a1c_ak_msyq_sanitizedNames() {
        #expect(InterchangeAthlete.sanitizedFolderName("Anna") == "Anna")
        #expect(InterchangeAthlete.sanitizedFolderName(" Jonas/K: ") == "Jonas-K-")
        #expect(InterchangeAthlete.sanitizedFolderName("..hidden") == "hidden")
        #expect(InterchangeAthlete.sanitizedFolderName("  ") == "Athlete")
    }

    @Test("Two athletes with the same folder name both get their id's start; the own profile has none")
    func sr_b2932a1c_ak_msyq_uniqueFolders() {
        let anna2 = InterchangeAthlete(id: UUID(), name: "anna", isCoached: true)
        let jonas = InterchangeAthlete(id: UUID(), name: "Jonas", isCoached: true)
        let folders = InterchangeAthlete.folderNames(for: [own, anna, anna2, jonas])

        #expect(folders[own.id] == nil)
        #expect(folders[jonas.id] == "Jonas")
        #expect(folders[anna.id] == "Anna \(anna.id.uuidString.prefix(4))")
        #expect(folders[anna2.id] == "anna \(anna2.id.uuidString.prefix(4))")
        #expect(InterchangeAthlete.relativePath(ofFolder: "Jonas") == "Athletes/Jonas")
    }

    @Test("The plan validator rejects a coached athlete's plan without their id")
    func sr_b2932a1c_ak_j54q_validatorChecksTheAthlete() throws {
        var plan = try InterchangePlanValidatorTests.fixture()
        var library = InterchangePlanValidatorTests.library
        library.athlete = anna

        let missing = InterchangePlanValidatorTests.validate(plan, library: library).errors.map(\.code)
        #expect(Set(missing) == [.athleteMissing])
        plan.athleteId = anna.id
        #expect(InterchangePlanValidatorTests.validate(plan, library: library).errors.isEmpty)
        plan.athleteId = UUID()
        #expect(InterchangePlanValidatorTests.validate(plan, library: library).errors.map(\.code) == [.wrongAthlete])
    }

    @Test("A plan's athlete id survives decoding and is optional")
    func sr_b2932a1c_ak_j54q_decoding() throws {
        let plan = try InterchangePlanValidatorTests.fixture()
        #expect(plan.athleteId == nil)
        var withID = plan
        withID.athleteId = anna.id
        let data = try InterchangeExportEncoder.makeEncoder().encode(withID)
        #expect(try InterchangePlanDecoder.decode(data).get().athleteId == anna.id)
    }

    @Test("The notebook goes only with a deleted athlete, not with one a restored backup lacks")
    func sr_499635c6_ak_z56w_leftFolders() {
        let anna = UUID(), alex = UUID(), stays = UUID(), renamed = UUID()
        let previous = [anna: "Anna", alex: "Alex", stays: "Kim", renamed: "KIM"]
        #expect(InterchangeAthlete.leftFolders(previous: previous, current: [stays: "Kim"], deleted: [alex]) == [
            .init(folder: "Alex", removesNotebook: true), .init(folder: "Anna", removesNotebook: false)
        ])
        #expect(InterchangeAthlete.leftFolders(previous: previous, current: previous, deleted: [alex]).isEmpty)
    }
}
