import Foundation

/// The annotated example from `docs/interchange/export-v1.md` (issue #441), verbatim — keep the
/// two in sync. `InterchangeExportTests` decodes it to prove the documented format and the
/// `Codable` types agree.
enum InterchangeExportFixture {
    static let documentationExample = #"""
    {
      "appVersion" : "1.4 (52)",
      "blocks" : [
        {
          "createdAt" : "2026-10-26T19:12:03.000+01:00",
          "cycles" : [
            {
              "accessoryProgression" : {
                "config" : {
                  "repsDelta" : 0,
                  "rirDelta" : 0,
                  "setsDelta" : 0,
                  "weightDeltaAbsolute" : 2.5
                },
                "type" : "moreWeight"
              },
              "days" : [
                {
                  "averageSetGapSeconds" : 154.5,
                  "date" : "2026-11-02T00:00:00.000+01:00",
                  "durationSeconds" : 3720,
                  "exercises" : [
                    {
                      "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
                      "exerciseName" : "Squat",
                      "id" : "E5E10001-0000-4000-8000-000000000001",
                      "loggedSets" : [
                        {
                          "completedAt" : "2026-11-02T18:09:02.000+01:00",
                          "isSkipped" : false,
                          "reps" : 5,
                          "rpe" : 7.5,
                          "setIndex" : 0,
                          "weight" : 140
                        },
                        {
                          "completedAt" : "2026-11-02T18:13:20.000+01:00",
                          "isSkipped" : false,
                          "reps" : 7,
                          "rpe" : 9,
                          "setIndex" : 1,
                          "weight" : 140
                        }
                      ],
                      "note" : "",
                      "plannedSets" : [
                        {
                          "isAMRAP" : false,
                          "reps" : 5,
                          "rpe" : 7.5,
                          "setIndex" : 0
                        },
                        {
                          "isAMRAP" : true,
                          "reps" : 5,
                          "rpe" : 9,
                          "setIndex" : 1
                        }
                      ],
                      "sortOrder" : 0,
                      "status" : "planned"
                    },
                    {
                      "exerciseId" : "C0FFEE00-0000-4000-8000-000000000003",
                      "exerciseName" : "Pull-Up",
                      "id" : "E5E10001-0000-4000-8000-000000000002",
                      "loggedExerciseId" : "C0FFEE00-0000-4000-8000-000000000002",
                      "loggedSets" : [
                        {
                          "completedAt" : "2026-11-02T18:15:55.000+01:00",
                          "isSkipped" : false,
                          "reps" : 8,
                          "rpe" : 8,
                          "setIndex" : 0,
                          "weight" : 10
                        }
                      ],
                      "note" : "Lat pulldown taken",
                      "plannedSets" : [
                        {
                          "isAMRAP" : false,
                          "reps" : 8,
                          "rpe" : 8,
                          "setIndex" : 0,
                          "weight" : 60
                        }
                      ],
                      "sortOrder" : 1,
                      "status" : "planned"
                    },
                    {
                      "exerciseId" : "C0FFEE00-0000-4000-8000-000000000004",
                      "exerciseName" : "Plank",
                      "id" : "E5E10001-0000-4000-8000-000000000003",
                      "loggedSets" : [
                        {
                          "isSkipped" : true,
                          "reps" : 0,
                          "setIndex" : 0,
                          "weight" : 0
                        }
                      ],
                      "note" : "",
                      "plannedSets" : [
                        {
                          "durationSeconds" : 60,
                          "isAMRAP" : false,
                          "reps" : 0,
                          "rpe" : 0,
                          "setIndex" : 0
                        }
                      ],
                      "sortOrder" : 2,
                      "status" : "skipped"
                    }
                  ],
                  "id" : "DA100001-0000-4000-8000-000000000001",
                  "iterationIndex" : 0,
                  "note" : "Knee slightly irritated",
                  "performedSetCount" : 3,
                  "sessionType" : "strength",
                  "setGapSampleCount" : 2,
                  "sortOrder" : 0,
                  "startedAt" : "2026-11-02T18:02:10.000+01:00",
                  "status" : "completed",
                  "timeToFirstSetSeconds" : 412,
                  "tonnageKg" : 1680
                },
                {
                  "date" : "2026-11-04T00:00:00.000+01:00",
                  "exercises" : [],
                  "id" : "DA100001-0000-4000-8000-000000000002",
                  "iterationIndex" : 0,
                  "note" : "",
                  "performedSetCount" : 0,
                  "sessionType" : "strength",
                  "sortOrder" : 1,
                  "status" : "planned",
                  "tonnageKg" : 0
                }
              ],
              "id" : "C1C10001-0000-4000-8000-000000000001",
              "isRoot" : true,
              "iterations" : 1,
              "name" : "Week 1",
              "progression" : {
                "config" : {
                  "repsDelta" : 0,
                  "rirDelta" : -0.5,
                  "setsDelta" : 0,
                  "weightDeltaAbsolute" : 0
                },
                "type" : "moreWeight"
              },
              "sortOrder" : 0
            }
          ],
          "id" : "B10C0001-0000-4000-8000-000000000001",
          "isArchived" : false,
          "name" : "Autumn strength",
          "plannedOneRepMaxes" : [
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
              "valueKg" : 175
            }
          ],
          "startDate" : "2026-11-02T00:00:00.000+01:00",
          "status" : "active",
          "trainingWeekdays" : [
            2,
            4,
            6
          ]
        }
      ],
      "exercises" : [
        {
          "catalogKey" : "capy.exercise.squat",
          "categoryName" : "Main Lifts",
          "id" : "C0FFEE00-0000-4000-8000-000000000001",
          "kind" : "main_lift",
          "load" : "loaded",
          "muscleShares" : {
            "glutes" : 0.3,
            "lower_back_erectors" : 0.2,
            "quads" : 0.5
          },
          "name" : "Squat",
          "target" : "reps"
        },
        {
          "catalogKey" : "capy.exercise.pull-up",
          "categoryName" : "Back",
          "id" : "C0FFEE00-0000-4000-8000-000000000002",
          "kind" : "accessory",
          "load" : "bodyweightPlus",
          "muscleShares" : {
            "biceps" : 0.2,
            "lats_upper_back" : 0.8
          },
          "name" : "Pull-Up",
          "target" : "reps"
        },
        {
          "categoryName" : "Back",
          "id" : "C0FFEE00-0000-4000-8000-000000000003",
          "kind" : "accessory",
          "load" : "loaded",
          "muscleShares" : {
            "lats_upper_back" : 1
          },
          "name" : "Lat Pulldown",
          "target" : "reps"
        },
        {
          "categoryName" : "Core",
          "id" : "C0FFEE00-0000-4000-8000-000000000004",
          "kind" : "accessory",
          "load" : "bodyweight",
          "muscleShares" : {
            "core" : 1
          },
          "name" : "Plank",
          "target" : "time"
        }
      ],
      "exportedAt" : "2026-11-22T18:04:31.250+01:00",
      "format" : "capybara.export",
      "formatVersion" : 1,
      "oneRepMaxHistory" : [
        {
          "effectiveDate" : "2026-10-01T08:00:00.000+02:00",
          "id" : "5A0E0001-0000-4000-8000-000000000001",
          "values" : [
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
              "source" : "entered",
              "valueKg" : 175
            }
          ]
        },
        {
          "effectiveDate" : "2026-11-02T19:10:00.000+01:00",
          "id" : "5A0E0001-0000-4000-8000-000000000002",
          "values" : [
            {
              "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
              "source" : "projected",
              "valueKg" : 182.5
            }
          ]
        }
      ],
      "profile" : {
        "createdAt" : "2026-03-01T09:15:00.000+01:00",
        "id" : "0B7E1C5A-2D4F-4E8A-9C3B-6A1D2E3F4A01",
        "name" : "Alex"
      },
      "unitPreference" : "kg"
    }
    """#

    /// The reserved cycling day from the doc's "Rides" section — one `days[]` entry.
    static let cyclingDayExample = #"""
    {
      "cycling" : {
        "name" : "Sweet Spot 3×8",
        "result" : {
          "avgCadence" : 89,
          "avgHeartRate" : 138,
          "avgPower" : 201,
          "cadenceSource" : "trainer",
          "durationSeconds" : 2700,
          "finishedAt" : "2026-11-05T07:45:20.000+01:00",
          "kilojoules" : 543,
          "maxHeartRate" : 162,
          "maxPower" : 312,
          "normalizedPower" : 214,
          "powerSource" : "pedals",
          "rpe" : 7,
          "samples" : {
            "cadence" : [
              84,
              88,
              null,
              90
            ],
            "heartRate" : [
              102,
              108,
              111,
              114
            ],
            "intervalSeconds" : 10,
            "power" : [
              118,
              135,
              null,
              142
            ]
          },
          "segments" : [
            {
              "actualSeconds" : 600,
              "avgCadence" : 90,
              "avgHeartRate" : 118,
              "avgPower" : 141,
              "index" : 0,
              "modeUsed" : "free",
              "skipped" : false,
              "timeInTarget" : {
                "cadence" : 0.88,
                "power" : 0.92
              }
            },
            {
              "actualSeconds" : 1500,
              "avgCadence" : 88,
              "avgHeartRate" : 152,
              "avgPower" : 238,
              "index" : 1,
              "modeUsed" : "mixed",
              "skipped" : false,
              "timeInTarget" : {
                "heartRate" : 0.81,
                "power" : 0.97
              }
            },
            {
              "actualSeconds" : 600,
              "avgCadence" : 90,
              "avgHeartRate" : 131,
              "avgPower" : 150,
              "index" : 2,
              "modeUsed" : "free",
              "skipped" : false,
              "timeInTarget" : {}
            }
          ],
          "source" : "trainer",
          "startedAt" : "2026-11-05T07:00:12.000+01:00"
        },
        "segments" : [
          {
            "cadence" : [
              85,
              95
            ],
            "mode" : "free",
            "name" : "Warm-up",
            "power" : [
              120,
              160
            ],
            "seconds" : 600
          },
          {
            "ergWatts" : 238,
            "heartRate" : [
              145,
              160
            ],
            "mode" : "erg",
            "name" : "Sweet Spot",
            "note" : "relaxed upper body",
            "power" : [
              230,
              245
            ],
            "seconds" : 1500
          },
          {
            "mode" : "free",
            "name" : "Cool-down",
            "seconds" : 600
          }
        ]
      },
      "date" : "2026-11-05T00:00:00.000+01:00",
      "durationSeconds" : 2700,
      "exercises" : [],
      "id" : "DA100001-0000-4000-8000-000000000003",
      "iterationIndex" : 0,
      "note" : "",
      "performedSetCount" : 0,
      "sessionType" : "cycling",
      "sortOrder" : 2,
      "status" : "completed",
      "tonnageKg" : 0
    }
    """#
}
