import Foundation
import SwiftData

/// What a session keeps outside the store: the shared stopwatch slot (`ActiveWorkoutState`) and
/// the ride state beside it (`ActiveRideState`), each as the JSON the views observe with
/// `@AppStorage`.
public protocol SessionSlots: AnyObject {
    /// `ActiveWorkoutState`'s JSON; empty while no session holds the stopwatch.
    var workoutRaw: String { get set }
    /// `ActiveRideState`'s JSON; empty while no ride is under way.
    var rideRaw: String { get set }
}

public extension SessionSlots {
    var workout: ActiveWorkoutState? { ActiveWorkoutState.decode(workoutRaw) }
    var ride: ActiveRideState? { ActiveRideState.decode(rideRaw) }
}

/// The slots in the user defaults, under the keys the app's `@AppStorage` properties read.
public final class StoredSessionSlots: SessionSlots {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var workoutRaw: String {
        get { defaults.string(forKey: ActiveWorkoutState.storageKey) ?? "" }
        set { defaults.set(newValue, forKey: ActiveWorkoutState.storageKey) }
    }

    public var rideRaw: String {
        get { defaults.string(forKey: ActiveRideState.storageKey) ?? "" }
        set { defaults.set(newValue, forKey: ActiveRideState.storageKey) }
    }
}

/// The ride recordings a session starts over or drops: the sensor hub in the app.
public protocol RideRecordings: AnyObject {
    /// The recording of `dayID`'s ride so far.
    func recording(for dayID: UUID) -> RideSamples
    /// A fresh ride start records from scratch.
    func startFreshRecording(dayID: UUID)
    /// The ride was saved onto its day, or thrown away: its recording goes.
    func clearRecording(dayID: UUID)
}

/// What the session screens do around the shared stopwatch slot: which package calls an action
/// makes, in which order, and what it writes to the slot, the ride state, the recordings and the
/// drafts (issue #676). The views call these functions and keep only what is theirs (dialogs,
/// navigation, `@State`); the session walk (`SessionWalkWorld`) plays the same functions, so it
/// checks what the app does and not a copy of it.
///
/// Time comes in as `now`, so nothing here reads the clock. The ride screens' part, the strength
/// session's (`StrengthSessionFlow`), the route's and the launch's live here; what the sensor
/// hub writes beside the screens is `RideRecordingFlow`.
public struct SessionCoordinator {
    public let slots: any SessionSlots
    /// Nil where no ride can be recording, e.g. a host without the sensor hub.
    public let recordings: (any RideRecordings)?
    public let drafts: SessionDraftStore
    public let context: ModelContext

    /// `slots` and `drafts` default to the ones in the standard user defaults.
    public init(
        slots: (any SessionSlots)? = nil, recordings: (any RideRecordings)?,
        drafts: SessionDraftStore? = nil, context: ModelContext
    ) {
        self.slots = slots ?? StoredSessionSlots()
        self.recordings = recordings
        self.drafts = drafts ?? SessionDraftStore()
        self.context = context
    }

    /// `dayID`'s own stopwatch; nil while another day, or none, holds the slot.
    public func stopwatch(of dayID: UUID) -> ActiveWorkoutState? {
        guard let state = slots.workout, state.dayId == dayID else { return nil }
        return state
    }

    /// Frees what the session of `dayID` holds outside the store, never another day's: the
    /// stopwatch, the ride state, the ride's recording and the staged draft.
    public func release(dayID: UUID) {
        clearSlots(of: dayID)
        recordings?.clearRecording(dayID: dayID)
        drafts.remove(dayID: dayID)
    }

    /// Clears the stopwatch and the ride state where they are `dayID`'s.
    func clearSlots(of dayID: UUID) {
        if WorkoutStopwatchSlot.canClear(storedDayID: slots.workout?.dayId, forDayID: dayID) {
            slots.workoutRaw = ""
        }
        if slots.ride?.dayId == dayID {
            slots.rideRaw = ""
        }
    }
}
