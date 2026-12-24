import Foundation

/// Issue #1054: the live ride's controls (the navigation bar with Back, ride time and End, the
/// device rings, Pause and Skip) can be put away for an almost full screen of cards, and brought
/// back, by pulling the cards far past their top or bottom edge and letting go, like a pull to
/// refresh. The field at the foot, hints that want an answer and device problems never go away
/// with them.
nonisolated public enum RideScreenChrome {

    /// How far, in points, the cards must be pulled past an edge before letting go switches.
    public static let pullThreshold: Double = 90

    /// The parts of the ride screen around the cards.
    nonisolated public enum Part: CaseIterable, Sendable {
        /// Back, the ride time and End.
        case navigationBar
        /// One ring per paired device with its battery.
        case deviceRings
        /// Pause (Resume) and Skip interval.
        case actions
        /// Issue #1144: the field at the foot, with the next segment and the efforts' − / +, or a
        /// free ride's trainer settings. It never goes away.
        case bottomField
        /// A lost device or a trainer that refuses its targets.
        case deviceProblems
        /// The form hint, the heart-rate brake, the heart-rate hold and Undo after a skip.
        case answerableHints
    }

    /// The parts shown: everything unless the rider hid the controls of a running ride. Before
    /// the start, at the ride's end (Start ride, Save ride) and while it is paused (Resume, End)
    /// the controls always show, and so they do with VoiceOver or Switch Control on, which can't
    /// pull the cards.
    public static func visibleParts(
        controlsHidden: Bool, isReady: Bool, isFinished: Bool, isPaused: Bool, assistiveAccess: Bool = false
    ) -> Set<Part> {
        let all = Set(Part.allCases)
        guard controlsHidden, !isReady, !isFinished, !isPaused, !assistiveAccess else { return all }
        return all.subtracting([.navigationBar, .deviceRings, .actions])
    }

    /// How far the content stands past its top or bottom edge, in points; 0 inside them. The
    /// rest position at the top is `-topInset`; at the bottom it is where the content's end meets
    /// the container's (or the top rest position when the content is shorter than the container).
    public static func overscroll(
        offsetY: Double, contentHeight: Double, containerHeight: Double, topInset: Double, bottomInset: Double
    ) -> Double {
        let top = -topInset
        let bottom = max(contentHeight + bottomInset - containerHeight, top)
        if offsetY < top { return top - offsetY }
        if offsetY > bottom { return offsetY - bottom }
        return 0
    }

    /// The pull that toggles the controls: it arms when it reaches `pullThreshold`, disarms when
    /// it goes back below it, and switches only when the rider lets go while armed.
    nonisolated public struct Pull: Equatable, Sendable {
        public private(set) var isArmed = false

        public init() {}

        /// The pull now stands `distance` points past an edge. True when it just armed, the moment
        /// the screen signals that letting go will switch.
        public mutating func moved(to distance: Double) -> Bool {
            let wasArmed = isArmed
            isArmed = distance >= RideScreenChrome.pullThreshold
            return isArmed && !wasArmed
        }

        /// The rider let go. True when the controls switch; the pull starts over either way.
        public mutating func released() -> Bool {
            defer { isArmed = false }
            return isArmed
        }
    }
}

nonisolated extension TrainingZones {
    /// Issue #1054: the power zone number a planned segment is drawn in on every ride strip (the
    /// library, Today, the ride day and the live ride alike): the zone of its ERG target, which is
    /// the middle of its power range when no ERG watts are planned; zone 1 without a power target.
    /// nil without an FTP, where the strips draw the ride color at the segment's intensity.
    public static func segmentPowerZone(_ segment: RideSegment, profile: PowerProfile?) -> Int? {
        guard !powerZones(profile: profile).isEmpty else { return nil }
        guard let watts = segment.ergTarget else { return 1 }
        return powerZone(for: Double(watts), profile: profile)?.number ?? 1
    }
}
