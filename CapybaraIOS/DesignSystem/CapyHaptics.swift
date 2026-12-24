import SwiftUI
import UIKit
import CapybaraTraining

/// The app's one haptic vocabulary (issue #958): every moment the athlete feels, by name, and how
/// it feels. Physical things are confirmed by touch, never as a running buzz: no haptic repeats in
/// a rhythm, and scrolling alone gives none. The system's own haptics switch is respected by the
/// generators themselves, so there is no switch of our own.
///
/// Where a view has a value that changes with the moment, it uses `.capyHaptic(_:trigger:)`
/// (SwiftUI's `sensoryFeedback`); where the moment is an action without such a value (a confirmed
/// delete, a rest's end, a ride cue), it calls `CapyHaptics.play(_:)`, which uses prepared UIKit
/// generators. When a moment is due is the package's (`RideCueSchedule`, `SetLogCue`); here is
/// only how it feels.
enum CapyHaptics {

    /// Every moment that has a feel, from the table in issue #958.
    enum Moment: Equatable {
        /// A wheel (weight, reps) or picker snaps to the next value.
        case wheelDetent
        /// A set was saved; its exercise has more to come.
        case setSaved
        /// The last open set of an exercise was saved.
        case exerciseDone
        /// The rest got shorter or longer.
        case restAdjusted
        /// The rest (or a hold) is over.
        case restEnded
        /// The session or ride is finished.
        case sessionFinished
        /// A new estimated 1RM or record.
        case personalRecord
        /// One of the ticks at 3, 2, 1 seconds before the next ride segment.
        case intervalTick
        /// The next ride segment begins and targets more watts.
        case intoHarderInterval
        /// The next ride segment begins and targets fewer watts.
        case intoEasierInterval
        /// The next ride segment begins as hard as the last, or without a power target.
        case intoLevelInterval
        /// The ride has stayed outside its target (once per stretch, `RideCueSchedule`).
        case offTarget
        /// A session in the week bar is lifted for a drag.
        case dragLift
        /// The dragged session is over a day it may move to.
        case dragOverDay
        /// The dragged session was dropped on a day it may move to.
        case dragDrop
        /// The dragged session was dropped where it may not go.
        case dragRejected
        /// A switch between modes, ranges or filters (ERG | Free, a time range, a filter chip).
        case toggle
        /// One step of a form's or ride setting's ±.
        case formStep
        /// A confirmed delete (or discard) went through.
        case deleteConfirmed
        /// A drag reached the point where letting go acts, or went back below it (issue #1092).
        case dragThreshold
        /// A row swipe reached the point where letting go acts in full (issue #1092).
        case fullSwipe
        /// A chart reading moved to another data point (issue #1092).
        case readoutPoint
        /// A chart reading moved to its line's highest value (issue #1092).
        case readoutPeak

        /// The moment as SwiftUI's sensory feedback.
        var feedback: SensoryFeedback {
            switch self {
            case .wheelDetent, .dragOverDay, .toggle, .formStep, .dragThreshold, .readoutPoint: .selection
            case .setSaved, .dragDrop, .fullSwipe: .impact(weight: .medium)
            case .readoutPeak: .impact(flexibility: .rigid)
            case .restAdjusted, .intervalTick, .intoLevelInterval, .dragLift: .impact(weight: .light)
            case .intoHarderInterval: .impact(weight: .heavy)
            case .intoEasierInterval: .impact(flexibility: .soft)
            case .exerciseDone, .restEnded, .sessionFinished, .personalRecord: .success
            case .offTarget, .deleteConfirmed: .warning
            case .dragRejected: .error
            }
        }
    }

    /// Plays `moment` now, for actions that have no value to trigger SwiftUI's feedback on.
    static func play(_ moment: Moment) {
        switch moment {
        case .wheelDetent, .dragOverDay, .toggle, .formStep, .dragThreshold, .readoutPoint:
            selection.selectionChanged()
            selection.prepare()
        case .setSaved, .dragDrop, .restAdjusted, .intervalTick, .intoLevelInterval, .dragLift,
             .intoHarderInterval, .intoEasierInterval, .fullSwipe, .readoutPeak:
            if let generator = generator(for: moment) {
                generator.impactOccurred()
                generator.prepare()
            }
        case .exerciseDone, .restEnded, .sessionFinished, .personalRecord:
            notify(.success)
        case .offTarget, .deleteConfirmed:
            notify(.warning)
        case .dragRejected:
            notify(.error)
        }
    }

    /// Wakes the generator of `moment`, so a cue that is due shortly plays without delay (the ride
    /// prepares before its countdown).
    static func prepare(_ moment: Moment) {
        if let generator = generator(for: moment) {
            generator.prepare()
            return
        }
        switch moment {
        case .wheelDetent, .dragOverDay, .toggle, .formStep, .dragThreshold, .readoutPoint: selection.prepare()
        default: notification.prepare()
        }
    }

    // MARK: - Ride and session cues from the package

    /// The feel of a ride cue (`RideCueSchedule`).
    static func moment(for cue: RideCueSchedule.Cue) -> Moment {
        switch cue {
        case .countdown: .intervalTick
        case .intervalChange(.harder): .intoHarderInterval
        case .intervalChange(.easier): .intoEasierInterval
        case .intervalChange(.same): .intoLevelInterval
        case .offTarget: .offTarget
        }
    }

    /// The feel of a drag's or chart reading's detent (`TouchDetent`, issue #1092).
    static func moment(for cue: TouchDetent.Cue) -> Moment {
        switch cue {
        case .threshold: .dragThreshold
        case .full: .fullSwipe
        case .point: .readoutPoint
        case .peak: .readoutPeak
        }
    }

    /// The feel of a set's log (`SetLogCue`).
    static func moment(for cue: SetLogCue) -> Moment {
        switch cue {
        case .setSaved: .setSaved
        case .exerciseDone: .exerciseDone
        }
    }

    // MARK: - Generators

    private static let selection = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)

    private static func generator(for moment: Moment) -> UIImpactFeedbackGenerator? {
        switch moment {
        case .setSaved, .dragDrop, .fullSwipe: medium
        case .readoutPeak: rigid
        case .restAdjusted, .intervalTick, .intoLevelInterval, .dragLift: light
        case .intoHarderInterval: heavy
        case .intoEasierInterval: soft
        default: nil
        }
    }

    private static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        notification.notificationOccurred(type)
        notification.prepare()
    }
}

extension View {
    /// Plays `moment` whenever `trigger` changes (SwiftUI's `sensoryFeedback`, issue #958).
    func capyHaptic<Trigger: Equatable>(_ moment: CapyHaptics.Moment, trigger: Trigger) -> some View {
        sensoryFeedback(moment.feedback, trigger: trigger)
    }

    /// Plays `moment` when `trigger` changes and `condition` holds for the old and new value.
    func capyHaptic<Trigger: Equatable>(
        _ moment: CapyHaptics.Moment, trigger: Trigger, condition: @escaping (Trigger, Trigger) -> Bool
    ) -> some View {
        sensoryFeedback(moment.feedback, trigger: trigger, condition: condition)
    }
}
