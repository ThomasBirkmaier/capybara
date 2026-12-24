import CapybaraTraining
import Foundation

/// Issue #579: the athletes in the exchange folder — the own profile in the folder itself and
/// each coached athlete in `Athletes/<folder>/` — and which of them a tool call is about.
public struct ExchangeAthletes {
    public let root: ExchangeFolder

    public init(root: ExchangeFolder) {
        self.root = root
    }

    /// One athlete with readable export files.
    struct Entry {
        var folder: ExchangeFolder
        /// `Athletes/<folder>`; nil for the own profile.
        var relativePath: String?
        var context: InterchangeCompactExport.Context
    }

    /// The own profile first, then every coached athlete whose context file reads.
    func entries() throws(ExchangeError) -> [Entry] {
        var entries = [Entry(folder: root, relativePath: nil, context: try root.loadContext())]
        for name in root.athleteFolderNames() {
            let folder = root.athleteFolder(named: name)
            guard let context = try? folder.loadContext() else { continue }
            entries.append(Entry(
                folder: folder, relativePath: InterchangeAthlete.relativePath(ofFolder: name), context: context
            ))
        }
        return entries
    }

    /// `list_athletes`.
    public func list() throws(ExchangeError) -> JSONValue {
        let athletes: [JSONValue] = try entries().map { entry in
            .compact([
                "name": .string(entry.context.profile.name),
                "id": .string(entry.context.profile.id.uuidString),
                "coached": .bool(entry.relativePath != nil),
                "folder": .string(entry.relativePath ?? "."),
                "contextExportedAt": .string(ExchangeDates.timestamp(entry.context.exportedAt))
            ])
        }
        return .object([
            "athletes": .array(athletes),
            "hint": """
                Pass "athlete" (name or id) to every other tool to work with a coached athlete. A plan for a \
                coached athlete must carry "athleteId" = their id; save_plan puts it into their folder.
                """
        ])
    }

    /// The folder of the athlete named by `value` (id, name, folder name or a unique part of the
    /// name). Without one, the athlete the plan's `athleteId` names, else the own profile — an id
    /// nobody has stays with the own profile, whose validator then reports it.
    public func resolve(_ value: String?, planAthleteID: UUID? = nil) throws(ExchangeError) -> ExchangeFolder {
        let query = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !query.isEmpty else {
            guard let planAthleteID else { return root }
            return try entries().first { $0.context.profile.id == planAthleteID }?.folder ?? root
        }
        let all = try entries()
        let lowered = query.lowercased()
        if let byID = all.first(where: { $0.context.profile.id.uuidString.lowercased() == lowered }) {
            return byID.folder
        }
        let exact = all.filter { entry in
            entry.context.profile.name.lowercased() == lowered
                || entry.relativePath.map { ($0 as NSString).lastPathComponent.lowercased() == lowered } == true
        }
        // Review finding 38: two athletes of the same name are never taken one for the other.
        if exact.count > 1 {
            let listed = exact.map { "\($0.context.profile.name) (\($0.context.profile.id.uuidString))" }
            throw ExchangeError(
                "\"\(query)\" fits several athletes: \(listed.joined(separator: ", ")). Pass the id."
            )
        }
        if let match = exact.first { return match.folder }
        let partial = all.filter { $0.context.profile.name.lowercased().contains(lowered) }
        if partial.count == 1, let match = partial.first { return match.folder }
        let names = all.map { entry in
            entry.relativePath == nil ? "\(entry.context.profile.name) (own profile)" : entry.context.profile.name
        }
        throw ExchangeError(
            partial.isEmpty
                ? "No athlete \"\(query)\". Athletes: \(names.joined(separator: ", "))."
                : "\"\(query)\" fits several athletes: "
                    + partial.map { "\($0.context.profile.name) (\($0.context.profile.id.uuidString))" }
                        .joined(separator: ", ") + ". Pass the id."
        )
    }
}
