import Testing
import Foundation
import CryptoKit
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Plans coming back from Claude (code review, area "import"): which folder files are offered, a
/// day's checksum, the focus hint for a replaced ride template and the revision preview's texts.
@Suite("Import review")
@MainActor
struct InterchangeImportReviewTests {

    // MARK: - Folder files (finding 1)

    @Test("A corrected plan under the name of an imported or rejected one is offered right away")
    func sr_185faea7_ak_v5vp_otherContentUnderTheSameNameIsOffered() {
        var ledger = InterchangePlanFileLedger()
        let path = "Plans/Strength revision.capyplan"
        #expect(ledger.offers(path, contentHash: "first"))
        ledger.settle(path, contentHash: "first")
        #expect(ledger.mayRead(path))
        #expect(ledger.offers(path, contentHash: "corrected"))
        // A second revision of the same block, after the corrected one went in as well.
        ledger.settle(path, contentHash: "corrected")
        #expect(ledger.offers(path, contentHash: "second"))
        // One rejected unread (too large) is read again once it left the folder.
        let huge = "Plans/Huge revision.capyplan"
        ledger.settle(huge, contentHash: nil)
        #expect(!ledger.mayRead(huge))
        ledger.movedOut(huge)
        #expect(ledger.offers(huge, contentHash: "smaller"))
        // One settled with its content stays settled after the move.
        ledger.movedOut(path)
        #expect(!ledger.offers(path, contentHash: "corrected"))
    }

    @Test("A settled file is never offered again with the same bytes in that run")
    func sr_185faea7_ak_yjky_sameContentIsNotOfferedTwice() {
        var ledger = InterchangePlanFileLedger()
        let path = "Plans/Strength W2.capyplan"
        ledger.settle(path, contentHash: "plan")
        #expect(!ledger.offers(path, contentHash: "plan"))
        ledger.returnToForeground()
        #expect(!ledger.offers(path, contentHash: "plan"))
        // A file too large to read stays settled by its path alone.
        ledger.settle("Plans/Huge.capyplan", contentHash: nil)
        #expect(!ledger.mayRead("Plans/Huge.capyplan"))
        #expect(!ledger.offers("Plans/Huge.capyplan", contentHash: "anything"))
    }

    @Test("A plan set aside or a file not readable yet counts again after a return to the foreground")
    func sr_185faea7_ak_rx37_discardedAndUnreadableWaitForTheForeground() {
        var ledger = InterchangePlanFileLedger()
        let discarded = "Plans/Later.capyplan"
        let syncing = "Plans/Syncing.capyplan"
        ledger.discard(discarded, contentHash: "later")
        ledger.markUnreadable(syncing)
        #expect(!ledger.offers(discarded, contentHash: "later"))
        #expect(ledger.offers(discarded, contentHash: "rewritten"))
        #expect(!ledger.mayRead(syncing))

        ledger.returnToForeground()
        #expect(ledger.offers(discarded, contentHash: "later"))
        #expect(ledger.mayRead(syncing))
        #expect(ledger.offers(syncing, contentHash: "complete"))
    }

    // MARK: - Checksum (finding 6)

    /// The fingerprint as app versions up to 3.1 wrote it: the day's record with its place in the
    /// week (`sortOrder`) and without the empty set rows (#919).
    private static func checksumUntil31(_ day: InterchangeExport.Day) throws -> String {
        var day = day
        for index in day.exercises.indices {
            day.exercises[index].loggedSets.removeAll { !$0.holdsRecordedValue }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan"
        )
        let data = try encoder.encode(day)
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    @Test("A neighbour added or removed doesn't change a day's checksum; an older export's still matches")
    func sr_04d6a8bd_ak_qtv0_placeInTheWeekIsNoChange() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let squat = Exercise()
        squat.name = "Squat"
        squat.kind = .mainLift
        context.insert(squat)
        let friday = TrainingDay()
        friday.date = InterchangeWeekPlanTests.date(4, hour: 18)
        friday.sortOrder = 1
        context.insert(friday)
        let slot = PlannedExercise()
        slot.exercise = squat
        slot.plannedSets = 3
        slot.plannedReps = 5
        context.insert(slot)
        friday.exercises.append(slot)
        context.saveChanges()

        let exported = InterchangeDayChecksum.checksum(of: friday)
        let exportedUntil31 = try Self.checksumUntil31(InterchangeExportBuilder.dayRecord(friday))

        // A free ride on Tuesday: Friday moves one place up in its week, nothing else.
        friday.sortOrder = 2
        let state = InterchangeWeekPlanImporter.dayState(friday)
        #expect(InterchangeDayChecksum.checksum(of: friday) == exported)
        #expect(state.matches(checksum: exported))
        // An export of 3.1 or older still matches a day nothing happened to since.
        friday.sortOrder = 1
        #expect(InterchangeWeekPlanImporter.dayState(friday).matches(checksum: exportedUntil31))
        // A real change still counts.
        friday.note = "Knee"
        #expect(!InterchangeWeekPlanImporter.dayState(friday).matches(checksum: exported))
    }

    // MARK: - Focus (finding 8)

    @Test("A replaced own ride template counts at the plan's new length")
    func sr_1bb35fb1_ak_c2jy_replacedTemplateCountsAtItsNewLength() {
        func template(minutes: Int) -> RideTemplate {
            RideTemplate(
                id: "custom-long-ride", name: "Long ride", category: .endurance,
                segments: [.init("Z2", seconds: minutes * 60, mode: .free)]
            )
        }
        var library = AthleteFocusTests.library
        library.customRideTemplates = [template(minutes: 30)]
        let day = InterchangePlan.Day(
            date: AthleteFocusTests.now, note: nil, sessionType: "cycling", exercises: nil,
            cycling: .init(name: "", segments: [], templateId: "custom-long-ride")
        )
        var plan = AthleteFocusTests.plan([.init(name: "W1", days: [day])])
        let focus = AthleteFocus(weekly: [.init(measure: .rideHours, minimum: 1.5)])

        #expect(AthleteFocusTests.codes(FocusPlanCheck.hints(for: plan, focus: focus, library: library))
            == [.focusWeeklyGoalShort])
        plan.rideTemplates = [template(minutes: 120)]
        #expect(FocusPlanCheck.hints(for: plan, focus: focus, library: library).isEmpty)
    }

    // MARK: - Revision preview (finding 3)

    private static func ride(_ name: String, watts: Int, minutes: Int = 52) -> InterchangePlanSummary.RideLine {
        InterchangePlanSummary.RideLine(
            name: name,
            segments: [
                RideSegment(name: "Warm-up", seconds: 12 * 60, mode: .erg, ergWatts: watts / 2),
                RideSegment(name: "Work", seconds: (minutes - 12) * 60, mode: .erg, ergWatts: watts)
            ]
        )
    }

    private static func line(
        _ exercises: [String], note: String = "", ride: InterchangePlanSummary.RideLine? = nil
    ) -> InterchangePlanSummary.DayLine {
        InterchangePlanSummary.DayLine(
            date: InterchangeWeekPlanTests.date(2), note: note,
            exercises: exercises.map {
                InterchangePlanSummary.ExerciseLine(
                    name: $0, isNew: false, target: .reps, load: .loaded, plansAgainstOneRepMax: true,
                    setGroups: [], setCount: 3, note: ""
                )
            },
            ride: ride
        )
    }

    @Test("The preview shows a ride's watts old → new, a new order and the new note")
    func sr_41b96989_ak_n56z_previewShowsWattsOrderAndNote() {
        let minutes = { (seconds: Int) in "\(seconds / 60) min" }
        let eased = InterchangeBlockDiff.rideChangeText(
            old: Self.ride("Threshold 3 × 8", watts: 248), new: Self.ride("Threshold 3 × 8", watts: 220),
            unnamed: "Ride", minutes: minutes
        )
        #expect(eased == "Threshold 3 × 8 · 52 min · 248 W → Threshold 3 × 8 · 52 min · 220 W")
        let harder = InterchangeBlockDiff.rideChangeText(
            old: Self.ride("Threshold 3 × 8", watts: 248), new: Self.ride("Threshold 3 × 8", watts: 268),
            unnamed: "Ride", minutes: minutes
        )
        #expect(harder != eased)
        // Only the warm-up changes: the line still says that something does.
        var warmUp = Self.ride("Threshold 3 × 8", watts: 248)
        warmUp.segments[0].ergWatts = 150
        let segments = InterchangeBlockDiff.rideChangeText(
            old: Self.ride("Threshold 3 × 8", watts: 248), new: warmUp, unnamed: "Ride", minutes: minutes
        )
        #expect(segments.hasSuffix("segments changed"))

        let reordered = InterchangeBlockDiff.compared(
            old: Self.line(["Squat", "Bench Press"]), new: Self.line(["Bench Press", "Squat"])
        )
        #expect(reordered.change == .changed)
        #expect(reordered.orderChanged)
        #expect(reordered.exercises.isEmpty)

        let noted = InterchangeBlockDiff.compared(
            old: Self.line(["Squat"], note: "Heavy"), new: Self.line(["Squat"], note: "Easy, knee")
        )
        #expect(noted.noteChanged)
        #expect(noted.newNote == "Easy, knee")
        #expect(!noted.orderChanged)
    }
}
