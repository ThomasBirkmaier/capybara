import Foundation

/// The built-in interval library (issue #463): a short, time-efficient set Thomas chose; more
/// arrive through planning with Claude. All targets are relative to the power profile.
/// Ids are stable: Claude plans with them (`templateId` in
/// `plan-v1.md`), so an id is never renamed or reused — retire a template by removing it.
/// Issue #856: never change the number, order or duration of a built-in template's segments
/// either. They are what makes rides of it comparable (`RideHistory`), so a change would start a
/// new version and set every earlier ride apart; a different structure gets a new id.
/// Notes and the cadence, heart-rate and power targets may change.
nonisolated public enum RideLibrary {

    public static let templates: [RideTemplate] = [
        vo2max30x15, threshold3x8, subThreshold2x20, vo2max5x3, sweetSpot3x12,
        endurance60, sprint8x10, test20min
    ]

    /// The template with `id`, built-in first, then the athlete's own.
    public static func template(id: String, custom: [RideTemplate] = []) -> RideTemplate? {
        templates.first { $0.id == id } ?? custom.first { $0.id == id }
    }

    /// Every id a plan may use.
    public static func ids(custom: [RideTemplate] = []) -> Set<String> {
        Set(templates.map(\.id) + custom.map(\.id))
    }

    // MARK: - Building blocks

    private typealias Segment = RideTemplate.Segment

    private static func ftp(_ lower: Double, _ upper: Double) -> RelativePowerTarget {
        RelativePowerTarget(.threshold, lower, upper)
    }

    /// Issue #856: the cadence Thomas rides warm-up, recoveries and cool-down at (about 80 rpm).
    private static let easySpin = TargetCorridor.Range(75, 85)

    private static func warmUp(minutes: Int = 10, cadence: TargetCorridor.Range? = nil) -> Segment {
        Segment("Warm-up", seconds: minutes * 60, power: ftp(50, 65), cadence: cadence)
    }

    private static func coolDown(minutes: Int = 10, cadence: TargetCorridor.Range? = nil) -> Segment {
        Segment("Cool-down", seconds: minutes * 60, power: ftp(45, 55), cadence: cadence)
    }

    private static func easy(
        _ seconds: Int, name: String = "Recovery", cadence: TargetCorridor.Range? = nil
    ) -> Segment {
        Segment(name, seconds: seconds, power: ftp(45, 55), cadence: cadence)
    }

    /// `count` × work + rest, without the rest after the last one.
    private static func repeats(_ count: Int, work: (Int) -> [Segment], rest: Segment?) -> [Segment] {
        (1...count).flatMap { index -> [Segment] in
            var block = work(index)
            if index < count, let rest { block.append(rest) }
            return block
        }
    }

    // MARK: - Endurance

    static let endurance60 = RideTemplate(
        id: "endurance-60", name: "Endurance 60 min", category: .endurance,
        segments: [
            warmUp(cadence: easySpin),
            Segment("Endurance", seconds: 40 * 60, power: ftp(65, 72), cadence: TargetCorridor.Range(85, 90)),
            coolDown(cadence: easySpin)
        ]
    )

    // MARK: - Tempo & sweet spot

    static let sweetSpot3x12 = RideTemplate(
        id: "sweetspot-3x12", name: "Sweet Spot 3 × 12", category: .sweetSpot,
        segments: [warmUp()]
            + repeats(3, work: {
                [Segment(
                    "Sweet spot \($0)", seconds: 12 * 60, power: ftp(88, 93), cadence: TargetCorridor.Range(85, 95)
                )]
            }, rest: easy(4 * 60))
            + [coolDown()]
    )

    static let subThreshold2x20 = RideTemplate(
        id: "subthreshold-2x20", name: "Sub-threshold 2 × 20", category: .sweetSpot,
        segments: [warmUp(cadence: easySpin)]
            + repeats(2, work: {
                [Segment(
                    "Sub-threshold \($0)", seconds: 20 * 60, power: ftp(88, 93), cadence: TargetCorridor.Range(85, 95)
                )]
            }, rest: easy(5 * 60, cadence: easySpin))
            + [coolDown(cadence: easySpin)]
    )

    // MARK: - Threshold

    static let threshold3x8 = RideTemplate(
        id: "threshold-3x8", name: "Threshold 3 × 8", category: .threshold,
        segments: [warmUp()]
            + repeats(3, work: {
                [Segment(
                    "Threshold \($0)", seconds: 8 * 60, power: ftp(95, 100), cadence: TargetCorridor.Range(88, 95)
                )]
            }, rest: easy(4 * 60))
            + [coolDown()]
    )

    // MARK: - VO2max

    static let vo2max5x3 = RideTemplate(
        id: "vo2max-5x3", name: "VO2max 5 × 3", category: .vo2max,
        segments: [warmUp()]
            + repeats(5, work: {
                [Segment("VO2max \($0)", seconds: 3 * 60, power: RelativePowerTarget(.map, 95, 100))]
            }, rest: easy(3 * 60))
            + [coolDown()]
    )

    /// 2 sets of 8 × (30 s on, 15 s off). Planned free: ERG can't follow changes this fast.
    /// (ERG is the default; a template opts out per segment.) Issue #856: the 30-second efforts
    /// and the 15-second recoveries between them aim at 90–100 rpm, warm-up, the rest between the sets
    /// and cool-down at about 80; the durations stay as they were, so earlier rides still compare.
    static let vo2max30x15 = RideTemplate(
        id: "vo2max-2x8-30-15", name: "VO2max 2 × 8 × 30/15", category: .vo2max,
        segments: [warmUp(cadence: easySpin)]
            + repeats(2, work: { set in
                repeats(8, work: { _ in
                    [
                        Segment(
                            "On \(set)", seconds: 30, mode: .free, power: RelativePowerTarget(.map, 100, 110),
                            cadence: TargetCorridor.Range(90, 100)
                        ),
                        Segment(
                            "Off \(set)", seconds: 15, mode: .free, power: ftp(45, 55),
                            cadence: TargetCorridor.Range(90, 100)
                        )
                    ]
                }, rest: nil)
            }, rest: easy(3 * 60, cadence: easySpin))
            + [coolDown(cadence: easySpin)]
    )

    // MARK: - Sprint

    // Sprints and tests are planned free on purpose: the rider sets the power, ERG would cap it.

    static let sprint8x10 = RideTemplate(
        id: "sprint-8x10", name: "Sprints 8 × 10 s", category: .sprint,
        segments: [warmUp()]
            + repeats(8, work: {
                [Segment("Sprint \($0)", seconds: 10, mode: .free, power: RelativePowerTarget(.sprint, 90, 100))]
            }, rest: easy(4 * 60 + 50))
            + [coolDown()]
    )

    // MARK: - Tests

    static let test20min = RideTemplate(
        id: "test-20min", name: "20-minute test", category: .test,
        segments: [
            warmUp(),
            Segment("Opener", seconds: 5 * 60, mode: .free, power: ftp(100, 110)),
            easy(10 * 60),
            Segment(
                "Test 20 min", seconds: 20 * 60, mode: .free,
                note: "All out, evenly paced. FTP ≈ 95 % of the average."
            ),
            coolDown()
        ]
    )
}
