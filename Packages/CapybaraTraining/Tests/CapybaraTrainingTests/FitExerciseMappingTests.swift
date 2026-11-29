import Testing
import Foundation
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `FitExerciseMapping` (issue #445): every catalog exercise has an explicit FIT category, so
/// Strava names and maps it; anything else falls back to `.unknown`.
@Suite("FitExerciseMapping")
struct FitExerciseMappingTests {

    @Test("Every catalog entry has a row, and the table has no row for a removed entry")
    func sr_bd4fafa3_ak_jzt3_tableCoversCatalog() {
        let slugs = Set(ExerciseCatalog.entries.map(\.slug))
        let rows = Set(FitExerciseMapping.categoryBySlug.keys)
        #expect(slugs.subtracting(rows).isEmpty, "missing: \(slugs.subtracting(rows).sorted())")
        #expect(rows.subtracting(slugs).isEmpty, "stale: \(rows.subtracting(slugs).sorted())")
    }

    @Test("The main lifts map to their own FIT families")
    func sr_bd4fafa3_ak_jzt3_mainLifts() {
        #expect(FitExerciseMapping.category(forCatalogKey: ExerciseCatalog.importKey(for: "squat")) == .squat)
        #expect(FitExerciseMapping.category(forCatalogKey: ExerciseCatalog.importKey(for: "bench")) == .benchPress)
        #expect(FitExerciseMapping.category(forCatalogKey: ExerciseCatalog.importKey(for: "deadlift")) == .deadlift)
    }

    @Test("No key, a foreign key or an unknown slug falls back to unknown")
    func sr_bd4fafa3_ak_jzt3_fallback() {
        #expect(FitExerciseMapping.category(forCatalogKey: nil) == .unknown)
        #expect(FitExerciseMapping.category(forCatalogKey: "squat") == .unknown)
        #expect(FitExerciseMapping.category(forCatalogKey: ExerciseCatalog.importKey(for: "no-such-lift")) == .unknown)
    }

    @Test("Raw values are the FIT profile's numbers")
    func sr_bd4fafa3_ak_jzt3_rawValues() {
        #expect(FitExerciseCategory.benchPress.rawValue == 0)
        #expect(FitExerciseCategory.squat.rawValue == 28)
        #expect(FitExerciseCategory.warmUp.rawValue == 31)
        #expect(FitExerciseCategory.unknown.rawValue == 65_534)
    }
}

/// Writes a sample strength `.fit` for the one manual check of issue #445: uploading it to
/// Strava shows whether exercises and sets arrive. Runs only when `CAPYBARA_FIT_SAMPLE_DIR` names
/// a directory, so a normal `swift test` writes nothing.
@Suite("FitSampleFile")
@MainActor
struct FitSampleFileTests {

    @Test(
        "Writes a sample strength workout to CAPYBARA_FIT_SAMPLE_DIR",
        .enabled(if: ProcessInfo.processInfo.environment["CAPYBARA_FIT_SAMPLE_DIR"] != nil)
    )
    func sr_bd4fafa3_ak_jzt3_writeSample() throws {
        let directory = try #require(ProcessInfo.processInfo.environment["CAPYBARA_FIT_SAMPLE_DIR"])
        let start = Date().addingTimeInterval(-3_600).rounded(toSeconds: 60)
        let plan: [(FitExerciseCategory, reps: Int?, weight: Double?, seconds: Double)] = [
            (.squat, 5, 100, 15), (.squat, 5, 100, 15), (.squat, 5, 100, 15),
            (.benchPress, 8, 80, 24), (.benchPress, 8, 80, 24),
            (.pullUp, 8, 10, 24), (.plank, nil, nil, 60), (.unknown, 12, 30, 36)
        ]
        var sets: [FitWorkout.WorkoutSet] = []
        var cursor = start.addingTimeInterval(120)
        for (category, reps, weight, seconds) in plan {
            sets.append(.init(kind: .active, start: cursor, durationSeconds: seconds,
                              repetitions: reps, weightKg: weight, category: category))
            cursor = cursor.addingTimeInterval(seconds)
            sets.append(.init(kind: .rest, start: cursor, durationSeconds: 150))
            cursor = cursor.addingTimeInterval(150)
        }
        sets.removeLast()   // no rest after the last set
        let end = cursor.addingTimeInterval(-150)
        let workout = FitWorkout(activity: .strengthTraining, start: start, end: end, sets: sets)
        let data = FitEncoder.encode(workout)
        _ = try FitTestDecoder.decode(data)
        let url = URL(fileURLWithPath: directory).appendingPathComponent("capybara-strength-sample.fit")
        try data.write(to: url)
    }
}

private extension Date {
    func rounded(toSeconds step: TimeInterval) -> Date {
        Date(timeIntervalSince1970: (timeIntervalSince1970 / step).rounded(.down) * step)
    }
}
