import Foundation

/// Whose data an exchange file holds and whose plan a `.capyplan` is (issue #579). The athlete's
/// own files stay in the exchange folder itself; each coached athlete gets a subfolder
/// `Athletes/<name>/` with the same layout (`InterchangeFolderLayout`; `athletes/` before #625).
/// A plan names its athlete by `athleteId` (the
/// `profile.id` of that athlete's context file), and the app and the MCP server check it against
/// the folder it was found in, so a plan never lands with the wrong person.
nonisolated public struct InterchangeAthlete: Equatable, Hashable, Sendable {
    /// The subfolder of the exchange folder that holds one folder per coached athlete.
    public static let foldersDirectory = "Athletes"

    public var id: UUID
    public var name: String
    public var isCoached: Bool

    public init(id: UUID, name: String, isCoached: Bool) {
        self.id = id
        self.name = name
        self.isCoached = isCoached
    }

    /// The plan rule: a coached athlete's plan must carry their id; the athlete's own plan may
    /// leave it out (plans from before #579) but must not name anyone else. nil when the plan fits.
    public func issue(forPlanAthleteID planAthleteID: UUID?) -> InterchangePlanIssue? {
        guard let planAthleteID else {
            guard isCoached else { return nil }
            return .error(
                .athleteMissing, path: "athleteId",
                "This plan is for \(name): set \"athleteId\" to \(id.uuidString), "
                    + "the profile id in \(name)'s context file."
            )
        }
        guard planAthleteID != id else { return nil }
        return .error(
            .wrongAthlete, path: "athleteId",
            "This plan names another athlete (\(planAthleteID.uuidString)) but was given for \(name) "
                + "(\(id.uuidString)). Save it for the athlete it was planned for."
        )
    }

    /// The `athleteId` of a plan or week plan, read without validating anything else; nil when the
    /// data has none or isn't JSON. Picks whose data a pasted or opened plan is checked against.
    public static func peekAthleteID(in data: Data) -> UUID? {
        struct Header: Decodable { var athleteId: String? }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { return nil }
        return header.athleteId.flatMap(UUID.init(uuidString:))
    }

    // MARK: - Folders

    /// A coached athlete's folder name: their name without characters a file system or iCloud
    /// rejects, "Athlete" when nothing is left.
    public static func sanitizedFolderName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let cleaned = name.unicodeScalars.map { forbidden.contains($0) ? "-" : String($0) }.joined()
        var trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix(".") { trimmed.removeFirst() }
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Athlete" : String(trimmed.prefix(60))
    }

    /// The folder (relative to `foldersDirectory`) of every coached athlete in `athletes`, unique:
    /// two athletes whose names give the same folder both get the start of their id appended.
    /// Compared case-insensitively, as on the Mac and in iCloud Drive.
    public static func folderNames(for athletes: [InterchangeAthlete]) -> [UUID: String] {
        let coached = athletes.filter(\.isCoached)
        let base = Dictionary(
            coached.map { ($0.id, sanitizedFolderName($0.name)) }, uniquingKeysWith: { first, _ in first }
        )
        let counts = Dictionary(grouping: base.values, by: { $0.lowercased() }).mapValues(\.count)
        return base.reduce(into: [:]) { result, entry in
            let shared = (counts[entry.value.lowercased()] ?? 0) > 1
            result[entry.key] = shared ? "\(entry.value) \(entry.key.uuidString.prefix(4))" : entry.value
        }
    }

    /// A folder an earlier export left whose athlete is no longer in the app.
    nonisolated public struct LeftFolder: Equatable, Sendable {
        public var folder: String
        /// Whether the coach notebook goes with the export files: only when the athlete was
        /// deleted. One missing because a backup from before them was restored may come back
        /// (issue #1114), and no backup holds the notebook.
        public var removesNotebook: Bool
    }

    /// The folders among `previous` (by profile id) that belong to none of the `current` athletes,
    /// by name. `deleted` are the athletes the user deleted since the last export.
    public static func leftFolders(
        previous: [UUID: String], current: [UUID: String], deleted: Set<UUID>
    ) -> [LeftFolder] {
        let inUse = Set(current.values.map { $0.lowercased() })
        return previous
            .filter { current[$0.key] == nil && !inUse.contains($0.value.lowercased()) }
            .map { LeftFolder(folder: $0.value, removesNotebook: deleted.contains($0.key)) }
            .sorted { $0.folder < $1.folder }
    }

    /// `Athletes/<folder>` for a coached athlete's folder name.
    public static func relativePath(ofFolder folder: String) -> String {
        "\(foldersDirectory)/\(folder)"
    }
}

extension InterchangeAthlete {
    @MainActor
    public init(_ profile: AthleteProfile) {
        self.init(id: profile.id, name: profile.name, isCoached: profile.isCoachedAthlete)
    }
}
