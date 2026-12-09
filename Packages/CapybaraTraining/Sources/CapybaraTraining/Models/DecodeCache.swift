import Foundation

/// A tiny per-instance memoization box for a value JSON-decoded from a `Data?` blob, keyed on the
/// backing `Data?` itself rather than invalidated only from a setter.
///
/// A `@Model`'s typed accessor stores one of these in a `@Transient` property (issue #320:
/// `StrengthSnapshot.oneRepMaxes`/`.oneRMSources`, `TrainingBlock.plannedOneRepMaxes`,
/// `PlannedExercise.setPlanOverrides` previously ran a fresh `JSONDecoder().decode` on *every*
/// read). The getter compares `key` against the current backing `Data?`: on a match it returns
/// the cached `value` — an `Optional<Data>` equality check is a memcmp, orders of magnitude
/// cheaper than allocating a `JSONDecoder` and decoding — on a miss it decodes once and stores
/// both.
///
/// Keying on the blob itself, rather than resetting only from the property's typed setter, keeps
/// the cache correct no matter *how* the backing storage changed underneath it: the typed setter,
/// a fresh SwiftData fetch materializing the model, an undo, or a store merge all simply leave a
/// different `Data?` behind for the next read to notice.
///
/// This is deliberately a reference type (`final class`) held by value in the model's
/// `@Transient var`: SwiftData only instruments a model's own *stored* properties for observation,
/// so mutating the box's stored properties from inside a getter never calls into the model's
/// `withMutation` machinery — reading the `@Transient` property is a tracked, harmless read, but
/// there is no write to the model itself, so there is no read → mutate → invalidate → re-render
/// loop.
nonisolated final class DecodeCache<Value> {
    var key: Data?
    var value: Value?

    /// Incremented every time `value` is actually recomputed (a genuine `JSONDecoder` call, i.e.
    /// a cache miss on non-nil backing data). Pure instrumentation for the issue #320 regression
    /// tests, which assert the decode count stops scaling with the number of reads — no
    /// production code path reads this.
    var decodeCount = 0

    init() {}

    /// Collapses the memoize-getter sequence every typed accessor above repeats (issue #344):
    /// compare `key` against the current `data`, and on a miss decode once and cache both — a hit
    /// returns the memo untouched with `decode` never called. `fallback` covers two distinct
    /// misses identically: a `nil` blob (never decoded — `decode` isn't invoked, `decodeCount`
    /// isn't touched) and a blob whose `decode` returns `nil` (a genuine, counted decode attempt
    /// that failed); either way `value` is left `nil` and this returns `fallback` on every read
    /// until a different blob arrives. Behaviour-neutral versus the four hand-written copies it
    /// replaces — `DecodeCacheTests` pins it unmodified.
    func resolve(_ data: Data?, fallback: Value, decode: (Data) -> Value?) -> Value {
        if key != data {
            key = data
            value = data.flatMap { blob -> Value? in
                decodeCount += 1
                return decode(blob)
            }
        }
        return value ?? fallback
    }
}
