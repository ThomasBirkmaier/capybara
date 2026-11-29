import Foundation

extension UUID {
    /// Creates a stable, deterministic UUID for a built-in catalog exercise (`ExerciseCatalog`).
    /// Keyed per profile (so multi-profile stores never collide) and by the exercise's stable
    /// slug — the seeder derives a variation's base id straight from the base slug, and re-seeds
    /// stay idempotent by id as well as by catalogKey.
    nonisolated static func builtInExerciseId(profileId: UUID, slug: String) -> UUID {
        deterministicUUID(from: "builtin-exercise/\(profileId.uuidString)/\(slug)")
    }

    /// Creates a stable, deterministic UUID for a built-in catalog *group* — the
    /// `ExerciseCategory` a default exercise is filed under (category or sub-category). Distinct
    /// prefix from the exercise id so a group and an exercise sharing a slug ("squat") never
    /// collide; keyed per profile so the seeder finds/re-creates the same category tree
    /// idempotently.
    nonisolated static func builtInExerciseClusterId(profileId: UUID, slug: String) -> UUID {
        deterministicUUID(from: "builtin-exercise-group/\(profileId.uuidString)/\(slug)")
    }

    /// Creates a stable, deterministic UUID from an arbitrary string key using a dual FNV-1a
    /// hash so the same inputs always produce the same UUID across app launches.
    private nonisolated static func deterministicUUID(from combined: String) -> UUID {
        var hash1: UInt64 = 0xcbf29ce484222325
        var hash2: UInt64 = 0x84222325cbf29ce4
        for byte in combined.utf8 {
            hash1 ^= UInt64(byte)
            hash1 = hash1 &* 0x100000001b3
            hash2 ^= UInt64(byte &+ 37)
            hash2 = hash2 &* 0x100000001b3
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        withUnsafeBytes(of: hash1.bigEndian) { ptr in bytes.replaceSubrange(0..<8, with: ptr) }
        withUnsafeBytes(of: hash2.bigEndian) { ptr in bytes.replaceSubrange(8..<16, with: ptr) }
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3],
                           bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
