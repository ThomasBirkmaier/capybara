import Testing
import Foundation
@testable import CapybaraTraining

/// Live review K-3, K-5: staged session input survives the screen and a relaunch.
@Suite("SessionDraftStore and TrainingSessionModel.Draft")
struct SessionDraftStoreTests {

    private func makeDefaults() -> UserDefaults {
        let name = "SessionDraftStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func sampleDraft(setID: UUID) -> TrainingSessionModel.Draft {
        TrainingSessionModel.Draft(
            pending: [setID: .init(weight: 102.5, reps: 5, rpe: 8.5)],
            touched: [setID],
            targetWeights: [setID: 100],
            deleted: [UUID(): [.init(
                setIndex: 2, reps: 5, weight: 100, rpe: 8, completedAt: Date(timeIntervalSince1970: 10),
                pending: nil, wasTouched: false, targetWeight: nil
            )]]
        )
    }

    @Test("A saved draft loads back for its day only")
    func sr_373c24d0_ak_b13y_saveAndLoad() {
        let store = SessionDraftStore(defaults: makeDefaults())
        let day = UUID()
        let draft = sampleDraft(setID: UUID())

        store.save(draft, dayID: day)

        #expect(store.load(dayID: day) == draft)
        #expect(store.load(dayID: UUID()) == nil)
    }

    @Test("An empty draft and remove both drop the day's entry")
    func sr_373c24d0_ak_b13y_emptyDraftAndRemoveDrop() {
        let store = SessionDraftStore(defaults: makeDefaults())
        let day = UUID()
        store.save(sampleDraft(setID: UUID()), dayID: day)
        store.save(TrainingSessionModel.Draft(), dayID: day)
        #expect(store.load(dayID: day) == nil)

        store.save(sampleDraft(setID: UUID()), dayID: day)
        store.remove(dayID: day)
        #expect(store.load(dayID: day) == nil)
    }

    @Test("Only the newest entries are kept")
    func sr_373c24d0_ak_b13y_keepsNewestEntries() {
        let store = SessionDraftStore(defaults: makeDefaults())
        let days = (0..<(SessionDraftStore.maxEntries + 2)).map { _ in UUID() }
        for (index, day) in days.enumerated() {
            store.save(sampleDraft(setID: UUID()), dayID: day, now: Date(timeIntervalSince1970: Double(index)))
        }
        #expect(store.load(dayID: days[0]) == nil)
        #expect(store.load(dayID: days[1]) == nil)
        #expect(store.load(dayID: days[days.count - 1]) != nil)
    }

    @Test("Merging restores open sets' values and touched marks over what the screen staged, and skips logged sets")
    @MainActor
    func sr_373c24d0_ak_x81y_mergeRestoresOpenSetsOnly() {
        let openSet = UUID()
        let loggedSet = UUID()
        let stored = TrainingSessionModel.Draft(
            pending: [
                openSet: .init(weight: 105, reps: 3, rpe: 9),
                loggedSet: .init(weight: 80, reps: 5, rpe: 7)
            ],
            touched: [openSet, loggedSet],
            targetWeights: [openSet: 100, UUID(): 50]
        )
        let model = TrainingSessionModel()
        // A day-form suggestion restored first staged its own weight on the open set.
        model.pending[openSet] = .init(weight: 97.5, reps: 5, rpe: 8)

        model.merge(stored, openSetIDs: [openSet], liveSetIDs: [openSet, loggedSet])

        #expect(model.pending[openSet] == .init(weight: 105, reps: 3, rpe: 9))
        #expect(model.pending[loggedSet] == nil)
        #expect(model.touched == [openSet])
        #expect(model.targetWeights == [openSet: 100])
        #expect(model.draft.pending.count == 1)
    }
}
