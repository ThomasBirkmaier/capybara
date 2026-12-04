# Systemic load rubric of the catalog

One row per lifting exercise of the bundled catalog (issue #862); see `README.md` for the columns and
the score table. `CatalogSystemicLoadTests` reads this table and fails when it and the catalog disagree.

| slug | name | mass | load | axial | stability | score | systemicLoad | direct |
|---|---|---|---|---|---|---|---|---|
| squat | Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| bench | Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| deadlift | Deadlift | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| squat-high-bar | High-Bar Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| squat-front | Front Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| box-squat | Box Squat | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;quads |
| pause-squat | Pause Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| safety-bar-squat | Safety Bar Squat | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;quads |
| zercher-squat | Zercher Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| goblet-squat | Goblet Squat | 3 | 1 | 1 | 1 | 6 | 0.45 | quads |
| overhead-squat | Overhead Squat | 3 | 2 | 3 | 3 | 11 | 0.95 | quads |
| pin-squat | Pin Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| anderson-squat | Anderson Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| hack-squat | Hack Squat (Machine) | 3 | 3 | 1 | 0 | 7 | 0.60 | glutes;quads |
| belt-squat | Belt Squat | 3 | 3 | 0 | 0 | 6 | 0.45 | glutes;quads |
| split-squat | Split Squat (Static Lunge) | 3 | 2 | 2 | 2 | 9 | 0.80 | glutes;quads |
| smith-machine-squat | Smith Machine Squat | 3 | 3 | 2 | 0 | 8 | 0.70 | glutes;quads |
| tempo-squat | Tempo Squat (3-1-0) | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| tempo-squat-2 | Tempo Squat (3-1-3) | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| paused-squat-below-parallel | Paused Squat – Below Parallel | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| paused-squat-at-parallel | Paused Squat – At Parallel | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| pin-squat-below-parallel | Pin Squat – Below Parallel | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| pin-squat-at-parallel | Pin Squat – At Parallel | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| pin-squat-above-parallel | Pin Squat – Above Parallel | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| banded-squat | Banded Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| chain-squat | Chain Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| reverse-band-squat | Reverse-Band Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| 1-5-rep-squat | 1.5 Rep (Bengal) Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| bottom-up-pin-squat | Bottom-Up Pin Squat (dead stop) | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| tempo-front-squat | Tempo Front Squat (3-1-0) | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| tempo-front-squat-2 | Tempo Front Squat (3-1-3) | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| cambered-bar-squat | Cambered Bar Squat | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;quads |
| buffalo-bar-squat | Buffalo Bar Squat | 3 | 3 | 3 | 3 | 12 | 1.00 | glutes;quads |
| bench-close-grip | Close-Grip Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest;triceps |
| bench-tempo | Tempo Bench Press (3-1-0) | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| board-press | Board Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest;triceps |
| floor-press | Floor Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest;triceps |
| spoto-press | Spoto Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| larsen-press | Larsen Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| incline-barbell-bench-press | Incline Barbell Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest;shoulders |
| decline-bench-press | Decline Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| pin-press | Pin Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest;triceps |
| football-bar-bench-press | Football (Swiss) Bar Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest;triceps |
| reverse-band-bench-press | Reverse-Band Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest;triceps |
| wide-grip-bench-press | Wide-Grip Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| tempo-bench-press | Tempo Bench Press (3-1-3) | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| paused-bench-competition-pause | Paused Bench – Competition Pause | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| paused-bench-long-pause | Paused Bench – Long Pause (3–5s) | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| pin-press-off-chest | Pin Press – Off Chest | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| pin-press-sticking-point | Pin Press – Sticking Point | 2 | 3 | 0 | 2 | 7 | 0.60 | chest;triceps |
| pin-press-lockout | Pin Press – Lockout | 2 | 3 | 0 | 2 | 7 | 0.60 | triceps |
| banded-bench-press | Banded Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest;triceps |
| chain-bench-press | Chain Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest;triceps |
| slingshot-bench-press | Slingshot Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| 1-5-rep-bench-press | 1.5 Rep (Bengal) Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| bottom-up-bench | Bottom-Up Bench (dead stop, off pins) | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| cambered-bar-bench-press | Cambered Bar Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| buffalo-bar-bench-press | Buffalo Bar Bench Press | 2 | 3 | 0 | 2 | 7 | 0.60 | chest |
| smith-machine-bench-press | Smith Machine Bench Press | 2 | 3 | 0 | 0 | 5 | 0.35 | chest |
| deadlift-sumo | Sumo Deadlift | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| deadlift-rdl | Romanian Deadlift (RDL) | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings |
| deadlift-deficit | Deficit Deadlift | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| trap-bar-deadlift | Trap Bar Deadlift | 3 | 3 | 3 | 1 | 10 | 0.85 | glutes;quads |
| stiff-leg-deadlift | Stiff-Leg Deadlift | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings |
| snatch-grip-deadlift | Snatch-Grip Deadlift | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| block-pull-rack-pull | Block Pull / Rack Pull | 3 | 3 | 3 | 1 | 10 | 0.85 | glutes;lats_upper_back;lower_back_erectors |
| pause-deadlift | Pause Deadlift | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| deficit-sumo-deadlift | Deficit Sumo Deadlift | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| single-leg-romanian-deadlift | Single-Leg Romanian Deadlift | 2 | 1 | 1 | 2 | 6 | 0.45 | glutes;hamstrings |
| tempo-deadlift | Tempo Deadlift (3-1-0) | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| tempo-deadlift-2 | Tempo Deadlift (3-1-3) | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| paused-deadlift-below-knee | Paused Deadlift – Below Knee | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| paused-deadlift-above-knee | Paused Deadlift – Above Knee | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| pin-pull-below-knee | Pin Pull – Below Knee | 3 | 3 | 3 | 1 | 10 | 0.85 | glutes;hamstrings;lower_back_erectors |
| pin-pull-above-knee | Pin Pull – Above Knee | 3 | 3 | 3 | 1 | 10 | 0.85 | glutes;lats_upper_back;lower_back_erectors |
| pin-pull-mid-thigh-lockout | Pin Pull – Mid-Thigh / Lockout | 2 | 3 | 3 | 1 | 9 | 0.80 | glutes;lower_back_erectors;traps_neck |
| banded-deadlift | Banded Deadlift | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| chain-deadlift | Chain Deadlift | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| reverse-band-deadlift | Reverse-Band Deadlift | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| speed-deadlift | Speed Deadlift (dynamic effort) | 3 | 2 | 3 | 2 | 10 | 0.85 | glutes;hamstrings;lower_back_erectors |
| anderson-deadlift | Anderson Deadlift (from pins) | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| hex-bar-deadlift-high-handle | Hex Bar Deadlift – High Handle | 3 | 3 | 3 | 1 | 10 | 0.85 | glutes;quads |
| deadlift-against-bands | Deadlift Against Bands (ascending) | 3 | 3 | 3 | 2 | 11 | 0.95 | glutes;hamstrings;lower_back_erectors |
| leg-press | Leg Press | 3 | 3 | 0 | 0 | 6 | 0.45 | quads |
| bulgarian-split-squat | Bulgarian Split Squat | 3 | 1 | 1 | 2 | 7 | 0.60 | glutes;quads |
| lunges | Lunges | 3 | 0 | 1 | 2 | 6 | 0.45 | glutes;quads |
| leg-extension | Leg Extension | 1 | 1 | 0 | 0 | 2 | 0.05 | quads |
| leg-curl | Leg Curl | 1 | 1 | 0 | 0 | 2 | 0.05 | hamstrings |
| hip-thrust | Hip Thrust | 2 | 3 | 0 | 2 | 7 | 0.60 | glutes |
| calf-raise | Calf Raise | 0 | 1 | 1 | 0 | 2 | 0.05 | calves |
| walking-lunge | Walking Lunge | 3 | 1 | 1 | 2 | 7 | 0.60 | glutes;quads |
| reverse-lunge | Reverse Lunge | 3 | 1 | 1 | 2 | 7 | 0.60 | glutes;quads |
| step-up | Step-Up | 3 | 1 | 1 | 2 | 7 | 0.60 | glutes;quads |
| glute-bridge | Glute Bridge | 2 | 0 | 0 | 1 | 3 | 0.15 | glutes |
| nordic-hamstring-curl | Nordic Hamstring Curl | 1 | 1 | 0 | 1 | 3 | 0.15 | hamstrings |
| seated-calf-raise | Seated Calf Raise | 0 | 1 | 0 | 0 | 1 | 0.05 | calves |
| standing-calf-raise | Standing Calf Raise | 0 | 1 | 1 | 0 | 2 | 0.05 | calves |
| adductor-machine | Adductor Machine | 1 | 1 | 0 | 0 | 2 | 0.05 | glutes;quads |
| abductor-machine | Abductor Machine | 1 | 1 | 0 | 0 | 2 | 0.05 | glutes |
| sissy-squat | Sissy Squat | 1 | 0 | 0 | 2 | 3 | 0.15 | quads |
| cable-pull-through | Cable Pull-Through | 2 | 1 | 0 | 1 | 4 | 0.30 | glutes;hamstrings |
| glute-kickback | Glute Kickback | 1 | 0 | 0 | 1 | 2 | 0.05 | glutes |
| single-leg-press | Single-Leg Press | 2 | 2 | 0 | 0 | 4 | 0.30 | quads |
| narrow-stance-leg-press | Narrow-Stance (Cyclist) Leg Press | 3 | 3 | 0 | 0 | 6 | 0.45 | quads |
| curtsy-lunge | Curtsy Lunge | 3 | 1 | 1 | 2 | 7 | 0.60 | glutes;quads |
| seated-leg-curl | Seated Leg Curl | 1 | 1 | 0 | 0 | 2 | 0.05 | hamstrings |
| lying-leg-curl | Lying (Prone) Leg Curl | 1 | 1 | 0 | 0 | 2 | 0.05 | hamstrings |
| standing-single-leg-curl | Standing Single-Leg Curl | 1 | 1 | 0 | 0 | 2 | 0.05 | hamstrings |
| barbell-bulgarian-split-squat | Barbell Bulgarian Split Squat | 3 | 2 | 2 | 2 | 9 | 0.80 | glutes;quads |
| machine-hip-thrust | Machine Hip Thrust | 2 | 3 | 0 | 0 | 5 | 0.35 | glutes |
| barbell-walking-lunge | Barbell Walking Lunge | 3 | 2 | 2 | 2 | 9 | 0.80 | glutes;quads |
| leg-press-calf-raise | Leg Press Calf Raise | 0 | 1 | 0 | 0 | 1 | 0.05 | calves |
| donkey-calf-raise | Donkey Calf Raise | 0 | 1 | 1 | 0 | 2 | 0.05 | calves |
| machine-glute-kickback | Machine Glute Kickback | 1 | 1 | 0 | 0 | 2 | 0.05 | glutes |
| pull-up | Pull-Up | 2 | 2 | 0 | 2 | 6 | 0.45 | lats_upper_back |
| lat-pulldown | Lat Pulldown | 2 | 2 | 0 | 1 | 5 | 0.35 | lats_upper_back |
| dumbbell-row-one-arm | One-Arm Dumbbell Row | 2 | 1 | 0 | 2 | 5 | 0.35 | lats_upper_back |
| seated-cable-row | Seated Cable Row | 2 | 2 | 0 | 1 | 5 | 0.35 | lats_upper_back |
| good-morning | Good Morning | 2 | 2 | 3 | 2 | 9 | 0.80 | hamstrings;lower_back_erectors |
| hyperextension | Hyperextensions | 1 | 1 | 1 | 1 | 4 | 0.30 | lower_back_erectors |
| barbell-row | Barbell Row | 2 | 2 | 2 | 2 | 8 | 0.70 | lats_upper_back |
| shrugs | Barbell Shrugs | 1 | 2 | 2 | 0 | 5 | 0.35 | traps_neck |
| chin-up | Chin-Up | 2 | 2 | 0 | 2 | 6 | 0.45 | biceps;lats_upper_back |
| t-bar-row | T-Bar Row | 2 | 2 | 2 | 1 | 7 | 0.60 | lats_upper_back |
| chest-supported-row | Chest-Supported Row | 2 | 2 | 0 | 1 | 5 | 0.35 | lats_upper_back |
| pendlay-row | Pendlay Row | 2 | 2 | 2 | 2 | 8 | 0.70 | lats_upper_back |
| straight-arm-pulldown | Straight-Arm Pulldown | 1 | 0 | 0 | 1 | 2 | 0.05 | lats_upper_back |
| meadows-row | Meadows Row | 2 | 2 | 1 | 2 | 7 | 0.60 | lats_upper_back |
| reverse-hyperextension | Reverse Hyperextension | 2 | 1 | 0 | 1 | 4 | 0.30 | glutes;lower_back_erectors |
| single-arm-lat-pulldown | Single-Arm Lat Pulldown | 2 | 1 | 0 | 1 | 4 | 0.30 | lats_upper_back |
| inverted-row | Inverted Row | 2 | 1 | 0 | 1 | 4 | 0.30 | lats_upper_back |
| kroc-row | Kroc Row | 2 | 2 | 1 | 2 | 7 | 0.60 | lats_upper_back |
| wide-grip-lat-pulldown | Wide-Grip Lat Pulldown | 2 | 2 | 0 | 1 | 5 | 0.35 | lats_upper_back |
| close-grip-lat-pulldown | Close-Grip (V-Bar) Lat Pulldown | 2 | 2 | 0 | 1 | 5 | 0.35 | lats_upper_back |
| reverse-grip-lat-pulldown | Reverse-Grip (Underhand) Lat Pulldown | 2 | 2 | 0 | 1 | 5 | 0.35 | biceps;lats_upper_back |
| wide-grip-cable-row | Wide-Grip Cable Row | 2 | 2 | 0 | 1 | 5 | 0.35 | lats_upper_back |
| one-arm-cable-row | One-Arm Cable Row | 2 | 1 | 0 | 1 | 4 | 0.30 | lats_upper_back |
| machine-row | Machine Row (Chest-Supported) | 2 | 2 | 0 | 0 | 4 | 0.30 | lats_upper_back |
| dumbbell-shrugs | Dumbbell Shrugs | 1 | 1 | 1 | 1 | 4 | 0.30 | traps_neck |
| cable-shrugs | Cable Shrugs | 1 | 1 | 0 | 0 | 2 | 0.05 | traps_neck |
| incline-dumbbell-press | Incline Dumbbell Press | 2 | 2 | 0 | 2 | 6 | 0.45 | chest |
| dips | Dips | 2 | 2 | 0 | 2 | 6 | 0.45 | chest;triceps |
| cable-fly | Cable Fly | 1 | 0 | 0 | 1 | 2 | 0.05 | chest |
| pec-deck | Butterfly (Machine) | 1 | 0 | 0 | 0 | 1 | 0.05 | chest |
| flat-dumbbell-press | Flat Dumbbell Press | 2 | 2 | 0 | 2 | 6 | 0.45 | chest |
| decline-dumbbell-press | Decline Dumbbell Press | 2 | 2 | 0 | 2 | 6 | 0.45 | chest |
| incline-cable-fly | Incline Cable Fly | 1 | 0 | 0 | 1 | 2 | 0.05 | chest |
| low-to-high-cable-fly | Low-to-High Cable Fly | 1 | 0 | 0 | 1 | 2 | 0.05 | chest |
| pec-deck-2 | Pec Deck | 1 | 0 | 0 | 0 | 1 | 0.05 | chest |
| push-up | Push-Up | 2 | 1 | 0 | 1 | 4 | 0.30 | chest |
| landmine-press | Landmine Press | 2 | 1 | 1 | 1 | 5 | 0.35 | chest;shoulders |
| svend-press | Svend Press | 1 | 0 | 0 | 1 | 2 | 0.05 | chest |
| incline-machine-press | Incline Machine Press | 2 | 2 | 0 | 0 | 4 | 0.30 | chest |
| incline-cable-press | Incline Cable Press | 2 | 1 | 0 | 1 | 4 | 0.30 | chest |
| flat-machine-chest-press | Flat Machine Chest Press | 2 | 2 | 0 | 0 | 4 | 0.30 | chest |
| flat-cable-press | Flat Cable Press | 2 | 1 | 0 | 1 | 4 | 0.30 | chest |
| decline-machine-press | Decline Machine Press | 2 | 2 | 0 | 0 | 4 | 0.30 | chest |
| standing-dumbbell-fly | Standing Dumbbell Fly | 1 | 0 | 0 | 1 | 2 | 0.05 | chest |
| incline-dumbbell-fly | Incline Dumbbell Fly | 1 | 0 | 0 | 1 | 2 | 0.05 | chest |
| decline-cable-fly | Decline Cable Fly | 1 | 0 | 0 | 1 | 2 | 0.05 | chest |
| machine-dip | Machine Dip (Assisted/Weighted) | 2 | 2 | 0 | 0 | 4 | 0.30 | chest;triceps |
| overhead-press | Overhead Press | 2 | 2 | 2 | 2 | 8 | 0.70 | shoulders |
| lateral-raise | Lateral Raise | 0 | 0 | 0 | 1 | 1 | 0.05 | shoulders |
| front-raise | Front Raise | 0 | 0 | 0 | 1 | 1 | 0.05 | shoulders |
| reverse-fly | Reverse Fly | 0 | 0 | 0 | 1 | 1 | 0.05 | shoulders |
| arnold-press | Arnold Press | 2 | 1 | 0 | 2 | 5 | 0.35 | shoulders |
| face-pull | Face Pull | 0 | 0 | 0 | 1 | 1 | 0.05 | shoulders;traps_neck |
| push-press | Push Press | 2 | 2 | 2 | 3 | 9 | 0.80 | shoulders |
| seated-dumbbell-shoulder-press | Seated Dumbbell Shoulder Press | 2 | 1 | 0 | 2 | 5 | 0.35 | shoulders |
| cable-lateral-raise | Cable Lateral Raise | 0 | 0 | 0 | 1 | 1 | 0.05 | shoulders |
| barbell-upright-row | Barbell Upright Row | 1 | 1 | 1 | 1 | 4 | 0.30 | shoulders;traps_neck |
| cuban-press | Cuban Press | 0 | 0 | 0 | 1 | 1 | 0.05 | shoulders |
| behind-the-neck-press | Behind-the-Neck Press | 2 | 2 | 2 | 2 | 8 | 0.70 | shoulders |
| bradford-press | Bradford Press | 2 | 1 | 2 | 2 | 7 | 0.60 | shoulders |
| y-raise | Y-Raise | 0 | 0 | 0 | 1 | 1 | 0.05 | shoulders;traps_neck |
| machine-lateral-raise | Machine Lateral Raise | 0 | 0 | 0 | 0 | 0 | 0.05 | shoulders |
| cable-front-raise | Cable Front Raise | 0 | 0 | 0 | 1 | 1 | 0.05 | shoulders |
| cable-reverse-fly | Cable Reverse Fly | 0 | 0 | 0 | 1 | 1 | 0.05 | shoulders |
| machine-reverse-fly | Machine Reverse Fly (Rear Delt) | 0 | 0 | 0 | 0 | 0 | 0.05 | shoulders |
| standing-dumbbell-shoulder-press | Standing Dumbbell Shoulder Press | 2 | 1 | 1 | 2 | 6 | 0.45 | shoulders |
| machine-shoulder-press | Machine Shoulder Press | 2 | 1 | 0 | 0 | 3 | 0.15 | shoulders |
| smith-machine-overhead-press | Smith Machine Overhead Press | 2 | 2 | 0 | 0 | 4 | 0.30 | shoulders |
| dumbbell-upright-row | Dumbbell Upright Row | 1 | 1 | 0 | 1 | 3 | 0.15 | shoulders;traps_neck |
| cable-upright-row | Cable Upright Row | 1 | 1 | 0 | 0 | 2 | 0.05 | shoulders;traps_neck |
| triceps-pushdown | Triceps Pushdown (Cable) | 0 | 0 | 0 | 0 | 0 | 0.05 | triceps |
| triceps-kickback | Dumbbell Triceps Kickback | 0 | 1 | 0 | 1 | 2 | 0.05 | triceps |
| skullcrusher | Barbell Skullcrusher | 0 | 1 | 0 | 1 | 2 | 0.05 | triceps |
| biceps-curl | Barbell Curl | 0 | 1 | 1 | 1 | 3 | 0.15 | biceps |
| hammer-curl | Hammer Curls | 0 | 1 | 0 | 1 | 2 | 0.05 | biceps;forearms |
| wrist-curl | Barbell Wrist Curl | 0 | 1 | 0 | 1 | 2 | 0.05 | forearms |
| close-grip-push-up | Close-Grip Push-Up | 2 | 1 | 0 | 1 | 4 | 0.30 | chest;triceps |
| overhead-triceps-extension | Overhead Triceps Extension | 0 | 1 | 0 | 1 | 2 | 0.05 | triceps |
| barbell-preacher-curl | Barbell Preacher Curl | 0 | 1 | 0 | 1 | 2 | 0.05 | biceps |
| concentration-curl | Concentration Curl | 0 | 1 | 0 | 1 | 2 | 0.05 | biceps |
| cable-curl | Cable Curl | 0 | 1 | 0 | 1 | 2 | 0.05 | biceps |
| barbell-reverse-curl | Barbell Reverse Curl | 0 | 1 | 0 | 1 | 2 | 0.05 | biceps;forearms |
| zottman-curl | Zottman Curl | 0 | 1 | 0 | 1 | 2 | 0.05 | biceps;forearms |
| ez-bar-curl | EZ-Bar Curl | 0 | 1 | 1 | 1 | 3 | 0.15 | biceps |
| diamond-push-up | Diamond Push-Up | 2 | 1 | 0 | 1 | 4 | 0.30 | triceps |
| bench-dip | Bench Dip | 1 | 1 | 0 | 1 | 3 | 0.15 | triceps |
| dumbbell-curl | Dumbbell Curl | 0 | 1 | 0 | 1 | 2 | 0.05 | biceps |
| machine-curl | Machine Curl | 0 | 0 | 0 | 0 | 0 | 0.05 | biceps |
| dumbbell-skullcrusher | Dumbbell Skullcrusher | 0 | 1 | 0 | 1 | 2 | 0.05 | triceps |
| cable-skullcrusher | Cable Skullcrusher (Rope, Lying) | 0 | 1 | 0 | 1 | 2 | 0.05 | triceps |
| dumbbell-preacher-curl | Dumbbell Preacher Curl | 0 | 1 | 0 | 1 | 2 | 0.05 | biceps |
| machine-preacher-curl | Machine Preacher Curl | 0 | 0 | 0 | 0 | 0 | 0.05 | biceps |
| cable-triceps-kickback | Cable Triceps Kickback | 0 | 0 | 0 | 0 | 0 | 0.05 | triceps |
| cable-wrist-curl | Cable Wrist Curl | 0 | 0 | 0 | 0 | 0 | 0.05 | forearms |
| dumbbell-reverse-curl | Dumbbell Reverse Curl | 0 | 1 | 0 | 1 | 2 | 0.05 | biceps;forearms |
| cable-reverse-curl | Cable Reverse Curl (Straight Bar) | 0 | 1 | 0 | 1 | 2 | 0.05 | biceps;forearms |
| plank | Plank | 1 | 0 | 0 | 1 | 2 | 0.05 | core |
| cable-crunch | Cable Crunch | 1 | 0 | 0 | 1 | 2 | 0.05 | core |
| ab-wheel-rollout | Ab Wheel Rollout | 1 | 0 | 0 | 2 | 3 | 0.15 | core |
| hanging-leg-raise | Hanging Leg Raise | 1 | 0 | 0 | 2 | 3 | 0.15 | core |
| pallof-press | Pallof Press | 1 | 0 | 0 | 1 | 2 | 0.05 | core |
| bodyweight-russian-twist | Bodyweight Russian Twist | 1 | 0 | 0 | 1 | 2 | 0.05 | core |
| sit-up | Sit-Up | 1 | 0 | 0 | 1 | 2 | 0.05 | core |
| mountain-climber | Mountain Climber | 1 | 0 | 0 | 1 | 2 | 0.05 | core |
| side-plank | Side Plank | 1 | 0 | 0 | 1 | 2 | 0.05 | core |
| dead-bug | Dead Bug | 1 | 0 | 0 | 1 | 2 | 0.05 | core |
| weighted-decline-sit-up | Weighted Decline Sit-Up | 1 | 1 | 0 | 1 | 3 | 0.15 | core |
| dragon-flag | Dragon Flag | 1 | 0 | 0 | 2 | 3 | 0.15 | core |
| v-up | V-Up | 1 | 0 | 0 | 1 | 2 | 0.05 | core |
| machine-ab-crunch | Machine Ab Crunch | 1 | 0 | 0 | 0 | 1 | 0.05 | core |
| cable-russian-twist | Cable Russian Twist | 1 | 0 | 0 | 1 | 2 | 0.05 | core |
| landmine-twist | Landmine Twist | 1 | 1 | 0 | 1 | 3 | 0.15 | core |
