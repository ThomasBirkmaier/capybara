import CapybaraMCPCore
import Foundation

/// A small exchange folder: a context file (running block "Autumn strength" with a done and a
/// planned week) and a history file (an older closed block plus a stale copy of the running one),
/// in the shape of `docs/interchange/export-v2.md`.
enum ExchangeFixture {
    static let squatID = "C0FFEE00-0000-4000-8000-000000000001"
    static let pausedSquatID = "C0FFEE00-0000-4000-8000-000000000002"
    static let latPulldownID = "C0FFEE00-0000-4000-8000-000000000003"
    static let summerBlockID = "B10C0000-0000-4000-8000-000000000001"
    static let autumnBlockID = "B10C0001-0000-4000-8000-000000000001"
    static let autumnWeek1ID = "C1C10001-0000-4000-8000-000000000001"
    static let autumnWeek2ID = "C1C10001-0000-4000-8000-000000000002"
    static let plannedDayID = "DA100001-0000-4000-8000-000000000002"
    static let plannedDayChecksum = "0123456789abcdef"

    /// "Now" for every test: Thursday of the running block's first week.
    static let now = ExchangeDates.parse("2026-11-05T12:00:00.000+01:00") ?? Date()

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        calendar.firstWeekday = 2
        return calendar
    }

    static let columns = #"""
    "columns":{"exercises":["id","name","kind","target","load","baseExerciseId","oneRepMaxFactor","category","catalogKey","weightStepKg","systemicLoad"],
    "loggedSets":["setIndex","reps","weightKg","rpe","durationSeconds","t","skipped"],
    "oneRepMaxValues":["exerciseId","kg","source"],"oneRepMaxes":["exerciseId","kg","source","since"],
    "plannedSets":["reps","rpe","weightKg","durationSeconds","amrap"]}
    """#

    static let exercises = #"""
    "exercises":[
     ["C0FFEE00-0000-4000-8000-000000000001","Squat","main_lift","reps","loaded",null,null,"Main Lifts","capy.exercise.squat",null,1],
     ["C0FFEE00-0000-4000-8000-000000000002","Paused Squat","variation","reps","loaded","C0FFEE00-0000-4000-8000-000000000001",0.85,"Main Lifts",null,null,1],
     ["C0FFEE00-0000-4000-8000-000000000003","Lat Pulldown","accessory","reps","loaded",null,null,"Back",null,2.5,0.45]],
    "muscleShares":{
     "C0FFEE00-0000-4000-8000-000000000001":{"quads":0.4,"glutes":0.3,"lower_back_erectors":0.15,"core":0.15},
     "C0FFEE00-0000-4000-8000-000000000002":{"quads":0.5,"glutes":0.3,"lower_back_erectors":0.2},
     "C0FFEE00-0000-4000-8000-000000000003":{"lats_upper_back":0.7,"biceps":0.2,"forearms":0.1}}
    """#

    static let header = #"""
    "format":"capybara.export","formatVersion":2,"appVersion":"1.5 (60)","unitPreference":"kg",
    "profile":{"createdAt":"2026-03-01T09:15:00.000+01:00","id":"0B7E1C5A-2D4F-4E8A-9C3B-6A1D2E3F4A01","name":"Alex"}
    """#

    static let progression = #"""
    "progression":{"config":{"repsDelta":0,"rirDelta":0,"setsDelta":0,"weightDeltaAbsolute":0},"type":"none"},
    "accessoryProgression":{"config":{"repsDelta":0,"rirDelta":0,"setsDelta":0,"weightDeltaAbsolute":0},"type":"none"}
    """#

    /// The running block as the context file has it: week 1 trained, week 2 planned.
    static let autumnBlock = #"""
    {"id":"B10C0001-0000-4000-8000-000000000001","name":"Autumn strength","startDate":"2026-11-02T00:00:00.000+01:00",
     "createdAt":"2026-10-26T19:12:03.000+01:00","status":"active","trainingWeekdays":[2],
     "plannedOneRepMaxes":{"C0FFEE00-0000-4000-8000-000000000001":175},
     "cycles":[
      {"id":"C1C10001-0000-4000-8000-000000000001","name":"W1","iterations":1,"isRoot":true,\#(progression),
       "days":[{"id":"DA100001-0000-4000-8000-000000000001","date":"2026-11-02T00:00:00.000+01:00","iteration":0,
        "type":"strength","status":"completed","note":"Knee slightly irritated","startedAt":"2026-11-02T18:02:10.000+01:00",
        "durationSeconds":3720,"checksum":"aaaaaaaaaaaaaaaa",
        "exercises":[
         {"exerciseId":"C0FFEE00-0000-4000-8000-000000000001","status":"planned",
          "plan":[[5,7.5,null,null,0],[5,9,null,null,1]],
          "log":[[0,5,140,7.5,null,412,0],[1,7,140,9,null,670,0]]},
         {"exerciseId":"C0FFEE00-0000-4000-8000-000000000003","status":"planned",
          "plan":[[10,8,60,null,0],[10,8,60,null,0]],
          "log":[[0,10,60,8,null,900,0],[1,null,null,null,null,null,1]]}]}]},
      {"id":"C1C10001-0000-4000-8000-000000000002","name":"W2","iterations":1,"isRoot":false,"deload":true,\#(progression),
       "days":[{"id":"DA100001-0000-4000-8000-000000000002","date":"2026-11-09T00:00:00.000+01:00","iteration":0,
        "type":"strength","status":"planned","checksum":"0123456789abcdef",
        "exercises":[{"exerciseId":"C0FFEE00-0000-4000-8000-000000000001","status":"planned",
          "plan":[[5,7,null,null,0],[5,7,null,null,0]]}]}]}]}
    """#

    static let context = #"""
    {\#(header),"file":"context","generation":42,"exportedAt":"2026-11-03T20:15:00.000+01:00",
     "historyGeneration":41,"historyCurrent":false,\#(columns),\#(exercises),
     "oneRepMaxes":[["C0FFEE00-0000-4000-8000-000000000001",182.5,"projected","2026-11-02T19:10:00.000+01:00"]],
     "categories":["Back","Main Lifts"],"rideTemplates":[],
     "blocks":[\#(autumnBlock)],
     "weeklySeries":{"rulesVersion":2,
      "columns":{"lifts":["weekStart","blockId","cycleId","deload","e1rmKg","hardSets","plannedHardSets","firstSetRpe","plannedRpe"],
       "rides":["weekStart","blockId","cycleId","deload","rides","minutes","kilojoules","avgPower"]},
      "lifts":{"C0FFEE00-0000-4000-8000-000000000001":[
        ["2026-09-07T00:00:00.000+02:00","B10C0000-0000-4000-8000-000000000001","C1C10000-0000-4000-8000-000000000001",0,155.2,2,2,8,8],
        ["2026-11-02T00:00:00.000+01:00","B10C0001-0000-4000-8000-000000000001","C1C10001-0000-4000-8000-000000000001",0,180.1,2,2,7.5,8.3]]},
      "rides":[]}}
    """#

    /// The history: the closed summer block and the running block as it looked a run earlier.
    static let history = #"""
    {\#(header),"file":"history","generation":40,"exportedAt":"2026-11-01T10:00:00.000+01:00",\#(columns),\#(exercises),
     "oneRepMaxHistory":[],
     "blocks":[
      {"id":"B10C0000-0000-4000-8000-000000000001","name":"Summer strength","startDate":"2026-09-07T00:00:00.000+02:00",
       "createdAt":"2026-09-01T19:00:00.000+02:00","status":"closed","trainingWeekdays":[2],
       "cycles":[{"id":"C1C10000-0000-4000-8000-000000000001","name":"W1","iterations":1,"isRoot":true,\#(progression),
        "days":[{"id":"DA100000-0000-4000-8000-000000000001","date":"2026-09-07T00:00:00.000+02:00","iteration":0,
         "type":"strength","status":"completed","startedAt":"2026-09-07T18:00:00.000+02:00",
         "exercises":[{"exerciseId":"C0FFEE00-0000-4000-8000-000000000001","status":"planned",
          "plan":[[5,8,null,null,0],[5,8,null,null,0]],"log":[[0,5,130,8,null,300,0],[1,5,130,8.5,null,600,0]]}]}]}]},
      {"id":"B10C0001-0000-4000-8000-000000000001","name":"Autumn strength (stale)","startDate":"2026-11-02T00:00:00.000+01:00",
       "createdAt":"2026-10-26T19:12:03.000+01:00","status":"planning","trainingWeekdays":[2],"cycles":[]}]}
    """#

    /// The hidden container for free rides from the Ride tab, open and started after the block.
    static let freeRidesBlock = #"""
    {"id":"F4EE0000-0000-4000-8000-000000000001","name":"Free rides","startDate":"2026-11-04T00:00:00.000+01:00",
     "createdAt":"2026-11-04T07:00:00.000+01:00","status":"active","holdsFreeRides":true,"trainingWeekdays":[],"cycles":[]}
    """#

    // MARK: - Imported activities (#592)

    static let activityColumns = #"""
    ,"activities":["id","start","sport","name","movingSeconds","elapsedSeconds","distanceKm","ascentM","avgPower",
    "maxPower","avgHr","maxHr","avgCadence","kcal","source"]}
    """#

    /// The context's last 8 weeks: a run and a ride.
    static let contextActivities = #"""
    "activities":[
     ["AC710000-0000-4000-8000-000000000002","2026-10-28T07:00:00.000+01:00","run","Lauf",1800,1850,5.1,40,null,null,150,165,null,400,"file"],
     ["AC710000-0000-4000-8000-000000000003","2026-11-01T09:00:00.000+01:00","ride","Sonntagsrunde",7200,7500,61.2,650,185,610,142,171,88,1500,"stravaArchive"]],
    "activityNotes":{"AC710000-0000-4000-8000-000000000003":"Mit Anna"},
    """#

    /// The history: an old ride, one deleted since (inside the context's window) and the run again.
    static let historyActivities = #"""
    "activities":[
     ["AC710000-0000-4000-8000-000000000001","2026-08-15T10:00:00.000+02:00","ride","Alpenpass",14400,16000,80.5,2100,170,700,135,180,80,3000,"stravaArchive"],
     ["AC710000-0000-4000-8000-000000000009","2026-10-20T10:00:00.000+02:00","indoorRide","Gelöscht",3600,3600,30,0,200,400,140,160,90,700,"file"],
     ["AC710000-0000-4000-8000-000000000002","2026-10-28T07:00:00.000+01:00","run","Lauf",1800,1850,5.1,40,null,null,150,165,null,400,"file"]],
    """#

    /// Adds the activity tables (#592) to a file's text.
    static func addingActivities(_ text: String, rows: String) -> String {
        text
            .replacingOccurrences(of: #""amrap"]}"#, with: #""amrap"]"# + activityColumns)
            .replacingOccurrences(of: #""blocks":["#, with: rows + #""blocks":["#)
    }

    /// A fresh folder with both files; `withHistory: false` leaves the history out,
    /// `withFreeRides: true` adds the free-rides container to the context, `withActivities: true`
    /// the imported activities (#592) to both files. `legacyLayout: true` puts the files into the
    /// folder itself, as an app from before #625 wrote them, instead of into `Export/`.
    static func makeFolder(
        withHistory: Bool = true, withFreeRides: Bool = false, withActivities: Bool = false,
        legacyLayout: Bool = false
    ) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "capybara-mcp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var contextText = withFreeRides
            ? context.replacingOccurrences(of: #""blocks":["#, with: #""blocks":["# + freeRidesBlock + ",")
            : context
        var historyText = history
        if withActivities {
            contextText = addingActivities(contextText, rows: contextActivities)
            historyText = addingActivities(historyText, rows: historyActivities)
        }
        let export = legacyLayout ? url : url.appending(path: "Export")
        try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
        try Data(contextText.utf8).write(to: export.appending(path: "capybara-context.json"))
        if withHistory {
            try Data(historyText.utf8).write(to: export.appending(path: "capybara-history.json"))
        }
        return url
    }

    /// `Export/capybara-context.json` in a fixture folder (issue #625).
    static func contextFile(in folder: URL) -> URL {
        folder.appending(path: "Export/capybara-context.json")
    }

    /// `Export/capybara-history.json` in a fixture folder (issue #625).
    static func historyFile(in folder: URL) -> URL {
        folder.appending(path: "Export/capybara-history.json")
    }

    static func tools(folder: URL) -> CapybaraTools {
        var tools = CapybaraTools(folder: ExchangeFolder(url: folder), calendar: calendar)
        tools.now = { now }
        return tools
    }

    // MARK: - Plans

    static let validBlockPlan: JSONValue = [
        "format": "capybara.plan", "formatVersion": 1, "createdBy": "Claude",
        "basedOnExportAt": "2026-11-03T20:15:00.000+01:00",
        "block": ["name": "Test Block", "trainingWeekdays": [2]],
        "weeks": [
            ["name": "W1", "days": [
                ["date": "2026-11-16T00:00:00.000+01:00", "exercises": [
                    ["exerciseId": .string(squatID), "sets": [["reps": 5, "rpe": .number(8)], ["reps": 5, "rpe": .number(7.5)]]]
                ]]
            ]]
        ]
    ]

    /// The valid plan with 0 reps in the first set.
    static var invalidBlockPlan: JSONValue {
        let text = validBlockPlan.encodedString().replacingOccurrences(of: #"{"reps":5,"rpe":8}"#, with: #"{"reps":0,"rpe":8}"#)
        return (try? JSONValue.decode(Data(text.utf8))) ?? .null
    }

    /// Moves week 2's planned Monday to Wednesday.
    static let weekPlan: JSONValue = [
        "format": "capybara.plan", "formatVersion": 1, "kind": "week",
        "basedOnExportAt": "2026-11-03T20:15:00.000+01:00",
        "blockId": .string(autumnBlockID), "weekId": .string(autumnWeek2ID),
        "days": [["dayId": .string(plannedDayID), "checksum": .string(plannedDayChecksum),
                  "date": "2026-11-11T00:00:00.000+01:00", "note": "Homeoffice"]]
    ]

    /// Issue #590: one past block in October, between the summer and the autumn block.
    static let historyPlan: JSONValue = [
        "format": "capybara.plan", "formatVersion": 1, "kind": "history", "createdBy": "Claude",
        "source": "Training 2026.xlsx",
        "blocks": [
            ["name": "Oktober", "weeks": [
                ["name": "W1", "days": [
                    ["date": "2026-10-05T12:00:00.000+02:00", "exercises": [
                        ["exerciseId": .string(squatID), "sets": [
                            ["reps": 5, "weight": .number(100), "rpe": .number(8)],
                            ["reps": 3, "weight": .number(110)]
                        ]]
                    ]],
                    ["date": "2026-10-07T12:00:00.000+02:00", "skipped": true]
                ]]
            ]]
        ]
    ]

    /// Issue #589: the sets of the hand-filled sheet for the planned W2 day, trained early.
    static let trainingLog: JSONValue = [
        "format": "capybara.plan", "formatVersion": 1, "kind": "log", "createdBy": "Claude",
        "sheetCode": "0B7E-B10C00-W2",
        "blockId": .string(autumnBlockID), "weekId": .string(autumnWeek2ID),
        "days": [["dayId": .string(plannedDayID), "date": "2026-11-05T12:00:00.000+01:00", "exercises": [
            ["exerciseId": .string(squatID), "sets": [
                ["reps": 5, "weight": .number(120), "rpe": .number(7)],
                ["reps": 5, "weight": .number(120), "uncertain": ["rpe"]]
            ]],
            ["exerciseId": .string(latPulldownID), "sets": [["reps": 10, "weight": .number(55)]]]
        ]]]
    ]

    /// The history plan moved onto the summer block's day (2026-09-07, only in the history file).
    static var overlappingHistoryPlan: JSONValue {
        let text = historyPlan.encodedString().replacingOccurrences(of: "2026-10-05", with: "2026-09-07")
            .replacingOccurrences(of: "2026-10-07", with: "2026-09-08")
        return (try? JSONValue.decode(Data(text.utf8))) ?? .null
    }
}
