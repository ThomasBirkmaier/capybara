import Foundation
import SwiftData

/// A versioned snapshot of the athlete's main-lift 1-rep-maxes, effective from `effectiveDate`
/// until a later snapshot supersedes it.
///
/// Multiple snapshots per profile form a history: recording a new 1RM creates a *new* snapshot
/// rather than mutating the old one, so a training day from months ago resolves to the 1RM that
/// was valid then (see `PhysiologyResolver` / `OneRepMax`).
@Model
public final class StrengthSnapshot {
    public var id: UUID = UUID()
    /// Values apply from this instant forward, until a later snapshot supersedes them.
    public var effectiveDate: Date = Date()

    /// Versioned 1-rep-maxes for the profile's main lifts, keyed by the exercise's `Exercise.id`
    /// → 1RM in kg. Serialized JSON (`[UUID: Double]`); nil = none. Read/written through
    /// `oneRepMaxes`.
    var oneRepMaxesData: Data?

    /// Per-exercise provenance of `oneRepMaxes`: exercise id → `OneRMSource` raw value. Serialized
    /// JSON (`[UUID: String]`); nil = none. A missing entry (every value recorded before this tag
    /// existed, or an exercise this snapshot never tagged) reads as `.entered` through
    /// `oneRMSources` — no migration needed for existing data.
    var oneRMSourcesData: Data?

    public var profile: AthleteProfile?

    /// Memoization for `oneRepMaxes`, keyed on `oneRepMaxesData` — see `DecodeCache`. Internal
    /// (not `private`) so the issue #320 regression tests can assert on `decodeCount` via
    /// `@testable import`.
    @Transient var oneRepMaxesCache = DecodeCache<[UUID: Double]>()
    /// Memoization for `oneRMSources`, keyed on `oneRMSourcesData` — see `DecodeCache`.
    @Transient var oneRMSourcesCache = DecodeCache<[UUID: OneRMSource]>()

    public init() {}

    /// Typed view of `oneRepMaxesData`: exercise id → 1RM (kg). Decodes once per distinct backing
    /// blob (see `DecodeCache`) rather than on every read.
    public var oneRepMaxes: [UUID: Double] {
        get {
            oneRepMaxesCache.resolve(oneRepMaxesData, fallback: [:]) {
                try? JSONDecoder().decode([UUID: Double].self, from: $0)
            }
        }
        set {
            oneRepMaxesData = newValue.isEmpty ? nil : StoredJSON.encode(newValue, keeping: oneRepMaxesData)
        }
    }

    /// Typed view of `oneRMSourcesData`: exercise id → `OneRMSource`. A key absent from the
    /// decoded dictionary (rather than the whole blob being nil) still reads through the callers'
    /// `?? .entered` fallback — this accessor mirrors `oneRepMaxes`'s encode/decode shape exactly,
    /// including its per-blob memoization (see `DecodeCache`).
    public var oneRMSources: [UUID: OneRMSource] {
        get {
            oneRMSourcesCache.resolve(oneRMSourcesData, fallback: [:]) {
                try? JSONDecoder().decode([UUID: OneRMSource].self, from: $0)
            }
        }
        set {
            oneRMSourcesData = newValue.isEmpty ? nil : StoredJSON.encode(newValue, keeping: oneRMSourcesData)
        }
    }
}
