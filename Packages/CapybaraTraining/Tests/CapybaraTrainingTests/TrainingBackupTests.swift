import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #558: the backup carries every stored value and a restore puts exactly that back —
/// all or nothing.
@MainActor
@Suite("TrainingBackup")
struct TrainingBackupTests {

    @Test("A backup restored into another store gives back every value")
    func sr_89a26c07_ak_fwkx_roundTripRestoresEverything() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let created = Date(timeIntervalSinceReferenceDate: 800_000_000.123)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, createdAt: created, appVersion: "1.0 (1)")

        let target = try TestSchema.makeContainer()
        // Something already there, as after a fresh install: it must be gone afterwards.
        let stray = AthleteProfile()
        stray.name = "Fresh install"
        target.mainContext.insert(stray)
        target.mainContext.saveChanges()

        let decoded = try TrainingBackup.decode(backup.encoded())
        // Issue #592: the activities' series come from beside the file.
        let series = try TrainingBackupActivityFiles.series(ids: backup.activityIDsWithSeries, in: source.mainContext)
        #expect(series.count == 1)
        try TrainingBackupRestorer.restore(decoded, into: target.mainContext, activitySeries: series)

        let again = try TrainingBackupBuilder.build(context: target.mainContext, createdAt: created, appVersion: "1.0 (1)")
        #expect(TrainingBackupFixture.normalized(again) == TrainingBackupFixture.normalized(backup))
        #expect(try target.mainContext.fetchCount(FetchDescriptor<AthleteProfile>()) == 1)
    }

    @Test("A restore rebuilds the links the app navigates")
    func sr_89a26c07_ak_fwkx_restoreRebuildsRelationships() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")

        let target = try TestSchema.makeContainer()
        try TrainingBackupRestorer.restore(backup, into: target.mainContext)

        let block = try #require(try target.mainContext.fetch(FetchDescriptor<TrainingBlock>()).first)
        let day = try #require(block.allDays.first { $0.status == .completed })
        let slot = try #require(day.sortedExercises.first)
        #expect(slot.sortedLoggedSets.count == 2)
        #expect(slot.exercise?.name == "Squat")
        #expect(slot.exercise?.category?.parent?.name == "Main lifts")
        let sourceProfile = try #require(try source.mainContext.fetch(FetchDescriptor<AthleteProfile>()).first)
        #expect(block.profile?.exercises.count == sourceProfile.exercises.count)
        #expect(day.rideSamplesData == Data([9, 9, 9]))
    }

    @Test("A damaged backup is refused and the store stays as it was")
    func sr_7d21a6be_ak_nbn9_brokenBackupChangesNothing() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        var backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        backup.loggedSets[0].exerciseId = UUID()

        let target = try TestSchema.makeContainer()
        let existing = AthleteProfile()
        existing.name = "Keep me"
        target.mainContext.insert(existing)
        target.mainContext.saveChanges()

        #expect(throws: TrainingBackupRestorer.RestoreError.brokenLink("set exercise")) {
            try TrainingBackupRestorer.restore(backup, into: target.mainContext)
        }
        let profiles = try target.mainContext.fetch(FetchDescriptor<AthleteProfile>())
        #expect(profiles.map(\.name) == ["Keep me"])
    }

    @Test("Duplicate ids and a missing profile are refused")
    func sr_7d21a6be_ak_nbn9_invalidBackupsAreRefused() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")

        var duplicated = backup
        duplicated.loggedSets.append(backup.loggedSets[0])
        #expect(throws: TrainingBackupRestorer.RestoreError.duplicateId("sets")) {
            try TrainingBackupRestorer.validate(duplicated)
        }

        var empty = backup
        empty.profiles = []
        #expect(throws: TrainingBackupRestorer.RestoreError.noProfile) {
            try TrainingBackupRestorer.validate(empty)
        }
    }

    @Test("A number that isn't finite comes back from a backup file as 0 or nothing (code review E6)")
    func sr_7d21a6be_ak_xpcb_nonFiniteNumbersReplaced() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        var backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        try #require(!backup.loggedSets.isEmpty && !backup.plannedExercises.isEmpty && !backup.exercises.isEmpty)
        backup.loggedSets[0].weight = .nan
        backup.loggedSets[0].rpe = .infinity
        backup.plannedExercises[0].targetRPE = -.infinity
        backup.exercises[0].oneRMFactor = .nan

        let read = try TrainingBackup.decode(try backup.fileData())
        #expect(read.loggedSets[0].weight == 0)
        #expect(read.loggedSets[0].rpe == nil)
        #expect(read.plannedExercises[0].targetRPE == 0)
        #expect(read.exercises[0].oneRMFactor == nil)
        #expect(read.loggedSets.dropFirst().map(\.weight) == backup.loggedSets.dropFirst().map(\.weight))
        #expect(read.exercises.dropFirst().map(\.oneRMFactor) == backup.exercises.dropFirst().map(\.oneRMFactor))

        let target = try TestSchema.makeContainer()
        try TrainingBackupRestorer.restore(read, into: target.mainContext)
        let sets = try target.mainContext.fetch(FetchDescriptor<LoggedSet>())
        #expect(sets.allSatisfy { $0.weight.isFinite && ($0.rpe?.isFinite ?? true) })
    }

    @Test("Categories that are each other's parent are refused, the store stays as it was (#891)")
    func sr_7d21a6be_ak_xwm7_categoryLoopIsRefused() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        try #require(backup.categories.count >= 2)

        var looped = backup
        looped.categories[0].parentId = backup.categories[1].id
        looped.categories[1].parentId = backup.categories[0].id
        #expect(throws: TrainingBackupRestorer.RestoreError.brokenLink("category parent")) {
            try TrainingBackupRestorer.validate(looped)
        }
        var own = backup
        own.categories[0].parentId = backup.categories[0].id
        #expect(throws: TrainingBackupRestorer.RestoreError.brokenLink("category parent")) {
            try TrainingBackupRestorer.validate(own)
        }

        let target = try TestSchema.makeContainer()
        let keep = AthleteProfile()
        keep.name = "Keep me"
        target.mainContext.insert(keep)
        target.mainContext.saveChanges()
        #expect(throws: TrainingBackupRestorer.RestoreError.brokenLink("category parent")) {
            try TrainingBackupRestorer.restore(looped, into: target.mainContext)
        }
        let profiles = try target.mainContext.fetch(FetchDescriptor<AthleteProfile>())
        #expect(profiles.map(\.name) == ["Keep me"])
        try TrainingBackupRestorer.validate(backup)
    }

    @Test("Coached athletes come back coached, the own profile comes back own (issue #579)")
    func sr_89a26c07_ak_ynxb_coachedAthletesRoundTrip() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        try source.mainContext.save()
        let annaID = try AthleteRoster.addCoachedAthlete(named: "Anna", container: source)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        #expect(backup.profiles.first { $0.id == annaID }?.isCoachedAthlete == true)
        #expect(backup.profiles.first { $0.id != annaID }?.isCoachedAthlete == false)

        let target = try TestSchema.makeContainer()
        try TrainingBackupRestorer.restore(TrainingBackup.decode(backup.encoded()), into: target.mainContext)

        let profiles = try target.mainContext.fetch(FetchDescriptor<AthleteProfile>())
        #expect(profiles.ownProfile?.name == "Alex")
        #expect(profiles.coachedAthletes.map(\.id) == [annaID])
        let annasExercises = try target.mainContext.fetch(FetchDescriptor<Exercise>())
            .filter { $0.profile?.id == annaID }
        #expect(!annasExercises.isEmpty)
    }

    @Test("A backup from before issue #579 restores its profile as the own one")
    func sr_89a26c07_ak_ynxb_olderBackupRestoresAsOwn() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        // The same file as an app from before #579 wrote it: no `isCoachedAthlete` key at all.
        var object = try #require(try JSONSerialization.jsonObject(with: backup.encoded()) as? [String: Any])
        let profiles = try #require(object["profiles"] as? [[String: Any]])
        #expect(profiles.allSatisfy { $0["isCoachedAthlete"] != nil })
        object["profiles"] = profiles.map { profile in profile.filter { $0.key != "isCoachedAthlete" } }
        let old = try JSONSerialization.data(withJSONObject: object)

        let target = try TestSchema.makeContainer()
        try TrainingBackupRestorer.restore(TrainingBackup.decode(old), into: target.mainContext)
        let restored = try target.mainContext.fetch(FetchDescriptor<AthleteProfile>())
        #expect(restored.count == 1)
        #expect(restored.ownProfile?.name == "Alex")
        #expect(restored.ownProfile?.sortOrder == 2)
        #expect(restored.coachedAthletes.isEmpty)
    }

    @Test("A backup holding only coached athletes is refused")
    func sr_89a26c07_ak_ynxb_coachedOnlyBackupIsRefused() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        var backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        backup.profiles[0].isCoachedAthlete = true
        #expect(throws: TrainingBackupRestorer.RestoreError.noProfile) {
            try TrainingBackupRestorer.validate(backup)
        }
    }

    @Test("The file is compressed JSON; plain files from before still read (performance review H5)")
    func sr_33cd5582_ak_t11m_compressedFile() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")

        let file = try backup.fileData()
        let json = try backup.encoded()
        #expect(file.starts(with: TrainingBackup.checkedMagic))
        #expect(file.count < json.count)
        #expect(try TrainingBackup.json(ofFile: file) == json)
        #expect(try TrainingBackup.decode(file).encoded() == json)
        #expect(try TrainingBackup.decode(json).encoded() == json)
        // Compressed without a checksum, as before issue #1114.
        let unchecked = TrainingBackup.compressedMagic + file.dropFirst(TrainingBackup.checkedMagic.count + 4)
        #expect(try TrainingBackup.decode(unchecked).encoded() == json)

        // A damaged compressed file is no backup, not a crash.
        #expect(throws: TrainingBackup.CodingError.notABackup) {
            try TrainingBackup.decode(TrainingBackup.compressedMagic + Data([1, 2, 3, 4]))
        }
        #expect(throws: TrainingBackup.CodingError.notABackup) {
            try TrainingBackup.decode(unchecked.prefix(unchecked.count / 2))
        }
    }

    @Test("A backup file with any flipped bit or a missing end is refused as damaged")
    func sr_7d21a6be_ak_vdvn_checksum() throws {
        // The standard check value of CRC-32.
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let file = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test").fileData()
        for position in stride(from: 4, to: file.count, by: max(1, file.count / 200)) {
            var damaged = file
            damaged[position] ^= UInt8(1 << (position % 8))
            #expect(throws: TrainingBackup.CodingError.damaged) { try TrainingBackup.decode(damaged) }
        }
        for length in [4, 7, 8, file.count / 2, file.count - 1] {
            #expect(throws: TrainingBackup.CodingError.damaged) { try TrainingBackup.decode(file.prefix(length)) }
        }
    }

    @Test("Read in steps, the backup is the same; a save while reading interrupts it (performance review H5)")
    func sr_33cd5582_ak_t11m_buildInSteps() async throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let created = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let whole = try TrainingBackupBuilder.build(context: source.mainContext, createdAt: created, appVersion: "test")
        let stepped = try await TrainingBackupBuilder.buildInSteps(
            context: source.mainContext, createdAt: created, appVersion: "test", step: 1
        )
        #expect(try stepped.encoded() == whole.encoded())

        var pauses = 0
        var interrupted = false
        do {
            _ = try await TrainingBackupBuilder.buildInSteps(
                context: source.mainContext, appVersion: "test", step: 1,
                afterPause: {
                    pauses += 1
                    guard pauses == 2 else { return }
                    let profile = AthleteProfile()
                    profile.name = "Saved while reading"
                    source.mainContext.insert(profile)
                    source.mainContext.saveChanges()
                }
            )
        } catch is TrainingBackupBuilder.Interrupted {
            interrupted = true
        }
        #expect(interrupted)
        #expect(pauses == 2)
    }

    /// Issue #895 (review L20): a change not yet saved can land between two of the steps, so a
    /// planned exercise points at an exercise the backup didn't read. That backup wouldn't restore.
    @Test("A backup whose links don't fit together isn't written but built again; then the error shows")
    func sr_33cd5582_ak_fzz1_checkedBeforeWriting() async throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        source.mainContext.autosaveEnabled = false
        // Fixture: 1 profile, 2 categories, 2 exercises; after the 4th pause the exercises are read.
        var pauses = 0
        var reason: (any Error)?
        do {
            _ = try await TrainingBackupBuilder.buildInSteps(
                context: source.mainContext, appVersion: "test", step: 1,
                afterPause: {
                    pauses += 1
                    guard pauses == 4 else { return }
                    let exercise = Exercise()
                    exercise.name = "Added while reading"
                    source.mainContext.insert(exercise)
                    let slot = PlannedExercise()
                    source.mainContext.insert(slot)
                    slot.exercise = exercise
                }
            )
        } catch let error as TrainingBackupBuilder.Inconsistent {
            reason = error.reason
        }
        #expect(reason as? TrainingBackupRestorer.RestoreError == .brokenLink("planned exercise"))

        // Built again a few times in a row; once that runs out it waits, and shows the error.
        var retries = TrainingBackupBuildRetries()
        let tries = (0..<TrainingBackupBuildRetries.limit).map { _ in retries.next(inconsistent: true) }
        #expect(tries == Array(repeating: .retry, count: TrainingBackupBuildRetries.limit))
        let afterLimit = retries.next(inconsistent: true)
        #expect(afterLimit == .report)
        let afterReport = retries.next(inconsistent: true)
        #expect(afterReport == .retry)
        // Saves interrupting every try only leave the change pending.
        var interrupted = TrainingBackupBuildRetries()
        for _ in 0..<TrainingBackupBuildRetries.limit { _ = interrupted.next(inconsistent: false) }
        let afterSaves = interrupted.next(inconsistent: false)
        #expect(afterSaves == .wait)
        // A backup that was written starts the count again.
        retries.succeeded()
        let again = (0..<TrainingBackupBuildRetries.limit).map { _ in retries.next(inconsistent: true) }
        #expect(!again.contains(.report))
    }

    @Test("A backup from a newer app is refused with a note to update first; one without the mark opens")
    func sr_89a26c07_ak_c62s_newerAppRefused() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        var backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        #expect(backup.schemaVersion == TrainingBackup.currentSchemaVersion)
        #expect(try TrainingBackup.decode(backup.fileData()) == backup)

        backup.schemaVersion = TrainingBackup.currentSchemaVersion + 1
        #expect(throws: TrainingBackup.CodingError.newerApp) {
            try TrainingBackup.decode(backup.fileData())
        }
        // Backups from app 2.6 and before carry no mark.
        backup.schemaVersion = nil
        #expect(try TrainingBackup.decode(backup.fileData()).schemaVersion == nil)
    }

    @Test("Other files and newer formats are refused when reading")
    func sr_7d21a6be_ak_nbn9_decodeRefusesForeignFiles() throws {
        #expect(throws: TrainingBackup.CodingError.notABackup) {
            try TrainingBackup.decode(Data(#"{"format":"capybara.export","formatVersion":2}"#.utf8))
        }
        #expect(throws: TrainingBackup.CodingError.notABackup) {
            try TrainingBackup.decode(Data("not json".utf8))
        }
        #expect(throws: TrainingBackup.CodingError.newerFormat(2)) {
            try TrainingBackup.decode(Data(#"{"format":"capybara.backup","formatVersion":2}"#.utf8))
        }
    }

    @Test("The summary's finished days leave out days that are only planned or skipped")
    func sr_7d21a6be_ak_spd8_summaryCountsOnlyFinishedDays() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let cycle = try #require(try source.mainContext.fetch(FetchDescriptor<TrainingCycle>()).first)
        for status in [TrainingDayStatus.planned, .planned, .skipped] {
            let day = TrainingDay()
            day.status = status
            source.mainContext.insert(day)
            day.cycle = cycle
        }
        source.mainContext.saveChanges()
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        #expect(backup.days.count >= 4)
        #expect(backup.summary.completedDayCount == 1)
    }

    @Test("The summary counts blocks, finished days and sets")
    func sr_7d21a6be_ak_spd8_summaryCounts() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let summary = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test").summary
        #expect(summary.blockCount == 1)
        #expect(summary.completedDayCount == 1)
        #expect(summary.loggedSetCount == 2)
    }

    @Test("An activity's series stays out of the file and comes back from beside it or from the store (issue #592)")
    func sr_89a26c07_ak_ww7v_activitySeriesRestore() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        let json = try #require(String(data: backup.encoded(), encoding: .utf8))
        #expect(!json.contains("seriesData"))
        #expect(backup.activityIDsWithSeries.count == 1)
        #expect(backup.summary.activityCount == 1)
        let id = try #require(backup.activityIDsWithSeries.first)
        #expect(TrainingBackupActivityFiles.activityID(fromFileName: TrainingBackupActivityFiles.fileName(for: id)) == id)
        #expect(TrainingBackupActivityFiles.activityID(fromFileName: "notes.txt") == nil)

        // Beside the file.
        let target = try TestSchema.makeContainer()
        try TrainingBackupRestorer.restore(backup, into: target.mainContext, activitySeries: [id: Data([7, 7])])
        var restored = try #require(try target.mainContext.fetch(FetchDescriptor<ExternalActivity>()).first)
        #expect(restored.seriesData == Data([7, 7]))
        #expect(restored.sport == .ride)
        #expect(restored.source == .stravaArchive)

        // Not beside it: the same activity already in the store keeps its series.
        try TrainingBackupRestorer.restore(backup, into: target.mainContext)
        restored = try #require(try target.mainContext.fetch(FetchDescriptor<ExternalActivity>()).first)
        #expect(restored.seriesData == Data([7, 7]))

        // Issue #637: the store's series also wins over an older one from beside the files.
        try TrainingBackupRestorer.restore(backup, into: target.mainContext, activitySeries: [id: Data([8, 8])])
        restored = try #require(try target.mainContext.fetch(FetchDescriptor<ExternalActivity>()).first)
        #expect(restored.seriesData == Data([7, 7]))

        // Neither: the summary comes back without a series.
        let fresh = try TestSchema.makeContainer()
        try TrainingBackupRestorer.restore(backup, into: fresh.mainContext)
        restored = try #require(try fresh.mainContext.fetch(FetchDescriptor<ExternalActivity>()).first)
        #expect(restored.seriesData == nil)
        #expect(restored.name == "Morning Ride")
        #expect(try fresh.mainContext.fetchCount(FetchDescriptor<ExternalActivity>()) == 1)
    }

    @Test("A series a restore can't find stays expected and comes back once its file is there (issue #637)")
    func sr_89a26c07_ak_ww7v_missingSeriesStaysExpected() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        let id = try #require(backup.activityIDsWithSeries.first)

        // The confirmation counts it: neither beside the file nor in the (fresh) store.
        let fresh = try TestSchema.makeContainer()
        #expect(try TrainingBackupRestorer.activitiesMissingSeries(
            for: backup, activitySeries: [:], in: fresh.mainContext
        ) == [id])
        #expect(try TrainingBackupRestorer.activitiesMissingSeries(
            for: backup, activitySeries: [id: Data([1])], in: fresh.mainContext
        ).isEmpty)
        // A store that still holds the same activity's series has it.
        #expect(try TrainingBackupRestorer.activitiesMissingSeries(
            for: backup, activitySeries: [:], in: source.mainContext
        ).isEmpty)

        let missing = try TrainingBackupRestorer.restore(backup, into: fresh.mainContext)
        #expect(missing == [id])
        let restored = try #require(try fresh.mainContext.fetch(FetchDescriptor<ExternalActivity>()).first)
        #expect(restored.seriesData == nil)
        #expect(restored.seriesMissing)
        #expect(try TrainingBackupActivityFiles.idsMissingSeries(in: fresh.mainContext) == [id])

        // The backup written right after the restore still expects the file.
        let after = try TrainingBackupBuilder.build(context: fresh.mainContext, appVersion: "test")
        #expect(after.activityIDsWithSeries == [id])

        // A damaged file doesn't end the wait; a good one does.
        #expect(try TrainingBackupActivityFiles.fillMissingSeries([id: Data([4, 5, 6])], in: fresh.mainContext) == 0)
        #expect(restored.seriesMissing)
        let start = Date(timeIntervalSinceReferenceDate: 700_400_000)
        let good = try ActivitySeries(
            points: [ActivityPoint(time: start, heartRate: 120, power: 200)], start: start
        ).encoded()
        #expect(try TrainingBackupActivityFiles.fillMissingSeries([id: good], in: fresh.mainContext) == 1)
        #expect(restored.seriesData == good)
        #expect(!restored.seriesMissing)
        #expect(try TrainingBackupActivityFiles.idsMissingSeries(in: fresh.mainContext).isEmpty)

        // Restored with its series, nothing is missing.
        let complete = try TestSchema.makeContainer()
        #expect(try TrainingBackupRestorer.restore(backup, into: complete.mainContext, activitySeries: [id: good]).isEmpty)
        let full = try #require(try complete.mainContext.fetch(FetchDescriptor<ExternalActivity>()).first)
        #expect(!full.seriesMissing)

        // Giving up on a file that can't come back ends the expectation.
        let givenUp = try TestSchema.makeContainer()
        try TrainingBackupRestorer.restore(backup, into: givenUp.mainContext)
        #expect(try TrainingBackupActivityFiles.stopWaitingForMissingSeries(in: givenUp.mainContext) == 1)
        #expect(try TrainingBackupActivityFiles.idsMissingSeries(in: givenUp.mainContext).isEmpty)
        #expect(try TrainingBackupBuilder.build(context: givenUp.mainContext, appVersion: "test").activityIDsWithSeries.isEmpty)
    }

    @Test("Settings and applied data fixes travel in the file; older backups have neither (issue #637)")
    func sr_89a26c07_ak_d515_settingsAndDataFixesRoundTrip() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let settings = TrainingBackup.Settings(
            unitSystem: "lb", weightStepKg: 1.25, weightStepLb: 5, restTimerSound: false,
            restDurations: "abc", calendarTravelTimeMinutes: 15, calendarStrengthStartMinute: 1_080,
            calendarRideStartMinute: -1, freeRideLastErgWatts: 180
        )
        let backup = try TrainingBackupBuilder.build(
            context: source.mainContext, appVersion: "test",
            settings: settings, appliedDataFixes: ["fix.a.v1", "fix.b.v1"]
        )
        let decoded = try TrainingBackup.decode(backup.encoded())
        #expect(decoded.settings == settings)
        #expect(decoded.appliedDataFixes == ["fix.a.v1", "fix.b.v1"])

        // Unset values stay out of the file.
        let sparse = try TrainingBackupBuilder.build(
            context: source.mainContext, appVersion: "test", settings: TrainingBackup.Settings(weightStepKg: 3.75)
        )
        let json = try #require(String(data: sparse.encoded(), encoding: .utf8))
        #expect(json.contains("\"settings\":{\"weightStepKg\":3.75}"))
        #expect(!json.contains("unitSystem"))
        #expect(!json.contains("appliedDataFixes"))

        var object = try #require(try JSONSerialization.jsonObject(with: backup.encoded()) as? [String: Any])
        object["settings"] = nil
        object["appliedDataFixes"] = nil
        let old = try TrainingBackup.decode(JSONSerialization.data(withJSONObject: object))
        #expect(old.settings == nil)
        #expect(old.appliedDataFixes == nil)
    }

    @Test("A backup from before issue #592 restores without activities and clears imported ones")
    func sr_89a26c07_ak_ww7v_olderBackupWithoutActivities() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        var object = try #require(try JSONSerialization.jsonObject(with: backup.encoded()) as? [String: Any])
        object["activities"] = nil
        let old = try TrainingBackup.decode(JSONSerialization.data(withJSONObject: object))
        #expect(old.activities == nil)
        #expect(old.summary.activityCount == 0)

        try TrainingBackupRestorer.restore(old, into: source.mainContext)
        #expect(try source.mainContext.fetchCount(FetchDescriptor<ExternalActivity>()) == 0)
    }

    @Test("Duplicate activity ids are refused (issue #592)")
    func sr_89a26c07_ak_ww7v_duplicateActivityIDsAreRefused() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        var backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        let activity = try #require(backup.activities?.first)
        backup.activities?.append(activity)
        #expect(throws: TrainingBackupRestorer.RestoreError.duplicateId("activities")) {
            try TrainingBackupRestorer.validate(backup)
        }
    }

    /// Every stored property of every model is in the backup: a new property fails here until
    /// `TrainingBackup`, the builder and the restorer carry it (and the docs name it).
    @Test("The backup covers every stored property of the schema")
    func sr_89a26c07_ak_fwkx_coversTheSchema() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")
        let json = try #require(try JSONSerialization.jsonObject(with: backup.encoded()) as? [String: Any])

        let listForEntity = [
            "AthleteProfile": "profiles", "ExerciseCategory": "categories", "Exercise": "exercises",
            "StrengthSnapshot": "strengthSnapshots", "TrainingBlock": "blocks", "TrainingCycle": "cycles",
            "TrainingDay": "days", "PlannedExercise": "plannedExercises", "LoggedSet": "loggedSets",
            "ExternalActivity": "activities"
        ]
        #expect(Set(PersistenceController.schema.entities.map(\.name)) == Set(listForEntity.keys))

        for entity in PersistenceController.schema.entities {
            let list = try #require(listForEntity[entity.name])
            let records = try #require(json[list] as? [[String: Any]], "\(list)")
            // The union over all records: a bare record in the fixture omits its nil values.
            let keys = Set(records.flatMap(\.keys))
            let attributes = Set(entity.attributes.map(\.name))
            let relationships = Set(entity.relationships.map(\.name))

            var covered = Set<String>()
            for key in keys {
                if attributes.contains(key) {
                    covered.insert(key)
                } else if key.hasSuffix("Id"), relationships.contains(String(key.dropLast(2))) {
                    covered.insert(String(key.dropLast(2)))
                } else if let relationship = TrainingBackupFixture.listedToMany[key] {
                    covered.insert(relationship)
                } else if let stored = TrainingBackupFixture.storedBesideFile[key] {
                    covered.formUnion(stored)
                } else {
                    Issue.record("\(entity.name): backup key \(key) matches no stored property")
                }
            }
            covered.formUnion(TrainingBackupFixture.rebuiltToMany[entity.name] ?? [])
            covered.formUnion(TrainingBackupFixture.derived[entity.name] ?? [])
            #expect(covered == attributes.union(relationships), "\(entity.name)")
        }
    }
}

/// Issue #558: the backup's file names and when it writes and prunes.
@Suite("TrainingBackupPolicy")
struct TrainingBackupPolicyTests {
    private let utc = TimeZone(identifier: "UTC") ?? .current
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    @Test("A file name is UTC and reads back as its date; other names don't")
    func sr_33cd5582_ak_t11m_fileNameRoundTrip() {
        let name = TrainingBackupPolicy.fileName(for: date(24, 9, 12))
        #expect(name == "Capybara-Backup 2026-11-24 09-12-00Z.capybackup")
        #expect(TrainingBackupPolicy.date(fromFileName: name) == date(24, 9, 12))
        #expect(TrainingBackupPolicy.date(fromFileName: "capybara-context.json") == nil)
        #expect(TrainingBackupPolicy.date(fromFileName: "Capybara-Backup notes.capybackup") == nil)
    }

    @Test("Finish and Back up now always write")
    func sr_33cd5582_ak_g7tr_finishAndManualAlwaysWrite() {
        for trigger in [TrainingBackupPolicy.Trigger.sessionEnded, .manual] {
            #expect(TrainingBackupPolicy.shouldBackUp(
                trigger, hasChanges: false, sessionRunning: true, lastBackupAt: date(24, 9), now: date(24, 9, 1)
            ))
        }
    }

    @Test("Backgrounding writes only changes, and during a session at most every 30 minutes")
    func sr_33cd5582_ak_g7tr_backgroundRules() {
        #expect(!TrainingBackupPolicy.shouldBackUp(
            .background, hasChanges: false, sessionRunning: false, lastBackupAt: nil, now: date(24, 9)
        ))
        #expect(TrainingBackupPolicy.shouldBackUp(
            .background, hasChanges: true, sessionRunning: false, lastBackupAt: date(24, 9), now: date(24, 9, 1)
        ))
        #expect(!TrainingBackupPolicy.shouldBackUp(
            .background, hasChanges: true, sessionRunning: true, lastBackupAt: date(24, 9), now: date(24, 9, 29)
        ))
        #expect(TrainingBackupPolicy.shouldBackUp(
            .background, hasChanges: true, sessionRunning: true, lastBackupAt: date(24, 9), now: date(24, 9, 30)
        ))
        #expect(TrainingBackupPolicy.shouldBackUp(
            .background, hasChanges: true, sessionRunning: true, lastBackupAt: nil, now: date(24, 9)
        ))
    }

    @Test("Pruning keeps the 3 newest and the newest of each of the last 14 days")
    func sr_33cd5582_ak_x9c6_pruning() {
        let name = { (day: Int, hour: Int) in TrainingBackupPolicy.fileName(for: date(day, hour)) }
        let names = [
            name(24, 12), name(24, 11), name(24, 10), name(24, 9),  // today: 3 newest kept, 09:00 goes
            name(23, 20), name(23, 8),                              // yesterday: 20:00 kept
            name(11, 7),                                            // 14th day back: kept
            name(10, 7),                                            // 15th day back: goes
            "notes.txt", "capybara-history.json"
        ]
        let deleted = TrainingBackupPolicy.filesToDelete(names, now: date(24, 13), calendar: calendar)
        #expect(Set(deleted) == [name(24, 9), name(23, 8), name(10, 7)])
    }

    @Test("A day of empty backups after a reinstall never pushes out yesterday's")
    func sr_33cd5582_ak_x9c6_reinstallDayKeepsYesterday() {
        let name = { (day: Int, hour: Int) in TrainingBackupPolicy.fileName(for: date(day, hour)) }
        let names = [name(23, 20)] + (8...20).map { name(24, $0) }
        let deleted = TrainingBackupPolicy.filesToDelete(names, now: date(24, 21), calendar: calendar)
        #expect(!deleted.contains(name(23, 20)))
        #expect(deleted.count == 10)
    }
}

extension TrainingBackupPolicyTests {
    /// Issue #895 (review L19): after most data was lost by mistake, two weeks of small backups
    /// would otherwise push out every backup that still held it.
    @Test("The largest backup stays however old it is")
    func sr_33cd5582_ak_x52b_largestStays() {
        let name = { (day: Int, hour: Int) in TrainingBackupPolicy.fileName(for: date(day, hour)) }
        let large = name(1, 9)
        let names = [large, name(2, 9)] + (8...24).map { name($0, 9) }
        var sizes = Dictionary(uniqueKeysWithValues: names.map { ($0, 2_000) })
        sizes[large] = 90_000

        // By date alone it would go.
        #expect(TrainingBackupPolicy.filesToDelete(names, now: date(24, 21), calendar: calendar).contains(large))
        let deleted = TrainingBackupPolicy.filesToDelete(names, sizes: sizes, now: date(24, 21), calendar: calendar)
        #expect(Set(deleted) == [name(2, 9), name(8, 9), name(9, 9), name(10, 9)])

        // Of equal sizes the newest counts, so nothing old stays for it.
        let even = Dictionary(uniqueKeysWithValues: names.map { ($0, 2_000) })
        let evenDeleted = TrainingBackupPolicy.filesToDelete(names, sizes: even, now: date(24, 21), calendar: calendar)
        #expect(Set(evenDeleted) == [large, name(2, 9), name(8, 9), name(9, 9), name(10, 9)])
    }
}

/// A store with every stored property set to a non-default value.
@MainActor
enum TrainingBackupFixture {
    /// To-many relationships the backup keeps as id lists (key → relationship).
    static let listedToMany = ["exerciseIds": "exercises", "categoryIds": "categories"]
    /// Stored properties kept in files beside the backup, flagged in it (key → properties).
    /// Issue #592; `seriesMissing` (issue #637) is the flag's other half: a series still expected.
    static let storedBesideFile: [String: Set<String>] = ["hasSeries": ["seriesData", "seriesMissing"]]
    /// Stored properties derived from others and made again after a restore, so the backup
    /// leaves them out (entity → properties). Performance review H3: a ride's fingerprint comes
    /// from its series.
    static let derived: [String: Set<String>] = ["ExternalActivity": ["fingerprintData"]]
    /// To-many relationships rebuilt from the other side's to-one link.
    static let rebuiltToMany: [String: Set<String>] = [
        "AthleteProfile": ["strengthSnapshots", "blocks"],
        "Exercise": ["plannedSlots", "substitutedSlots"],
        "ExerciseCategory": ["children", "exercises"],
        "TrainingBlock": ["cycles"],
        "TrainingCycle": ["days"],
        "TrainingDay": ["exercises"],
        "PlannedExercise": ["loggedSets"]
    ]

    // One flat setup that names every stored property once.
    // swiftlint:disable:next function_body_length
    static func populate(_ context: ModelContext) {
        let blob = Data([1, 2, 3])
        let profile = AthleteProfile()
        profile.name = "Alex"
        profile.createdAt = Date(timeIntervalSinceReferenceDate: 700_000_000.5)
        profile.sortOrder = 2
        profile.trainingRootCategoryId = UUID()
        profile.powerProfileData = blob
        profile.powerProfileHistoryData = blob
        profile.customRideTemplatesData = blob
        profile.focusHistoryData = blob
        profile.exportAccentRaw = ExportAccent.teal.rawValue
        context.insert(profile)

        let root = ExerciseCategory()
        root.name = "Main lifts"
        root.colorHex = "#FF0000"
        root.sortOrder = 1
        context.insert(root)
        root.profile = profile
        let squats = ExerciseCategory()
        squats.name = "Squat"
        context.insert(squats)
        squats.profile = profile
        squats.parent = root

        let squat = Exercise()
        squat.name = "Squat"
        squat.sortOrder = 3
        squat.kindRaw = ExerciseKind.mainLift.rawValue
        squat.measurementTargetRaw = "reps"
        squat.loadModeRaw = "loaded"
        squat.oneRMBaseExerciseId = UUID()
        squat.oneRMFactor = 0.9
        squat.strainFactor = 1.1
        squat.weightStepKg = 2.5
        squat.muscleSharesData = blob
        squat.catalogKey = "capy.exercise.squat"
        context.insert(squat)
        squat.profile = profile
        squat.category = squats
        let front = Exercise()
        front.name = "Front squat"
        context.insert(front)
        front.profile = profile
        front.category = squats

        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = Date(timeIntervalSinceReferenceDate: 700_100_000)
        snapshot.oneRepMaxesData = blob
        snapshot.oneRMSourcesData = blob
        context.insert(snapshot)
        snapshot.profile = profile

        let block = TrainingBlock()
        block.name = "Block A"
        block.startDate = Date(timeIntervalSinceReferenceDate: 700_200_000)
        block.createdAt = Date(timeIntervalSinceReferenceDate: 700_150_000)
        block.sortOrder = 4
        block.isArchived = true
        block.isClosed = true
        block.isPlanningFinished = false
        block.holdsFreeRides = true
        block.repeatedFromBlockId = UUID()
        block.defaultTrainingWeekdaysRawValue = "1,3,5"
        block.plannedOneRepMaxesData = blob
        block.pinsBeforeAdoptionData = blob
        context.insert(block)
        block.profile = profile

        let cycle = TrainingCycle()
        cycle.name = "Week 1"
        cycle.sortOrder = 1
        cycle.iterations = 3
        cycle.progressionRawValue = "moreWeight"
        cycle.progressionData = blob
        cycle.accessoryProgressionRawValue = "moreReps"
        cycle.accessoryProgressionData = blob
        cycle.generatedFromCycleId = UUID()
        cycle.isRoot = true
        cycle.rideScalePercent = -5
        cycle.isDeload = true
        cycle.deloadPlanData = blob
        context.insert(cycle)
        cycle.block = block

        let day = TrainingDay()
        day.date = Date(timeIntervalSinceReferenceDate: 700_300_000)
        day.sortOrder = 2
        day.note = "Felt good"
        day.status = .completed
        day.iterationIndex = 1
        day.durationSeconds = 3600.5
        day.averageSetGapSeconds = 150.25
        day.setGapSampleCount = 7
        day.timeToFirstSetSeconds = 420
        day.startedAt = Date(timeIntervalSinceReferenceDate: 700_300_100.75)
        day.fitSharedAt = Date(timeIntervalSinceReferenceDate: 700_310_000)
        day.calendarEventIdentifier = "EVENT-1"
        day.sessionTypeRaw = SessionType.cycling.rawValue
        day.rideName = "Threshold 3 × 8"
        day.rideSegmentsData = blob
        day.rideResultData = blob
        day.rideSamplesData = Data([9, 9, 9])
        day.rideScalingData = blob
        day.rideFormChangesData = blob
        day.rideTemplateId = "threshold-3x8"
        day.ridePlanPercent = 5
        day.rideOriginRaw = "free"
        day.plannedStartMinute = 1_110
        context.insert(day)
        day.cycle = cycle
        let planned = TrainingDay()
        context.insert(planned)
        planned.cycle = cycle

        let slot = PlannedExercise()
        slot.sortOrder = 1
        slot.exerciseNameSnapshot = "Squat"
        slot.plannedSets = 3
        slot.plannedReps = 5
        slot.targetRPE = 8
        slot.plannedWeightManual = 100
        slot.plannedDurationManual = 30
        slot.setPlansData = blob
        slot.note = "Belt"
        slot.statusRawValue = "completed"
        slot.dailyFormDecisionRawValue = "keep"
        slot.deletedExerciseMeasureRaw = "reps"
        context.insert(slot)
        slot.exercise = squat
        slot.loggedExercise = front
        slot.day = day

        for index in 0..<2 {
            let set = LoggedSet()
            set.setIndex = index
            set.reps = 5
            set.weight = 100 + Double(index) * 2.5
            set.rpe = 8.5
            set.durationSeconds = 12.5
            set.completedAt = Date(timeIntervalSinceReferenceDate: 700_300_500 + Double(index) * 180)
            set.planSetIndex = index + 1
            context.insert(set)
            set.exercise = slot
        }

        let ride = ExternalActivity()
        ride.sourceRaw = ActivitySource.stravaArchive.rawValue
        ride.fileFormatRaw = ActivityFileFormat.gpx.rawValue
        ride.sportRaw = ActivitySport.ride.rawValue
        ride.name = "Morning Ride"
        ride.notes = "Windy"
        ride.startDate = Date(timeIntervalSinceReferenceDate: 700_400_000.25)
        ride.elapsedSeconds = 7_200.5
        ride.movingSeconds = 6_900
        ride.distanceMeters = 61_234.5
        ride.ascentMeters = 812
        ride.averagePower = 182
        ride.maxPower = 640
        ride.averageHeartRate = 141
        ride.maxHeartRate = 176
        ride.averageCadence = 86
        ride.calories = 1_350
        ride.sourceFileName = "activities/123.gpx.gz"
        ride.externalID = "123"
        ride.importedAt = Date(timeIntervalSinceReferenceDate: 700_500_000)
        ride.seriesData = Data([4, 5, 6])
        context.insert(ride)
        context.saveChanges()
    }

    /// The backup with every list (and the profile's id lists) in id order, since a fetch has none.
    static func normalized(_ backup: TrainingBackup) -> TrainingBackup {
        var copy = backup
        copy.profiles = backup.profiles.map { profile in
            var profile = profile
            profile.exerciseIds.sort { $0.uuidString < $1.uuidString }
            profile.categoryIds.sort { $0.uuidString < $1.uuidString }
            return profile
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        copy.categories.sort { $0.id.uuidString < $1.id.uuidString }
        copy.exercises.sort { $0.id.uuidString < $1.id.uuidString }
        copy.strengthSnapshots.sort { $0.id.uuidString < $1.id.uuidString }
        copy.blocks.sort { $0.id.uuidString < $1.id.uuidString }
        copy.cycles.sort { $0.id.uuidString < $1.id.uuidString }
        copy.days.sort { $0.id.uuidString < $1.id.uuidString }
        copy.plannedExercises.sort { $0.id.uuidString < $1.id.uuidString }
        copy.loggedSets.sort { $0.id.uuidString < $1.id.uuidString }
        copy.activities?.sort { $0.id.uuidString < $1.id.uuidString }
        return copy
    }
}

/// Issue #637: the app state a backup carries beside the store.
@Suite("TrainingBackupAppState")
struct TrainingBackupAppStateTests {
    private let keys = TrainingBackupAppState.SettingKeys(
        unitSystem: "unit", weightStepKg: "stepKg", weightStepLb: "stepLb", restTimerSound: "sound",
        restDurations: "rests", calendarTravelTimeMinutes: "travel", calendarStrengthStartMinute: "strength",
        calendarRideStartMinute: "ride", freeRideLastErgWatts: "erg"
    )

    private func scratchDefaults() throws -> (UserDefaults, String) {
        let name = "TrainingBackupAppStateTests.\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test("Settings read back what was set, leave unset values out and apply only what they hold")
    func sr_89a26c07_ak_d515_settingsRoundTrip() throws {
        let (source, sourceName) = try scratchDefaults()
        defer { source.removePersistentDomain(forName: sourceName) }
        #expect(TrainingBackupAppState.settings(from: source, keys: keys) == TrainingBackup.Settings())

        source.set("lb", forKey: "unit")
        source.set(2.5, forKey: "stepKg")
        source.set(false, forKey: "sound")
        source.set("{}", forKey: "rests")
        source.set(15.0, forKey: "travel")
        source.set(1_080, forKey: "strength")
        source.set(-1, forKey: "ride")
        let settings = TrainingBackupAppState.settings(from: source, keys: keys)
        #expect(settings == TrainingBackup.Settings(
            unitSystem: "lb", weightStepKg: 2.5, restTimerSound: false, restDurations: "{}",
            calendarTravelTimeMinutes: 15, calendarStrengthStartMinute: 1_080, calendarRideStartMinute: -1
        ))

        let (target, targetName) = try scratchDefaults()
        defer { target.removePersistentDomain(forName: targetName) }
        target.set(5.0, forKey: "stepLb")
        target.set(200, forKey: "erg")
        TrainingBackupAppState.apply(settings, to: target, keys: keys)
        #expect(target.string(forKey: "unit") == "lb")
        #expect(target.double(forKey: "stepKg") == 2.5)
        #expect(target.object(forKey: "sound") as? Bool == false)
        #expect(target.integer(forKey: "strength") == 1_080)
        // Not in the backup: left as they were.
        #expect(target.double(forKey: "stepLb") == 5)
        #expect(target.integer(forKey: "erg") == 200)

        // A unit this app doesn't know is skipped.
        TrainingBackupAppState.apply(TrainingBackup.Settings(unitSystem: "stone"), to: target, keys: keys)
        #expect(target.string(forKey: "unit") == "lb")
    }

    @Test("After a restore the data-fix flags follow the backup; an older one counts the fixes before backups")
    func sr_89a26c07_ak_d515_dataFixFlagsFollowTheBackup() {
        let known = ["old.a", "old.b", "new.c"]
        let preceding: Set<String> = ["old.a", "old.b"]
        #expect(TrainingBackupAppState.dataFixFlags(
            afterRestoring: ["old.a", "old.b", "new.c"], known: known, precedingBackups: preceding
        ) == ["old.a": true, "old.b": true, "new.c": true])
        #expect(TrainingBackupAppState.dataFixFlags(
            afterRestoring: ["old.a"], known: known, precedingBackups: preceding
        ) == ["old.a": true, "old.b": false, "new.c": false])
        #expect(TrainingBackupAppState.dataFixFlags(
            afterRestoring: nil, known: known, precedingBackups: preceding
        ) == ["old.a": true, "old.b": true, "new.c": false])
        // A key from a newer app that this one doesn't know is ignored.
        #expect(TrainingBackupAppState.dataFixFlags(
            afterRestoring: ["future.d"], known: known, precedingBackups: preceding
        ) == ["old.a": false, "old.b": false, "new.c": false])
    }
}
