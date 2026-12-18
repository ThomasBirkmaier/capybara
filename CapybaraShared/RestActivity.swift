import ActivityKit
import AppIntents
import Foundation

// Compiled into both the app and the Live Activity widget extension (issue #514): the widget
// draws `RestActivityAttributes` and offers the intents as buttons; the intents themselves run
// in the app's process, where `RestTimerController` applies them. Each intent returns only once
// the change's notification and Live Activity update are out (`settled`, issue #918): iOS may
// suspend the app right after a Lock Screen button's intent returns.

/// The rest timer's Live Activity: one per training session, updated after each logged set and
/// ended with the session.
nonisolated struct RestActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable, Sendable {
        /// When the rest began and ends. After `endsAt` the activity shows "Rest over".
        var startedAt: Date
        var endsAt: Date
        /// The exercise and set that come next, e.g. "Bench Press" and "Set 3 of 5 · 80 kg × 5".
        var exerciseName: String
        var nextSet: String
    }

    /// The training day this activity belongs to.
    var dayID: UUID
    /// Issue #962: the athlete's color scheme (`AppearanceTheme.rawValue`) when the rest began,
    /// for the activity's accent. Optional, so an activity started by an older build still
    /// decodes; nil reads as Lavender.
    var themeRawValue: String?
}

/// −15 s on the rest, from the Lock Screen or the Dynamic Island. Two parameterless intents
/// rather than one with a `@Parameter`: a parameter's property wrapper is a mutable stored
/// property, which a `nonisolated` intent can't hold.
nonisolated struct ShortenRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "15 seconds less rest"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await RestTimerController.shared.adjust(by: -15)
        await RestTimerController.shared.settled()
        #endif
        return .result()
    }
}

/// +15 s on the rest, from the Lock Screen or the Dynamic Island.
nonisolated struct LengthenRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "15 seconds more rest"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await RestTimerController.shared.adjust(by: 15)
        await RestTimerController.shared.settled()
        #endif
        return .result()
    }
}

/// "Skip" on the rest, from the Lock Screen or the Dynamic Island.
nonisolated struct SkipRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Skip rest"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await RestTimerController.shared.skip()
        await RestTimerController.shared.settled()
        #endif
        return .result()
    }
}
