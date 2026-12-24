import Foundation
import SwiftData

/// An athlete in the app: the athlete using it (their own profile) or, since issue #579, a coached
/// athlete they only plan blocks for. Every screen that trains, rides, syncs the calendar or shows
/// progress works on the own profile (`[AthleteProfile].ownProfile`); coached athletes only appear
/// where the app asks for one explicitly.
///
/// The downward relationships cascade so deleting a profile removes its exercises, categories,
/// strength snapshots and training blocks. `blocks` is the inverse of `TrainingBlock.profile`;
/// blocks are still fetched unpredicated and filtered by `profile?.id` in computed properties
/// (never via a `@Query` predicate on the optional relationship).
@Model
public final class AthleteProfile {
    public var id: UUID = UUID()
    public var name: String = ""
    public var createdAt: Date = Date()
    public var sortOrder: Int = 0

    /// The `ExerciseCategory` (by id) that roots this profile's exercise library. When set, only
    /// exercises within that category's subtree are offered in the planner/logger. Stored as a
    /// raw UUID (not a relationship) so a deleted category can never invalidate the profile.
    /// `nil` ⇒ all top-level exercises are available.
    public var trainingRootCategoryId: UUID?

    /// Issue #579: true for an athlete the user coaches (plans for) rather than trains as. The
    /// default `false` makes every profile in a store from before #579 the user's own, with no
    /// migration.
    public var isCoachedAthlete: Bool = false

    /// Issue #751: the accent of this athlete's printed week sheets (`ExportAccent`), read through
    /// `exportAccent`. Empty in a store from before #751, which reads as purple.
    public var exportAccentRaw: String = ""

    /// Issue #462: the power profile (`PowerProfile`) as JSON, read through `powerProfile`.
    /// nil until the athlete enters it in Settings.
    var powerProfileData: Data?

    /// Issue #631: the power profile over time (`PowerProfileHistory`) as JSON, read through
    /// `powerProfileHistory`. nil in a store from before #631 (and until the profile first
    /// changes): the history then reads as the entered profile from its test day.
    var powerProfileHistoryData: Data?

    /// Issue #463: the athlete's own ride templates (`[RideTemplate]`) as JSON, read through
    /// `customRideTemplates`. nil until one is saved or arrives with a plan.
    var customRideTemplatesData: Data?

    /// Issue #658: every focus the athlete applied (`AthleteFocusHistory`) as JSON, read through
    /// `focusHistory`. nil until the first focus file is applied.
    var focusHistoryData: Data?

    @Relationship(deleteRule: .cascade) var exercises: [Exercise] = []
    @Relationship(deleteRule: .cascade) var categories: [ExerciseCategory] = []
    @Relationship(deleteRule: .cascade, inverse: \StrengthSnapshot.profile)
    var strengthSnapshots: [StrengthSnapshot] = []
    @Relationship(deleteRule: .cascade, inverse: \TrainingBlock.profile)
    var blocks: [TrainingBlock] = []

    /// Memoization for the JSON-backed accessors below, keyed on their blobs (see `DecodeCache`).
    /// The ride pages, the power-profile timeline and the zones read these on every render.
    @Transient var powerProfileCache = DecodeCache<PowerProfile?>()
    @Transient var powerProfileHistoryCache = DecodeCache<PowerProfileHistory?>()
    @Transient var customRideTemplatesCache = DecodeCache<[RideTemplate]>()

    public init() {}

    /// The power profile (issue #462); nil when not entered or for an undecodable blob.
    public var powerProfile: PowerProfile? {
        get {
            powerProfileCache.resolve(powerProfileData, fallback: nil) { data -> PowerProfile?? in
                guard let profile = try? JSONDecoder().decode(PowerProfile.self, from: data) else { return nil }
                return .some(profile)
            }
        }
        set { powerProfileData = newValue.flatMap { StoredJSON.encode($0, keeping: powerProfileData) } }
    }

    /// The power profile over time (issue #631). Without a stored history (a store from before
    /// #631), the entered profile from its test day, else from the athlete's creation.
    public var powerProfileHistory: PowerProfileHistory {
        get {
            let blob = powerProfileHistoryData
            let stored = powerProfileHistoryCache.resolve(blob, fallback: nil) { data -> PowerProfileHistory?? in
                guard let history = try? JSONDecoder().decode(PowerProfileHistory.self, from: data) else { return nil }
                return .some(history)
            }
            if let stored { return stored }
            return PowerProfileHistory.seeded(from: powerProfile, since: createdAt, id: id)
        }
        // Issue #894 (review F2): like every other blob, a value JSON can't hold keeps the stored
        // history instead of erasing it.
        set { powerProfileHistoryData = StoredJSON.encode(newValue, keeping: powerProfileHistoryData) }
    }

    /// Saves `profile` as the current one (Settings) and records it in the history from its test
    /// day. Always use this instead of setting `powerProfile`, so the history keeps up.
    public func savePowerProfile(_ profile: PowerProfile, now: Date = Date(), calendar: Calendar = .current) {
        let history = powerProfileHistory
        powerProfileHistory = history.recording(profile, previous: powerProfile, now: now, calendar: calendar)
        powerProfile = profile
    }

    /// Applies one value to the current profile and records it from `date` (a best from a ride
    /// started then, issue #469). `updated` is the whole new profile.
    public func applyPowerProfileValue(
        _ value: PowerProfile.Value, of updated: PowerProfile, from date: Date, calendar: Calendar = .current
    ) {
        let history = powerProfileHistory
        var values = PowerProfile()
        values.setValue(updated.value(value), for: value)
        powerProfileHistory = history.adding(values, from: date, calendar: calendar)
        powerProfile = updated
    }

    /// Adds values known from an earlier day (the power profile's History); the current
    /// profile stays as it is.
    public func addEarlierPowerProfileValues(_ values: PowerProfile, on day: Date, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: day)
        powerProfileHistory = powerProfileHistory.adding(values, from: start, calendar: calendar)
    }

    /// Removes one entry of the history; the current profile stays as it is.
    public func removePowerProfileEntry(_ id: UUID) {
        powerProfileHistory = powerProfileHistory.removing(id)
    }

    /// Every focus applied so far (issue #658); empty for none or an undecodable blob.
    public var focusHistory: AthleteFocusHistory {
        get {
            focusHistoryData.flatMap { try? JSONDecoder().decode(AthleteFocusHistory.self, from: $0) }
                ?? AthleteFocusHistory()
        }
        set {
            focusHistoryData = newValue.versions.isEmpty
                ? nil : StoredJSON.encode(newValue, keeping: focusHistoryData)
        }
    }

    /// The newest focus (issue #658), Claude's latest word; nil before the first one. Since #1146 it
    /// may begin on a later day: the focus in force is `focusHistory.inForce(on:)`.
    public var currentFocus: AthleteFocusHistory.Version? { focusHistory.current }

    /// The athlete's own ride templates (issue #463); empty for none or an undecodable blob.
    public var customRideTemplates: [RideTemplate] {
        get {
            customRideTemplatesCache.resolve(customRideTemplatesData, fallback: []) {
                try? JSONDecoder().decode([RideTemplate].self, from: $0)
            }
        }
        set {
            customRideTemplatesData = newValue.isEmpty
                ? nil : StoredJSON.encode(newValue, keeping: customRideTemplatesData)
        }
    }

    /// Adds `template`, or replaces the own template with the same id. A replaced template's
    /// `basedOn` stays when the new one has none (issue #856): its lineage, and so the history of
    /// its rides, never changes once set.
    public func saveCustomRideTemplate(_ template: RideTemplate) {
        var templates = customRideTemplates
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            var replacement = template
            if replacement.basedOn == nil { replacement.basedOn = templates[index].basedOn }
            templates[index] = replacement
        } else {
            templates.append(template)
        }
        customRideTemplates = templates
    }
}
