import Foundation

/// How close two exercises are (issue #862): by the words of their names and by their muscle
/// profiles. Claude reads the library through the MCP server and plans new exercises next to it;
/// this is what tells it (and the import preview) that an exercise it is about to create may
/// already exist under another name.
///
/// Pure value maths: no `@Model` access.
nonisolated public enum ExerciseSimilarity {

    /// Two names that share at least this share of their words (Jaccard) look alike: "Lateral
    /// Raises" and "Dumbbell Lateral Raise" do, "Paused Squat" and "Squat" (one half) don't.
    public static let nameThreshold = 0.6
    /// Two muscle profiles at least this close (cosine of the share vectors) look alike — nearly
    /// the same split, so a name in another language is still caught; leg compounds that merely
    /// lean the same way (Leg Press, Split Squat ≈ 0.98) are not.
    public static let profileThreshold = 0.99
    /// At most this many library exercises are named as look-alikes.
    public static let maximumCandidates = 3

    /// Words that say nothing about the movement.
    static let fillerWords: Set<String> = ["a", "an", "and", "at", "for", "in", "of", "on", "the", "to", "with"]

    /// The words of `name`: case and accents folded, split at everything but letters and digits,
    /// filler words left out, an English plural undone ("Raises" = "Raise", "Ups" = "Up",
    /// "Presses" = "Press", "Crunches" = "Crunch", "Flies" = "Fly"; "Press" stays).
    public static func words(_ name: String) -> Set<String> {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        let parts = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return Set(parts.filter { !fillerWords.contains($0) }.map(singular))
    }

    private static func singular(_ word: String) -> String {
        guard word.count > 2, word.hasSuffix("s"), !word.hasSuffix("ss") else { return word }
        if word.count > 4, word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if ["sses", "ches", "shes", "xes"].contains(where: { word.hasSuffix($0) }) { return String(word.dropLast(2)) }
        return String(word.dropLast())
    }

    /// The share of words two names have in common (0…1, Jaccard); 0 when either has none.
    public static func nameOverlap(_ lhs: String, _ rhs: String) -> Double {
        let left = words(lhs)
        let right = words(rhs)
        let union = left.union(right)
        guard !left.isEmpty, !right.isEmpty, !union.isEmpty else { return 0 }
        return Double(left.intersection(right).count) / Double(union.count)
    }

    /// The cosine of two muscle-share vectors (0…1); nil when either has no positive share.
    public static func profileSimilarity(_ lhs: [String: Double], _ rhs: [String: Double]) -> Double? {
        let left = lhs.filter { $0.value > 0 }
        let right = rhs.filter { $0.value > 0 }
        guard !left.isEmpty, !right.isEmpty else { return nil }
        let dot = left.reduce(0.0) { sum, pair in sum + pair.value * (right[pair.key] ?? 0) }
        let leftLength = sqrt(left.values.reduce(0) { $0 + $1 * $1 })
        let rightLength = sqrt(right.values.reduce(0) { $0 + $1 * $1 })
        return dot / (leftLength * rightLength)
    }

    /// True when `lhs` and `rhs` are kinds an athlete could mistake for one another: two lifting
    /// kinds (main lift, variation, accessory), or the same movement kind.
    public static func kindsComparable(_ lhs: ExerciseKind, _ rhs: ExerciseKind) -> Bool {
        lhs == rhs || (Strain.bearsStrain(lhs) && Strain.bearsStrain(rhs))
    }

    /// The library exercises a new exercise looks like, closest first, at most
    /// `maximumCandidates`: a comparable kind, and a name sharing at least `nameThreshold` of its
    /// words or a muscle profile at least `profileThreshold` close. Closest = more name overlap,
    /// then the closer profile, then the name. A new variation's own base lift (`baseLiftId`) is
    /// never a look-alike, and its sibling variations of the same base only by name: they inherit
    /// the base's muscle split, so an equal profile says nothing there.
    public static func lookAlikes(
        name: String, kind: ExerciseKind, muscleShares: [String: Double],
        in library: [InterchangePlanLibrary.ExerciseInfo], baseLiftId: UUID? = nil
    ) -> [InterchangePlanLibrary.ExerciseInfo] {
        let scored = library.compactMap { info -> Scored? in
            guard info.id != baseLiftId, kindsComparable(kind, info.kind) else { return nil }
            let names = nameOverlap(name, info.name)
            let sibling = baseLiftId != nil && info.kind == .variation && info.oneRepMaxBaseExerciseId == baseLiftId
            let profile = sibling ? 0 : profileSimilarity(muscleShares, info.muscleShares) ?? 0
            guard names >= nameThreshold || profile >= profileThreshold else { return nil }
            return Scored(info: info, names: names, profile: profile)
        }
        return scored
            .sorted { lhs, rhs in
                if lhs.names != rhs.names { return lhs.names > rhs.names }
                if lhs.profile != rhs.profile { return lhs.profile > rhs.profile }
                return lhs.info.name.localizedCaseInsensitiveCompare(rhs.info.name) == .orderedAscending
            }
            .prefix(maximumCandidates)
            .map(\.info)
    }

    /// One library exercise with its name overlap and profile similarity.
    private struct Scored {
        let info: InterchangePlanLibrary.ExerciseInfo
        let names: Double
        let profile: Double
    }
}
