import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining

/// Issue #895 (review D2): an update must open every store and backup already out there. Whether
/// it can rested on rules kept by hand; this holds the schema and the backup file to what every
/// released version stored (`Fixtures/stored-data-snapshot.txt`), so a rename, a removed property or
/// a changed type fails here instead of on the athletes' phones.
@Suite("Stored data snapshot")
struct StoredDataSnapshotTests {

    @Test("The stored data only grows: nothing removed, renamed or retyped, additions open old stores")
    func sr_6851ece1_ak_fnws_storedDataOnlyGrows() throws {
        let snapshot = try StoredDataSnapshot.load()
        let current = StoredDataSnapshot.currentLines()

        for line in snapshot.lines.subtracting(current).sorted() {
            Issue.record("No longer stored like this (removed, renamed or retyped): \(line)")
        }
        let added = current.subtracting(snapshot.lines)
        if !added.isEmpty {
            let next = snapshot.latest + 1
            Issue.record("""
                Not in the snapshot yet. Add these lines under "## Version \(next)" in \
                Fixtures/stored-data-snapshot.txt and raise TrainingBackup.currentSchemaVersion to \(next):
                \(added.sorted().joined(separator: "\n"))
                """)
        }
        #expect(snapshot.versions == Array(1...max(1, snapshot.latest)), "Versions count up from 1.")
        #expect(snapshot.latest == TrainingBackup.currentSchemaVersion)

        // Everything stored after the first version has to open stores that lack it: SwiftData
        // fills the new column from the declared default, or leaves it empty when optional.
        let later = snapshot.linesAfterFirst.union(added)
        for entity in PersistenceController.schema.entities {
            for attribute in entity.attributes where later.contains(StoredDataSnapshot.line(entity.name, attribute)) {
                #expect(
                    attribute.isOptional || attribute.defaultValue != nil,
                    "\(entity.name).\(attribute.name) needs a default value or must be optional."
                )
            }
        }
    }
}

/// The parsed snapshot file and the same lines made from the running code.
struct StoredDataSnapshot {
    /// Every line of every version, with renames applied.
    var lines: Set<String> = []
    /// The lines of the versions after the first.
    var linesAfterFirst: Set<String> = []
    /// The version numbers in file order.
    var versions: [Int] = []

    var latest: Int { versions.last ?? 0 }

    static let fileURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/stored-data-snapshot.txt")

    static func load() throws -> StoredDataSnapshot {
        var snapshot = StoredDataSnapshot()
        let versionPrefix = "## Version "
        let renamePrefix = "renamed: "
        for raw in try String(contentsOf: fileURL, encoding: .utf8).split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix(versionPrefix) {
                let number = line.dropFirst(versionPrefix.count).prefix { $0.isNumber }
                snapshot.versions.append(Int(number) ?? -1)
            } else if line.isEmpty || line.hasPrefix("#") {
                continue
            } else if line.hasPrefix(renamePrefix) {
                let names = line.dropFirst(renamePrefix.count).components(separatedBy: " -> ")
                guard names.count == 2 else {
                    Issue.record("Unreadable rename: \(line)")
                    continue
                }
                snapshot.rename(names[0], to: names[1])
            } else {
                snapshot.lines.insert(line)
                if snapshot.versions.count > 1 { snapshot.linesAfterFirst.insert(line) }
            }
        }
        return snapshot
    }

    /// `Entity.old` was renamed to `Entity.new` with `@Attribute(originalName:)`.
    private mutating func rename(_ old: String, to new: String) {
        func renamed(_ set: Set<String>) -> Set<String> {
            Set(set.map { (line: String) -> String in
                for separator in [":", " ->"] where line.hasPrefix(old + separator) {
                    return new + line.dropFirst(old.count)
                }
                return line
            })
        }
        lines = renamed(lines)
        linesAfterFirst = renamed(linesAfterFirst)
    }

    /// The snapshot lines of the schema and the backup file as the code stands.
    static func currentLines() -> Set<String> {
        var result = Set<String>()
        for entity in PersistenceController.schema.entities {
            for attribute in entity.attributes { result.insert(line(entity.name, attribute)) }
            for relationship in entity.relationships { result.insert(line(entity.name, relationship)) }
        }
        let backup = TrainingBackup(
            createdAt: Date(timeIntervalSinceReferenceDate: 0), appVersion: "",
            profiles: [], categories: [], exercises: [], strengthSnapshots: [], blocks: [], cycles: [],
            days: [], plannedExercises: [], loggedSets: []
        )
        for label in Mirror(reflecting: backup).children.compactMap(\.label) {
            result.insert("Backup.\(label)")
        }
        for label in Mirror(reflecting: TrainingBackup.Settings()).children.compactMap(\.label) {
            result.insert("Backup.settings.\(label)")
        }
        return result
    }

    static func line(_ entity: String, _ attribute: Schema.Attribute) -> String {
        var type = String(describing: attribute.valueType)
        let optionalPrefix = "Optional<"
        if type.hasPrefix(optionalPrefix), type.hasSuffix(">") {
            type = String(type.dropFirst(optionalPrefix.count).dropLast())
        }
        return "\(entity).\(attribute.name): \(type)\(attribute.isOptional ? "?" : "")"
    }

    static func line(_ entity: String, _ relationship: Schema.Relationship) -> String {
        let kind = relationship.isToOneRelationship ? "to-one" : "to-many"
        return "\(entity).\(relationship.name) -> \(relationship.destination) (\(kind))"
    }
}
