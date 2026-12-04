# Systemic load of the exercise catalog

`systemic-load.md` rates every lifting exercise of the bundled catalog (issue #862). The values in
`ExerciseCatalog+CoreLiftEntries.swift` and `ExerciseCatalog+AccessoryEntries.swift` (`strain:`) come
from it, and `CatalogSystemicLoadTests` fails when the two disagree.

The rubric is an expert convention, not a measurement. Literature backs only the coarse order: a
deadlift costs about as much recovery as a squat (Belcher 2019), a bench press far less, isolation
work next to nothing. Numbers in between are judgement, so keep them on the table below and change a
rating, not a value.

## Columns

| column | meaning |
|---|---|
| `slug`, `name` | the catalog entry |
| `mass` | moved muscle mass: 0 one small muscle (curl, lateral raise), 1 one large muscle or two small ones (leg extension, hyperextension), 2 several large muscles of one region (bench press, pull-up, hip thrust), 3 legs and hips together (squat, deadlift, leg press, lunge) |
| `load` | absolute load: 0 bodyweight or light dumbbells (lateral raise, glute bridge), 1 moderate (goblet squat, dumbbell row), 2 heavy (barbell row, overhead press, good morning), 3 the heaviest lifts (squat, deadlift, bench press, leg press, hip thrust) |
| `axial` | load on the spine: 0 none (bench, machines, leg press), 1 little (lunges with dumbbells, trap-bar pulls from a high position), 2 clear (barbell row, overhead press, split squat with a bar), 3 full (squat, deadlift, good morning) |
| `stability` | stabilisation demand: 0 machine guided (leg press, Smith machine, hack squat), 1 supported (cable, seated), 2 free weight (bench, row, deadlift), 3 free and hard to balance (squat, overhead squat) |
| `score` | the sum S of the four marks, 0–12 |
| `systemicLoad` | the value S maps to (table below) |
| `direct` | the muscles a hard set counts fully for (`MuscleSetCredit`), `;`-separated |

| S | 0–2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| systemic load | 0.05 | 0.15 | 0.30 | 0.35 | 0.45 | 0.60 | 0.70 | 0.80 | 0.85 | 0.95 | 1.0 |

The table is steeper at the top on purpose: one point more on a squat-like lift matters more than
one point more on a cable exercise.

## Changing a value

1. Change the marks of the row and its `score` and `systemicLoad` from the table.
2. Put the same value into the entry's `strain:`. A variation whose value equals its base's keeps
   `strain` out and inherits.
3. A store already on a phone keeps its old value: `seedDefaults` never rewrites an existing
   exercise. A changed value needs a one-time data fix like `ExerciseCatalog+SystemicLoadUpgrade.swift`
   with a new key, frozen old and new values, and only where the stored value is still the old one.
