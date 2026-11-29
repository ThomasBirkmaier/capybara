import Foundation

/// The annotated example from `docs/interchange/plan-v1.md` (issue #442), verbatim — keep the two
/// in sync. `InterchangePlanTests` validates and imports it against a library that mirrors the
/// exercises of the export example (`InterchangeExportFixture.documentationExample`).
enum InterchangePlanFixture {
    static let squatID = "C0FFEE00-0000-4000-8000-000000000001"
    static let pullUpID = "C0FFEE00-0000-4000-8000-000000000002"
    static let latPulldownID = "C0FFEE00-0000-4000-8000-000000000003"
    static let plankID = "C0FFEE00-0000-4000-8000-000000000004"

    static let documentationExample = #"""
    {
      "basedOnExportAt" : "2026-11-22T18:04:31.250+01:00",
      "block" : {
        "name" : "Winter strength",
        "note" : "Goal: hold the squat top set at RPE 8, sessions at most 60 minutes. Week 3 is a deload.",
        "startOneRepMaxes" : [
          {
            "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
            "valueKg" : 182.5
          }
        ],
        "trainingWeekdays" : [
          2,
          5
        ]
      },
      "createdAt" : "2026-11-22T20:15:00.000+01:00",
      "createdBy" : "Claude",
      "format" : "capybara.plan",
      "formatVersion" : 1,
      "newExercises" : [
        {
          "categoryName" : "Main Lifts",
          "key" : "paused-squat",
          "kind" : "variation",
          "load" : "loaded",
          "muscleShares" : {
            "glutes" : 0.3,
            "lower_back_erectors" : 0.2,
            "quads" : 0.5
          },
          "name" : "Paused Squat",
          "oneRepMaxBaseExerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
          "oneRepMaxFactor" : 0.85,
          "target" : "reps"
        }
      ],
      "weeks" : [
        {
          "days" : [
            {
              "date" : "2026-12-07T00:00:00.000+01:00",
              "exercises" : [
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
                  "note" : "Top set, then backoff",
                  "sets" : [
                    {
                      "reps" : 3,
                      "rpe" : 8
                    },
                    {
                      "reps" : 5,
                      "rpe" : 7.5
                    },
                    {
                      "reps" : 5,
                      "rpe" : 7.5
                    },
                    {
                      "reps" : 5,
                      "rpe" : 7.5
                    }
                  ]
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000002",
                  "sets" : [
                    {
                      "reps" : 8,
                      "rpe" : 8,
                      "weight" : 10
                    },
                    {
                      "reps" : 8,
                      "rpe" : 8,
                      "weight" : 10
                    },
                    {
                      "reps" : 8,
                      "rpe" : 8,
                      "weight" : 10
                    }
                  ]
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000004",
                  "sets" : [
                    {
                      "durationSeconds" : 45,
                      "rpe" : 7
                    },
                    {
                      "durationSeconds" : 45,
                      "rpe" : 7
                    }
                  ]
                }
              ],
              "note" : "Warm up the knee well first",
              "sessionType" : "strength"
            },
            {
              "date" : "2026-12-10T00:00:00.000+01:00",
              "exercises" : [
                {
                  "newExerciseKey" : "paused-squat",
                  "sets" : [
                    {
                      "reps" : 4,
                      "rpe" : 7
                    },
                    {
                      "reps" : 4,
                      "rpe" : 7
                    },
                    {
                      "reps" : 4,
                      "rpe" : 7
                    }
                  ]
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000003",
                  "sets" : [
                    {
                      "reps" : 10,
                      "rpe" : 8,
                      "weight" : 60
                    },
                    {
                      "reps" : 10,
                      "rpe" : 8,
                      "weight" : 60
                    },
                    {
                      "reps" : 10,
                      "rpe" : 8,
                      "weight" : 60
                    }
                  ]
                }
              ],
              "sessionType" : "strength"
            }
          ],
          "name" : "W1"
        },
        {
          "days" : [
            {
              "date" : "2026-12-14T00:00:00.000+01:00",
              "exercises" : [
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
                  "note" : "Top set, then backoff",
                  "sets" : [
                    {
                      "reps" : 3,
                      "rpe" : 8.5
                    },
                    {
                      "reps" : 5,
                      "rpe" : 8
                    },
                    {
                      "reps" : 5,
                      "rpe" : 8
                    },
                    {
                      "isAMRAP" : true,
                      "reps" : 5,
                      "rpe" : 8
                    }
                  ]
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000002",
                  "sets" : [
                    {
                      "reps" : 8,
                      "rpe" : 8.5,
                      "weight" : 12.5
                    },
                    {
                      "reps" : 8,
                      "rpe" : 8.5,
                      "weight" : 12.5
                    },
                    {
                      "reps" : 8,
                      "rpe" : 8.5,
                      "weight" : 12.5
                    }
                  ]
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000004",
                  "sets" : [
                    {
                      "durationSeconds" : 50,
                      "rpe" : 7
                    },
                    {
                      "durationSeconds" : 50,
                      "rpe" : 7
                    }
                  ]
                }
              ],
              "sessionType" : "strength"
            },
            {
              "date" : "2026-12-17T00:00:00.000+01:00",
              "exercises" : [
                {
                  "newExerciseKey" : "paused-squat",
                  "sets" : [
                    {
                      "reps" : 4,
                      "rpe" : 7.5
                    },
                    {
                      "reps" : 4,
                      "rpe" : 7.5
                    },
                    {
                      "reps" : 4,
                      "rpe" : 7.5
                    }
                  ]
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000003",
                  "sets" : [
                    {
                      "reps" : 10,
                      "rpe" : 8,
                      "weight" : 62.5
                    },
                    {
                      "reps" : 10,
                      "rpe" : 8,
                      "weight" : 62.5
                    },
                    {
                      "reps" : 10,
                      "rpe" : 8,
                      "weight" : 62.5
                    }
                  ]
                }
              ],
              "sessionType" : "strength"
            }
          ],
          "name" : "W2"
        },
        {
          "days" : [
            {
              "date" : "2026-12-21T00:00:00.000+01:00",
              "exercises" : [
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
                  "note" : "Top set, then backoff",
                  "sets" : [
                    {
                      "reps" : 3,
                      "rpe" : 7
                    },
                    {
                      "reps" : 5,
                      "rpe" : 6.5
                    },
                    {
                      "reps" : 5,
                      "rpe" : 6.5
                    }
                  ]
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000002",
                  "sets" : [
                    {
                      "reps" : 6,
                      "rpe" : 7,
                      "weight" : 0
                    },
                    {
                      "reps" : 6,
                      "rpe" : 7,
                      "weight" : 0
                    },
                    {
                      "reps" : 6,
                      "rpe" : 7,
                      "weight" : 0
                    }
                  ]
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000004",
                  "sets" : [
                    {
                      "durationSeconds" : 45,
                      "rpe" : 7
                    },
                    {
                      "durationSeconds" : 45,
                      "rpe" : 7
                    }
                  ]
                }
              ],
              "sessionType" : "strength"
            },
            {
              "date" : "2026-12-24T00:00:00.000+01:00",
              "exercises" : [
                {
                  "newExerciseKey" : "paused-squat",
                  "sets" : [
                    {
                      "reps" : 4,
                      "rpe" : 6.5
                    },
                    {
                      "reps" : 4,
                      "rpe" : 6.5
                    }
                  ]
                },
                {
                  "exerciseId" : "C0FFEE00-0000-4000-8000-000000000003",
                  "sets" : [
                    {
                      "reps" : 10,
                      "rpe" : 7,
                      "weight" : 50
                    },
                    {
                      "reps" : 10,
                      "rpe" : 7,
                      "weight" : 50
                    },
                    {
                      "reps" : 10,
                      "rpe" : 7,
                      "weight" : 50
                    }
                  ]
                }
              ],
              "sessionType" : "strength"
            }
          ],
          "name" : "Deload"
        }
      ]
    }
    """#
}
