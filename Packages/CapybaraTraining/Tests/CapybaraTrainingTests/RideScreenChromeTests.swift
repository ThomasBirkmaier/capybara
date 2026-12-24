import Testing
@testable import CapybaraTraining

/// Issue #1054: the ride's segments in their power zones, and the controls that a pull past the
/// cards' edge puts away and brings back.
@Suite("RideScreenChrome")
struct RideScreenChromeTests {

    private static let profile = PowerProfile(thresholdWatts: 200)

    private static func segment(power: TargetCorridor.Range? = nil, erg: Int? = nil) -> RideSegment {
        RideSegment(name: "Interval", seconds: 60, mode: erg == nil && power == nil ? .free : .erg, power: power, ergWatts: erg)
    }

    /// The pull's answers, step by step: `#expect` can't call a mutating method itself.
    private static func moves(_ distances: [Double]) -> [Bool] {
        var pull = RideScreenChrome.Pull()
        return distances.map { pull.moved(to: $0) }
    }

    private static func parts(
        hidden: Bool, ready: Bool = false, finished: Bool = false, paused: Bool = false, assistive: Bool = false
    ) -> Set<RideScreenChrome.Part> {
        RideScreenChrome.visibleParts(
            controlsHidden: hidden, isReady: ready, isFinished: finished, isPaused: paused, assistiveAccess: assistive
        )
    }

    // MARK: - Zones

    @Test("A segment takes the zone of its ERG target, else of its power range's middle")
    func sr_0b3d55_ak_hqx6_zoneOfTheTarget() {
        let zone = { TrainingZones.segmentPowerZone($0, profile: Self.profile) }
        #expect(zone(Self.segment(erg: 100)) == 1)
        #expect(zone(Self.segment(power: TargetCorridor.Range(120, 140))) == 2)
        #expect(zone(Self.segment(power: TargetCorridor.Range(190, 210))) == 4)
        #expect(zone(Self.segment(erg: 250)) == 6)
        // An explicit ERG target wins over the range's middle.
        #expect(zone(Self.segment(power: TargetCorridor.Range(120, 140), erg: 250)) == 6)
    }

    @Test("A segment without a power target is zone 1")
    func sr_0b3d55_ak_yphd_noTargetIsZoneOne() {
        #expect(TrainingZones.segmentPowerZone(Self.segment(), profile: Self.profile) == 1)
    }

    @Test("Without an FTP there is no zone")
    func sr_0b3d55_ak_f8sp_noFTPNoZone() {
        #expect(TrainingZones.segmentPowerZone(Self.segment(erg: 250), profile: nil) == nil)
        #expect(TrainingZones.segmentPowerZone(Self.segment(erg: 250), profile: PowerProfile(maxHeartRate: 187)) == nil)
    }

    // MARK: - The pull

    @Test("A pull of 90 points past the top or the bottom edge hides the controls")
    func sr_8ef4bf_ak_scj1_pullHides() {
        // Content 1200 pt in a 800 pt container below a 100 pt bar: top rest -100, bottom rest 400.
        let past = { (offset: Double) in
            RideScreenChrome.overscroll(
                offsetY: offset, contentHeight: 1200, containerHeight: 800, topInset: 100, bottomInset: 0
            )
        }
        #expect(past(-190) == 90)
        #expect(past(490) == 90)
        #expect(past(-100) == 0)
        #expect(past(200) == 0)
        // Content shorter than the screen rests at the top; pulling up is past the bottom edge.
        let short = RideScreenChrome.overscroll(
            offsetY: -10, contentHeight: 500, containerHeight: 800, topInset: 100, bottomInset: 0
        )
        #expect(short == 90)

        var hidden = false
        var pull = RideScreenChrome.Pull()
        _ = pull.moved(to: 40)
        _ = pull.moved(to: 95)
        if pull.released() { hidden.toggle() }
        #expect(hidden)
        #expect(Self.parts(hidden: hidden, ready: false, finished: false, paused: false)
            .isDisjoint(with: [.navigationBar, .deviceRings, .actions]))
    }

    @Test("The same pull brings the controls back")
    func sr_8ef4bf_ak_d699_pullShowsAgain() {
        var hidden = true
        var pull = RideScreenChrome.Pull()
        _ = pull.moved(to: 120)
        if pull.released() { hidden.toggle() }
        #expect(!hidden)
        #expect(Self.parts(hidden: hidden, ready: false, finished: false, paused: false)
            == Set(RideScreenChrome.Part.allCases))
    }

    @Test("A short pull, or one taken back before letting go, changes nothing")
    func sr_8ef4bf_ak_gp6f_shortPullChangesNothing() {
        var pull = RideScreenChrome.Pull()
        _ = pull.moved(to: 89)
        let short = pull.released()
        #expect(!short)

        _ = pull.moved(to: 150)
        _ = pull.moved(to: 60)
        let takenBack = pull.released()
        #expect(!takenBack)

        // Letting go starts over: a release after an armed one doesn't switch again.
        _ = pull.moved(to: 100)
        let first = pull.released()
        let second = pull.released()
        #expect(first)
        #expect(!second)
    }

    @Test("Reaching 90 points signals once, again only after going back below")
    func sr_8ef4bf_ak_k0c7_signalsOnce() {
        #expect(Self.moves([50, 90, 130, 95, 80, 100]) == [false, true, false, false, false, true])
    }

    @Test("On opening, before the start, at the end, while paused and with VoiceOver the controls show")
    func sr_8ef4bf_ak_v1x3_controlsShowOutsideTheRide() {
        let all = Set(RideScreenChrome.Part.allCases)
        // The screen opens with nothing hidden: a new pull starts unarmed.
        #expect(!RideScreenChrome.Pull().isArmed)
        #expect(Self.parts(hidden: false, ready: false, finished: false, paused: false) == all)
        #expect(Self.parts(hidden: true, ready: true, finished: false, paused: false) == all)
        #expect(Self.parts(hidden: true, ready: false, finished: true, paused: false) == all)
        #expect(Self.parts(hidden: true, ready: false, finished: false, paused: true) == all)
        #expect(Self.parts(hidden: true, assistive: true) == all)
    }

    @Test("Hidden controls keep the field at the foot, device problems and hints that need an answer")
    func sr_8ef4bf_ak_tdv8_hintsStay() {
        let shown = Self.parts(hidden: true, ready: false, finished: false, paused: false)
        #expect(shown == [.bottomField, .deviceProblems, .answerableHints])
    }
}
