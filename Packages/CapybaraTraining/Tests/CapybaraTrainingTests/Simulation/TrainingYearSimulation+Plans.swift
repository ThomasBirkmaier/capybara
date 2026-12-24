import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining

/// The plan files the simulation's Claude writes: plain JSON as a `.capyplan` carries it, built
/// from what the export says, so the app's decoder and validator read them like any real plan.
nonisolated enum SimulatedClaude {
    typealias JSON = [String: Any]

    static func sets(
        _ count: Int, reps: Int? = nil, rpe: Double, weight: Double? = nil, seconds: Double? = nil
    ) -> [JSON] {
        var set: JSON = ["rpe": rpe]
        if let reps { set["reps"] = reps }
        if let weight { set["weight"] = weight }
        if let seconds { set["durationSeconds"] = seconds }
        return Array(repeating: set, count: count)
    }

    static func slot(exerciseID: String, _ sets: [JSON]) -> JSON {
        ["exerciseId": exerciseID, "sets": sets]
    }

    static func slot(newExerciseKey: String, _ sets: [JSON]) -> JSON {
        ["newExerciseKey": newExerciseKey, "sets": sets]
    }

    static func strengthDay(_ date: String, note: String, _ slots: [JSON]) -> JSON {
        ["date": date, "sessionType": "strength", "note": note, "exercises": slots]
    }

    static func rideDay(_ date: String, _ cycling: JSON) -> JSON {
        ["date": date, "sessionType": "cycling", "cycling": cycling]
    }

    static func segment(_ name: String, seconds: Int, erg: Int? = nil, power: [Double]) -> JSON {
        var segment: JSON = ["name": name, "seconds": seconds, "power": power]
        segment["mode"] = erg == nil ? "free" : "erg"
        if let erg { segment["ergWatts"] = erg }
        return segment
    }

    /// Two sweet-spot intervals spelled out segment by segment, the way Claude plans a ride that
    /// isn't in the library.
    static func sweetSpotRide() -> JSON {
        let segments: [JSON] = [
            segment("Warm-up", seconds: 600, power: [120, 160]),
            segment("Sweet spot 1", seconds: 900, erg: 225, power: [215, 235]),
            segment("Easy", seconds: 300, power: [110, 150]),
            segment("Sweet spot 2", seconds: 900, erg: 225, power: [215, 235]),
            segment("Cool-down", seconds: 600, power: [100, 140])
        ]
        return ["name": "Sweet spot 2 × 15", "segments": segments]
    }
}

// MARK: - A new block every four weeks

extension TrainingYearSimulation {
    /// One exercise as the block form adds it to a day.
    struct FormSlot {
        var slug: String
        var sets: Int
        var reps: Int
        var rpe: Double
        var weight: Double?
        var seconds: Double?
    }

    static let customVariationName = "Simulation Squat"
    static let customVariationKey = "simulation-squat"

    func layoutKey(_ date: Date, isCycling: Bool) -> String {
        "\(SimulationCalendar.iso(date)) \(isCycling ? "ride" : "strength")"
    }

    /// Monday, Wednesday and Friday in the gym, Tuesday and Saturday on the bike, four weeks.
    func standardLayout(from monday: Date) -> [String] {
        (0..<Self.weeksPerBlock).flatMap { index -> [String] in
            let start = SimulationCalendar.adding(days: 7 * index, to: monday)
            return [(0, false), (1, true), (2, false), (4, false), (5, true)].map { offset, isCycling in
                layoutKey(SimulationCalendar.adding(days: offset, to: start), isCycling: isCycling)
            }
        }
    }

    func planNextBlock(startingOn monday: Date) throws {
        let athlete = try #require(profile)
        let source = Self.rotation[(week / Self.weeksPerBlock) % Self.rotation.count]
        let stillRunning = runningBlock
        check(stillRunning == nil, "“\(stillRunning?.name ?? "")” still runs as the next block is planned")

        var pins = ledger.trackedOneRepMaxes
        var layout = standardLayout(from: monday)
        let id: UUID
        switch source {
        case .form:
            id = try planWithForm(startingOn: monday, athlete: athlete)
            ledger.count("Block from the form")
        case .claude:
            let planned = try planWithClaude(startingOn: monday, athlete: athlete)
            id = planned.id
            pins.merge(planned.startOneRepMaxes) { _, start in start }
            ledger.count("Block from a Claude plan")
        case .repeatForm:
            let repeated = try repeatBlock(
                of: formLineage, expecting: .fromWeekOne, startingOn: monday, athlete: athlete
            )
            id = repeated.id
            ledger.count("Block repeated from week 1")
        case .repeatClaude:
            let repeated = try repeatBlock(
                of: claudeLineage, expecting: .everyWeek, startingOn: monday, athlete: athlete
            )
            id = repeated.id
            layout = repeated.layout
            ledger.count("Block repeated week by week")
        }
        try adoptBlock(id, from: source, startingOn: monday, pins: pins, layout: layout)
    }

    /// The new block joins the ledger, and is checked once while its plan is still untouched:
    /// its dates, its weeks, its frozen 1RMs, and that it runs from today.
    func adoptBlock(
        _ id: UUID, from source: BlockSource, startingOn monday: Date, pins: [UUID: Double], layout: [String]
    ) throws {
        let block = try #require(
            trainingBlocks.first { $0.id == id }, "week \(week + 1): the new block isn't in the store"
        )
        // The one stamp the planners take from the real clock.
        block.createdAt = clock
        context.saveChanges()
        ledger.blockIDs.append(id)
        ledger.pins[id] = block.plannedOneRepMaxes
        switch source {
        case .form, .repeatForm: formLineage = id
        case .claude, .repeatClaude: claudeLineage = id
        }
        let name = block.name
        check(block.plannedOneRepMaxes == pins, "“\(name)” froze \(block.plannedOneRepMaxes), tracked are \(pins)")
        check(block.startDate == monday, "“\(name)” starts \(SimulationCalendar.iso(block.startDate))")
        check(!BlockLifecycle.isDraft(block.lifecycleCandidate), "“\(name)” is still a draft")
        check(runningBlock?.id == id, "“\(name)” doesn't run on its first day")
        let cycles = block.sortedCycles
        check(cycles.count == Self.weeksPerBlock, "“\(name)” has \(cycles.count) weeks")
        check(
            cycles.map(\.isDeloadWeek) == [false, false, false, true],
            "“\(name)” marks its deload weeks \(cycles.map(\.isDeloadWeek))"
        )
        let actual = block.allDays.map { layoutKey($0.date, isCycling: $0.isCycling) }.sorted()
        check(actual == layout.sorted(), "“\(name)” plans \(actual), expected \(layout.sorted())")
    }

    // MARK: The block form

    func planWithForm(startingOn monday: Date, athlete: AthleteProfile) throws -> UUID {
        let calendar = SimulationCalendar.local
        var main = ProgressionConfig()
        main.rirDelta = -0.5
        var accessory = ProgressionConfig()
        accessory.weightDeltaAbsolute = 2.5
        let spec = BlockPlanner.NewBlockSpec(
            name: "Form block \(ledger.blockIDs.count + 1)", startDate: monday, weekdays: [2, 4, 6],
            iterations: Self.weeksPerBlock, mainProgression: .moreWeight, mainConfig: main,
            accessoryProgression: .moreWeight, accessoryConfig: accessory,
            deload: DeloadPlan(weeks: [Self.weeksPerBlock])
        )
        let block = BlockPlanner.createBlock(
            spec, profile: athlete, context: context, snapshots: snapshots, calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let days = root.sortedDays
        try #require(days.count == 3, "the form's week 1 has \(days.count) days for three weekdays")
        let plans: [[FormSlot]] = [
            [
                FormSlot(slug: "squat", sets: 3, reps: 5, rpe: 7),
                FormSlot(slug: "bench", sets: 3, reps: 5, rpe: 7),
                FormSlot(slug: "barbell-row", sets: 3, reps: 8, rpe: 8, weight: 60),
                FormSlot(slug: "plank", sets: 3, reps: 0, rpe: 7, seconds: 45)
            ],
            [
                FormSlot(slug: "deadlift", sets: 3, reps: 4, rpe: 7),
                FormSlot(slug: "overhead-press", sets: 3, reps: 8, rpe: 8, weight: 40),
                FormSlot(slug: "pull-up", sets: 3, reps: 6, rpe: 8),
                FormSlot(slug: "lunges", sets: 3, reps: 10, rpe: 8)
            ],
            [
                FormSlot(slug: "pause-squat", sets: 3, reps: 4, rpe: 7),
                FormSlot(slug: "bench", sets: 4, reps: 6, rpe: 7.5),
                FormSlot(slug: "leg-press", sets: 3, reps: 10, rpe: 8, weight: 120),
                FormSlot(slug: "biceps-curl", sets: 3, reps: 12, rpe: 8, weight: 12.5)
            ]
        ]
        for (day, slots) in zip(days, plans) {
            for slot in slots { try plan(slot, on: day) }
        }
        context.saveChanges()
        for (offset, templateID) in [(1, "endurance-60"), (5, "sweetspot-3x12")] {
            let template = try #require(RideLibrary.template(id: templateID), "no ride template \(templateID)")
            let ride = RideBlockPlanner.addRide(
                template, on: SimulationCalendar.adding(days: offset, to: monday), to: root,
                calendar: calendar, context: context
            )
            check(ride != nil, "the form refused the ride \(templateID) in an empty week")
        }
        let created = BlockPlanner.materialize(root, in: block, context: context, calendar: calendar)
        check(
            created.createdCount == Self.weeksPerBlock - 1,
            "creating the weeks made \(created.createdCount) of \(Self.weeksPerBlock - 1)"
        )
        block.schedule()
        context.saveChanges()
        return block.id
    }

    /// "Add exercise" in the day editor, with the targets the athlete sets there.
    func plan(_ slot: FormSlot, on day: TrainingDay) throws {
        let selected = try #require(exercise(slot.slug), "the catalog has no \(slot.slug)")
        let planned = PlannedExercise()
        planned.exercise = selected
        planned.plannedSets = slot.sets
        planned.plannedReps = selected.target == .time ? 0 : slot.reps
        planned.targetRPE = slot.rpe
        if selected.target == .time { planned.plannedDurationManual = slot.seconds }
        if selected.isLoaded, !OneRepMax.treatAsMainLift(selected) { planned.plannedWeightManual = slot.weight }
        planned.sortOrder = (day.sortedExercises.last?.sortOrder ?? -1) + 1
        planned.day = day
        day.exercises.append(planned)
        context.insert(planned)
    }

    // MARK: Claude

    /// The export the athlete hands to Claude: built, written as a file and read back, so Claude
    /// only ever sees what the file says.
    func exportForClaude() throws -> InterchangeExport {
        let data = try exportData()
        return try timings.measure("export decode") { try InterchangeExportEncoder.decode(data) }
    }

    func exportData() throws -> Data {
        let athlete = try #require(profile)
        let library = exercises
        let history = snapshots
        let allBlocks = blocks
        let activities = all(ExternalActivity.self)
        let metadata = InterchangeExportBuilder.Metadata(
            exportedAt: clock, appVersion: "simulation", unitPreference: .kg
        )
        let export = timings.measure("export build") {
            InterchangeExportBuilder.build(
                profile: athlete, exercises: library, snapshots: history, blocks: allBlocks,
                activities: activities, metadata: metadata
            )
        }
        let data = try timings.measure("export encode") {
            try InterchangeExportEncoder.encode(export, timeZone: SimulationCalendar.timeZone)
        }
        sizes["export"] = data.count
        return data
    }

    /// Issue #702: where the time of an export build goes, each part measured on its own at the
    /// report's checkpoints, and what the first export after a launch costs. The parts overlap
    /// (the blocks hold the rides, the focus reads the load), so they don't add up to
    /// "export build".
    func measureExportParts() throws {
        let athlete = try #require(profile)
        let library = exercises
        let history = snapshots
        let allBlocks = blocks
        let activities = all(ExternalActivity.self)
        let now = clock
        let days = allBlocks.flatMap(\.allDays)
        let rideDays = days.filter(\.isCycling)
        // A freshly launched app has no ride worked out yet (`RideExportCache`); every export
        // after its first finds them all.
        RideExportCache.reset()
        let metadata = InterchangeExportBuilder.Metadata(
            exportedAt: now, appVersion: "simulation", unitPreference: .kg
        )
        _ = timings.measureAtCheckpoint("export build after a launch") {
            InterchangeExportBuilder.build(
                profile: athlete, exercises: library, snapshots: history, blocks: allBlocks,
                activities: activities, metadata: metadata
            )
        }
        RideExportCache.reset()
        _ = timings.measureAtCheckpoint("export part: rides after a launch") {
            rideDays.map { InterchangeRidePlan.plan(of: $0) }
        }
        _ = timings.measureAtCheckpoint("export part: rides") {
            rideDays.map { InterchangeRidePlan.plan(of: $0) }
        }
        _ = timings.measureAtCheckpoint("export part: blocks with rides") {
            allBlocks.map { InterchangeExportBuilder.blockRecord($0) }
        }
        _ = timings.measureAtCheckpoint("export part: weekly series") {
            InterchangeWeeklySeries.build(blocks: allBlocks, exercises: library, snapshots: history)
        }
        let load = timings.measureAtCheckpoint("export part: training load") {
            TrainingLoad.overview(
                profile: athlete, blocks: allBlocks, activities: activities, exercises: library,
                snapshots: history, now: now
            )
        }
        _ = timings.measureAtCheckpoint("export part: activities") {
            InterchangeExportBuilder.activityRecords(
                activities,
                timeline: PowerProfileTimeline(profile: athlete, days: days, activities: activities)
            )
        }
        _ = timings.measureAtCheckpoint("export part: focus") {
            InterchangeExportBuilder.focusSection(
                athlete, exercises: library, snapshots: history, blocks: allBlocks, load: load, now: now
            )
        }
    }

    /// Claude plans four weeks from the export and saves them as a plan file; the app validates
    /// and imports it. Returns the block and the start 1RMs the plan sets.
    func planWithClaude(
        startingOn monday: Date, athlete: AthleteProfile
    ) throws -> (id: UUID, startOneRepMaxes: [UUID: Double]) {
        let export = try exportForClaude()
        // A file-level helper rather than local functions: throwing local functions here drew
        // spurious "no calls to throwing functions occur within 'try'" warnings.
        typealias Plan = SimulatedClaude
        let bench = try exportRecord("bench", in: export).id.uuidString
        let row = try exportRecord("barbell-row", in: export).id.uuidString
        let plank = try exportRecord("plank", in: export).id.uuidString
        let deadlift = try exportRecord("deadlift", in: export).id.uuidString
        let press = try exportRecord("overhead-press", in: export).id.uuidString
        let pullUp = try exportRecord("pull-up", in: export).id.uuidString
        let lunges = try exportRecord("lunges", in: export).id.uuidString
        let legPress = try exportRecord("leg-press", in: export).id.uuidString

        // The squat's start 1RM: what the export shows as current, plus a small step.
        let squat = try exportRecord("squat", in: export)
        let latest = export.oneRepMaxHistory.max { $0.effectiveDate < $1.effectiveDate }
        let exportedSquat = latest?.values.first { $0.exerciseId == squat.id }?.valueKg
        check(
            exportedSquat == ledger.trackedOneRepMaxes[squat.id],
            "the export shows a squat 1RM of \(exportedSquat ?? -1), the athlete tracks "
                + "\(ledger.trackedOneRepMaxes[squat.id] ?? -1)"
        )
        let squatStart = (exportedSquat ?? 140) + 2.5

        // A variation of Claude's own: new in the first plan, referenced by id from then on.
        let known = export.exercises.first { $0.name == Self.customVariationName }
        func variation(_ sets: [SimulatedClaude.JSON]) -> SimulatedClaude.JSON {
            if let known { return SimulatedClaude.slot(exerciseID: known.id.uuidString, sets) }
            return SimulatedClaude.slot(newExerciseKey: Self.customVariationKey, sets)
        }

        var weeks: [SimulatedClaude.JSON] = []
        for index in 0..<Self.weeksPerBlock {
            let start = SimulationCalendar.adding(days: 7 * index, to: monday)
            func date(_ offset: Int) -> String {
                SimulationCalendar.iso(SimulationCalendar.adding(days: offset, to: start))
            }
            let isDeload = index == Self.weeksPerBlock - 1
            let rpe = isDeload ? 6.0 : 7.0 + 0.5 * Double(index)
            let count = isDeload ? 2 : 3
            let step = 2.5 * Double(index)
            var endurance: SimulatedClaude.JSON = ["name": "Endurance", "templateId": "endurance-60"]
            if index == 2 { endurance["scalePercent"] = 5 }
            // A deload eases its ride by its own percentage (a week scales no rides, #1062).
            if isDeload { endurance["scalePercent"] = -10 }
            let days: [Plan.JSON] = [
                Plan.strengthDay(date(0), note: "Squat and bench", [
                    Plan.slot(exerciseID: squat.id.uuidString, Plan.sets(count, reps: 5, rpe: rpe)),
                    Plan.slot(exerciseID: bench, Plan.sets(count, reps: 5, rpe: rpe)),
                    Plan.slot(exerciseID: row, Plan.sets(count, reps: 8, rpe: 8, weight: 60 + step)),
                    Plan.slot(exerciseID: plank, Plan.sets(2, rpe: 7, seconds: 45))
                ]),
                Plan.rideDay(date(1), endurance),
                Plan.strengthDay(date(2), note: "Deadlift", [
                    Plan.slot(exerciseID: deadlift, Plan.sets(count, reps: 4, rpe: rpe)),
                    Plan.slot(exerciseID: press, Plan.sets(count, reps: 8, rpe: 8, weight: 40 + step)),
                    Plan.slot(exerciseID: pullUp, Plan.sets(count, reps: 6, rpe: 8)),
                    Plan.slot(exerciseID: lunges, Plan.sets(count, reps: 10, rpe: 8))
                ]),
                Plan.strengthDay(date(4), note: "Variation and volume", [
                    variation(Plan.sets(count, reps: 4, rpe: rpe)),
                    Plan.slot(exerciseID: bench, Plan.sets(count + 1, reps: 6, rpe: rpe)),
                    Plan.slot(exerciseID: legPress, Plan.sets(count, reps: 10, rpe: 8, weight: 120 + 2 * step))
                ]),
                Plan.rideDay(date(5), Plan.sweetSpotRide())
            ]
            var planWeek: SimulatedClaude.JSON = ["name": "Week \(index + 1)", "days": days]
            if isDeload {
                planWeek["deload"] = true
            }
            weeks.append(planWeek)
        }

        let startOneRepMax: SimulatedClaude.JSON = ["exerciseId": squat.id.uuidString, "valueKg": squatStart]
        let block: SimulatedClaude.JSON = [
            "name": "Claude block \(ledger.blockIDs.count + 1)",
            "note": "Three strength days, two rides, deload in week 4.",
            "trainingWeekdays": [2, 4, 6],
            "startOneRepMaxes": [startOneRepMax]
        ]
        var plan: SimulatedClaude.JSON = [
            "format": InterchangePlan.formatIdentifier,
            "formatVersion": InterchangePlan.currentFormatVersion,
            "createdAt": SimulationCalendar.iso(clock),
            "createdBy": "Simulated Claude",
            "basedOnExportAt": SimulationCalendar.iso(export.exportedAt),
            "athleteId": export.profile.id.uuidString,
            "block": block,
            "weeks": weeks
        ]
        if known == nil {
            let shares: SimulatedClaude.JSON = ["quads": 0.6, "glutes": 0.4]
            let definition: SimulatedClaude.JSON = [
                "key": Self.customVariationKey, "name": Self.customVariationName, "kind": "variation",
                "oneRepMaxBaseExerciseId": squat.id.uuidString, "oneRepMaxFactor": 0.9, "muscleShares": shares
            ]
            plan["newExercises"] = [definition]
        }

        let id = try importPlanFile(plan, athlete: athlete)
        return (id, [squat.id: squatStart])
    }

    /// Validates the plan file and imports it, as "Open in Capybara" does after the preview.
    func importPlanFile(_ plan: SimulatedClaude.JSON, athlete: AthleteProfile) throws -> UUID {
        let data = try JSONSerialization.data(withJSONObject: plan, options: [.sortedKeys])
        sizes["plan file"] = data.count
        let library = InterchangePlanLibrary.make(
            profile: athlete, exercises: exercises, categories: all(ExerciseCategory.self), blocks: blocks,
            snapshots: snapshots
        )
        let validation = InterchangePlanValidator.validate(
            data: data, library: library, now: clock, calendar: SimulationCalendar.local
        )
        for warning in validation.warnings { ledger.count("Plan warning “\(warning.code.rawValue)”") }
        let validated = try #require(
            validation.validatedPlan,
            "week \(week + 1): \(InterchangePlanIssue.report(errors: validation.errors, warnings: []))"
        )
        let store = container
        let owner = profileID
        return try timings.measure("plan import") {
            try InterchangePlanImporter.importPlan(
                validated, profileID: owner, container: store, calendar: SimulationCalendar.local
            )
        }
    }

    // MARK: Repeat block

    /// "Repeat block" on the newest block of a lineage, with the form as it comes pre-filled.
    func repeatBlock(
        of lineage: UUID?, expecting mode: BlockRepeater.Mode, startingOn monday: Date, athlete: AthleteProfile
    ) throws -> (id: UUID, layout: [String]) {
        let calendar = SimulationCalendar.local
        let source = try #require(
            trainingBlocks.first { $0.id == lineage }, "week \(week + 1): the block to repeat is gone"
        )
        let prefill = BlockRepeater.prefill(for: source)
        check(prefill.mode == mode, "“\(source.name)” repeats \(prefill.mode), expected \(mode)")
        check(prefill.weeks == Self.weeksPerBlock, "“\(source.name)” pre-fills \(prefill.weeks) weeks")
        check(
            prefill.deload?.weeks == [Self.weeksPerBlock],
            "“\(source.name)” pre-fills the deload weeks \(prefill.deload?.weeks ?? [])"
        )
        let spec = BlockPlanner.NewBlockSpec(
            name: prefill.name, startDate: monday, weekdays: prefill.weekdays, iterations: prefill.weeks,
            mainProgression: prefill.mainProgression, mainConfig: prefill.mainConfig,
            accessoryProgression: prefill.accessoryProgression, accessoryConfig: prefill.accessoryConfig,
            deload: prefill.deload
        )
        var layout = standardLayout(from: monday)
        if mode == .everyWeek {
            // Every week as it was planned, a day moved by a week plan included, whole weeks later.
            let shift = SimulationCalendar.days(from: source.startDate, to: monday)
            layout = source.sortedCycles.flatMap { BlockPlanner.templateDays(of: $0) }.map { day in
                layoutKey(SimulationCalendar.adding(days: shift, to: day.date), isCycling: day.isCycling)
            }
        }
        let history = snapshots
        let block = timings.measure("repeat block") {
            BlockRepeater.repeatBlock(
                source, spec: spec, profile: athlete, context: context, snapshots: history, calendar: calendar
            )
        }
        if mode == .fromWeekOne, let root = block.sortedCycles.first {
            let created = BlockPlanner.materialize(root, in: block, context: context, calendar: calendar)
            check(
                created.createdCount == Self.weeksPerBlock - 1,
                "creating the repeated weeks made \(created.createdCount) of \(Self.weeksPerBlock - 1)"
            )
        }
        block.schedule()
        context.saveChanges()
        check(block.repeatedFromBlockId == source.id, "“\(block.name)” doesn't name the block it repeats")
        check(
            block.name == BlockRepeater.nextName(after: source.name),
            "“\(source.name)” was repeated as “\(block.name)”"
        )
        return (block.id, layout)
    }

    // MARK: Week plan

    /// Friday turns out to be an office day: Claude moves this week's last strength day to
    /// Saturday with a week plan, from a fresh export.
    func moveADayWithAWeekPlan() throws {
        let calendar = SimulationCalendar.local
        guard let running = runningBlock else {
            check(false, "no block runs in a week that plans to move a day")
            return
        }
        let export = try exportForClaude()
        guard let exported = export.blocks.first(where: { $0.id == running.id }),
              let exportedWeek = exported.cycles.first(where: { cycle in
                  cycle.days.contains { calendar.isDate($0.date, equalTo: clock, toGranularity: .weekOfYear) }
              }),
              let friday = exportedWeek.days.last(where: {
                  $0.sessionType == InterchangeExport.Day.strengthSessionType && $0.status == .planned
              })
        else {
            check(false, "the export doesn't show an open strength day in this week of “\(running.name)”")
            return
        }
        let target = SimulationCalendar.adding(days: 1, to: friday.date)
        // A day that already sits on Sunday (repeated from a block where it was moved) stays.
        guard calendar.isDate(target, equalTo: friday.date, toGranularity: .weekOfYear) else {
            ledger.count("Week plan left out")
            return
        }
        let note = "Moved to Saturday"
        let day: SimulatedClaude.JSON = [
            "dayId": friday.id.uuidString,
            "checksum": InterchangeDayChecksum.checksum(of: friday),
            "date": SimulationCalendar.iso(target),
            "note": note
        ]
        let plan: SimulatedClaude.JSON = [
            "format": InterchangePlan.formatIdentifier,
            "formatVersion": InterchangePlan.currentFormatVersion,
            "kind": InterchangeWeekPlan.kind,
            "createdAt": SimulationCalendar.iso(clock),
            "basedOnExportAt": SimulationCalendar.iso(export.exportedAt),
            "blockId": exported.id.uuidString,
            "weekId": exportedWeek.id.uuidString,
            "note": "Friday is an office day.",
            "days": [day]
        ]
        let data = try JSONSerialization.data(withJSONObject: plan, options: [.sortedKeys])
        let state = InterchangeWeekPlanImporter.state(blocks: blocks, profileID: profileID, exercises: exercises)
        let validation = InterchangeWeekPlanValidator.validate(
            data: data, state: state, now: clock, calendar: calendar
        )
        guard case .valid(let validated) = validation else {
            if case .invalid(let errors, _) = validation {
                let report = InterchangePlanIssue.report(errors: errors, warnings: [])
                check(false, "the week plan was rejected: \(report)")
            }
            return
        }
        _ = try InterchangeWeekPlanImporter.apply(
            validated, profileID: profileID, container: container, now: clock, calendar: calendar
        )
        // The importer saved in a context of its own (issue #692). The store holds the move, read
        // here through a fresh context, and the day the main context already held shows it too.
        let fresh = ModelContext(container)
        let stored = try fresh.fetch(FetchDescriptor<TrainingDay>()).first { $0.id == friday.id }
        check(
            stored?.date == target,
            "the week plan stored the day on \(stored.map { SimulationCalendar.iso($0.date) } ?? "nothing"), "
                + "not on \(SimulationCalendar.iso(target))"
        )
        check(stored?.note == note, "the week plan's note wasn't stored")
        let moved = running.allDays.first { $0.id == friday.id }
        check(
            moved?.date == target,
            "after the week plan the main context still has the day on "
                + "\(moved.map { SimulationCalendar.iso($0.date) } ?? "nothing"), "
                + "not on \(SimulationCalendar.iso(target))"
        )
        check(moved?.note == note, "the week plan's note didn't reach the main context")
        ledger.movedDays.insert(friday.id)
        ledger.count("Day moved by a week plan")
    }
}

/// The export's record of the catalog exercise `slug`.
private func exportRecord(
    _ slug: String, in export: InterchangeExport
) throws -> InterchangeExport.ExerciseRecord {
    let key = ExerciseCatalog.importKey(for: slug)
    let found = export.exercises.first { $0.catalogKey == key }
    return try #require(found, "the export has no \(slug)")
}
