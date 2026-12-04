import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The catalog's systemic load per hard set (issue #862): the rubric values, their table in
/// tools/catalog/systemic-load.md, the one-time update of stores seeded before, and the export
/// column.
@Suite("Catalog systemic load")
@MainActor
struct CatalogSystemicLoadTests {

    private typealias SeededStore = (container: ModelContainer, byKey: [String: Exercise], all: [Exercise])

    /// Seeds the catalog into a fresh in-memory store. Keep the returned container alive.
    private func seeded() throws -> SeededStore {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        context.insert(profile)
        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        let all = try context.fetch(FetchDescriptor<Exercise>())
        let byKey = Dictionary(uniqueKeysWithValues: all.compactMap { exercise in
            exercise.catalogKey.map { ($0, exercise) }
        })
        return (container, byKey, all)
    }

    private func resolved(_ slug: String, in store: SeededStore) -> Double? {
        guard let exercise = store.byKey[ExerciseCatalog.importKey(for: slug)] else { return nil }
        return Strain.effectiveFactor(for: exercise, allMetrics: store.all)
    }

    // MARK: SR-c4d843 Rate each exercise's systemic load

    @Test("Named exercises carry their rubric value")
    func sr_94c4d843_ak_qx43_anchors() throws {
        let store = try seeded()
        let expected: [String: Double] = [
            "squat": 1.0, "squat-front": 1.0, "deadlift": 0.95, "good-morning": 0.8,
            "barbell-row": 0.7, "overhead-press": 0.7, "bench": 0.6, "hip-thrust": 0.6, "hack-squat": 0.6,
            "leg-press": 0.45, "pull-up": 0.45, "biceps-curl": 0.15, "lateral-raise": 0.05, "leg-curl": 0.05
        ]
        for (slug, value) in expected {
            #expect(resolved(slug, in: store) == value, "\(slug)")
        }
        #expect(ExerciseCatalog.entries.first { $0.slug == "biceps-curl" }?.name == "Barbell Curl")
    }

    /// One row of tools/catalog/systemic-load.md.
    private struct RubricRow {
        var slug: String
        var marks: [Int]
        var score: Int
        var value: Double
        var direct: Set<String>
    }

    /// Reads the rubric table from the repository (Tests/CapybaraTrainingTests → repository root).
    private func rubricRows() throws -> [RubricRow] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "tools/catalog/systemic-load.md")
        // The table's rows: lines starting with "|", minus the header and the separator line.
        let lines = try String(contentsOf: url, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("|") }
            .dropFirst(2)
        return try lines.map { line in
            let fields = tableFields(String(line))
            try #require(fields.count == 9, "\(line)")
            let marks = try fields[2...5].map { try #require(Int($0)) }
            return RubricRow(
                slug: fields[0], marks: marks, score: try #require(Int(fields[6])),
                value: try #require(Double(fields[7])),
                direct: Set(fields[8].split(separator: ";").map(String.init))
            )
        }
    }

    /// The cells of a Markdown table row, trimmed.
    private func tableFields(_ line: String) -> [String] {
        line.split(separator: "|", omittingEmptySubsequences: false)
            .dropFirst().dropLast()
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static let scoreTable: [Double] = [
        0.05, 0.05, 0.05, 0.15, 0.30, 0.35, 0.45, 0.60, 0.70, 0.80, 0.85, 0.95, 1.0
    ]

    @Test("The rubric table covers every lifting entry and agrees with the catalog")
    func sr_94c4d843_ak_s5cw_rubricTableMatchesCatalog() throws {
        let store = try seeded()
        let rows = try rubricRows()
        let lifting = Set(ExerciseCatalog.entries.filter { Strain.bearsStrain($0.kind) }.map(\.slug))
        #expect(Set(rows.map(\.slug)) == lifting)
        #expect(rows.count == lifting.count)
        for row in rows {
            #expect(row.marks.allSatisfy { (0...3).contains($0) }, "\(row.slug)")
            #expect(row.score == row.marks.reduce(0, +), "\(row.slug)")
            try #require(Self.scoreTable.indices.contains(row.score), "\(row.slug): score \(row.score)")
            #expect(abs(row.value - Self.scoreTable[row.score]) < 1e-9, "\(row.slug)")
            let catalog = try #require(resolved(row.slug, in: store), "\(row.slug)")
            #expect(abs(catalog - row.value) < 1e-9, "\(row.slug): catalog \(catalog), table \(row.value)")
            let exercise = try #require(store.byKey[ExerciseCatalog.importKey(for: row.slug)])
            let direct = MuscleSetCredit.directMuscles(
                shares: exercise.muscleShares,
                override: ExerciseCatalog.directMuscleOverride(catalogKey: exercise.catalogKey)
            )
            #expect(Set(direct.map(\.rawValue)) == row.direct, "\(row.slug)")
        }
    }

    @Test("A lifting exercise without any value gets its kind default 0.9, 0.85 or 0.2")
    func sr_94c4d843_ak_j87z_kindDefaults() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let kinds: [(ExerciseKind, Double)] = [(.mainLift, 0.9), (.variation, 0.85), (.accessory, 0.2)]
        let exercises = kinds.map { kind, _ in
            let exercise = Exercise()
            exercise.kind = kind
            context.insert(exercise)
            return exercise
        }
        for (exercise, (_, value)) in zip(exercises, kinds) {
            #expect(Strain.effectiveFactor(for: exercise, allMetrics: exercises) == value)
        }
    }

    // MARK: SR-e8b710 Bring stored catalog exercises to the new systemic load

    /// Puts the pre-#862 values back on a freshly seeded store, as a phone seeded before has them.
    private func rewindToOldValues(_ byKey: [String: Exercise]) {
        for (slug, change) in ExerciseCatalog.systemicLoadUpgrade {
            byKey[ExerciseCatalog.importKey(for: slug)]?.strainFactor = change.old
        }
    }

    @Test("Old catalog values, also an inheriting nil, move to the new systemic load")
    func sr_dfe8b710_ak_b9sk_oldValuesUpgrade() throws {
        let store = try seeded()
        rewindToOldValues(store.byKey)
        let squat = try #require(store.byKey["capy.exercise.squat"])
        let boxSquat = try #require(store.byKey["capy.exercise.box-squat"])
        #expect(squat.strainFactor == 0.95)
        #expect(boxSquat.strainFactor == nil)

        #expect(ExerciseCatalog.upgradeSystemicLoad(context: store.container.mainContext))
        for entry in ExerciseCatalog.entries {
            let exercise = try #require(store.byKey[ExerciseCatalog.importKey(for: entry.slug)])
            #expect(exercise.strainFactor == entry.strainFactor, "\(entry.slug)")
        }
        #expect(squat.strainFactor == 1.0)
        #expect(boxSquat.strainFactor == 0.95)

        // A built-in whose value the exercise screen cleared (warm-up and back) gets it too.
        let lateral = try #require(store.byKey["capy.exercise.lateral-raise"])
        lateral.strainFactor = nil
        #expect(ExerciseCatalog.upgradeSystemicLoad(context: store.container.mainContext))
        #expect(lateral.strainFactor == 0.05)
    }

    @Test("Changed values, own exercises and a catalog exercise turned warm-up stay as they were")
    func sr_dfe8b710_ak_wsw6_otherValuesStay() throws {
        let store = try seeded()
        let context = store.container.mainContext
        rewindToOldValues(store.byKey)
        let bench = try #require(store.byKey["capy.exercise.bench"])
        bench.strainFactor = 0.5                     // adjusted, not the old 0.65
        let lateral = try #require(store.byKey["capy.exercise.lateral-raise"])
        let lateralOld = try #require(ExerciseCatalog.systemicLoadUpgrade["lateral-raise"]?.old)
        lateral.kind = .warmUp                       // the athlete made it a warm-up
        let own = Exercise()
        own.name = "Squat"
        own.kind = .mainLift
        own.strainFactor = 0.95                      // the old squat value, but not a built-in
        context.insert(own)

        #expect(ExerciseCatalog.upgradeSystemicLoad(context: context))
        #expect(bench.strainFactor == 0.5)
        #expect(lateral.strainFactor == lateralOld)
        #expect(own.strainFactor == 0.95)
        #expect(store.byKey["capy.exercise.squat"]?.strainFactor == 1.0)
    }

    @Test("Running again keeps the update; old values restored from a backup move again")
    func sr_dfe8b710_ak_h6b5_repeatAndRestore() throws {
        let store = try seeded()
        let context = store.container.mainContext
        rewindToOldValues(store.byKey)
        #expect(ExerciseCatalog.upgradeSystemicLoad(context: context))
        let deadlift = try #require(store.byKey["capy.exercise.deadlift"])
        #expect(deadlift.strainFactor == 0.95)

        #expect(ExerciseCatalog.upgradeSystemicLoad(context: context))
        #expect(deadlift.strainFactor == 0.95)       // not mistaken for anything old

        rewindToOldValues(store.byKey)               // a restored backup from before #862
        #expect(deadlift.strainFactor == 1.0)
        #expect(ExerciseCatalog.upgradeSystemicLoad(context: context))
        #expect(deadlift.strainFactor == 0.95)
        #expect(store.byKey["capy.exercise.bench"]?.strainFactor == 0.6)
    }

    // MARK: SR-7e52ba Export each exercise's systemic load

    @Test("The export's systemicLoad column holds the resolved value, null for movement work")
    func sr_817e52ba_ak_m35v_exportColumn() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        func make(_ kind: ExerciseKind, strain: Double? = nil, base: UUID? = nil) -> Exercise {
            let exercise = Exercise()
            exercise.name = "\(kind)"
            exercise.kind = kind
            exercise.strainFactor = strain
            exercise.oneRMBaseExerciseId = base
            context.insert(exercise)
            return exercise
        }
        let main = make(.mainLift, strain: 0.95)
        let variation = make(.variation, base: main.id)
        let accessory = make(.accessory)
        let warmUp = make(.warmUp)
        let library = [main, variation, accessory, warmUp]
        let records = library.map { InterchangeExportBuilder.exerciseRecord($0, library: library) }
        #expect(records.map(\.systemicLoad) == [0.95, 0.95, 0.2, nil])

        let rows = InterchangeCompactExport.exerciseRows(records)
        let column = try #require(InterchangeCompactExport.Columns().exercises.firstIndex(of: "systemicLoad"))
        #expect(rows.map { $0[column] } == [.double(0.95), .double(0.95), .double(0.2), .null])
    }
}
