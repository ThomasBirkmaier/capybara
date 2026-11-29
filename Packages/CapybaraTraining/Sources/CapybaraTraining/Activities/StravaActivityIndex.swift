import Foundation

/// The `activities.csv` of Strava's data archive (issue #592): one row per activity with its id,
/// title, type, description and the path of its file in the archive (`activities/1234.fit.gz`).
/// The import takes the title, description and type from here, since the files themselves mostly
/// carry none.
///
/// The columns are found by their English or German header; the file column, whose name varies
/// most, also by its values. Strava has kept the first columns in the same order for years
/// (id, date, name, type, description), so those fall back to their position. Rows without a
/// file (activities entered by hand) are listed in `withoutFile`.
nonisolated public struct StravaActivityIndex: Equatable, Sendable {

    nonisolated public struct Entry: Equatable, Sendable {
        public var activityID: String
        public var name: String
        public var type: String
        public var description: String
        /// The file's path in the archive as the CSV gives it; empty without a file.
        public var fileName: String
    }

    public private(set) var entries: [Entry] = []
    private var byFile: [String: Int] = [:]

    /// The index of `csv`. A text without a header row gives an empty index.
    public init(csv: String) {
        let rows = Self.rows(csv)
        guard let header = rows.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) else { return }
        let body = rows.dropFirst().filter { !$0.allSatisfy(\.isEmpty) }
        func column(_ names: [String], fallback: Int?) -> Int? {
            header.firstIndex { names.contains($0) } ?? fallback.flatMap { $0 < header.count ? $0 : nil }
        }
        let id = column(["activity id", "aktivitäts-id", "aktivitäts id"], fallback: 0)
        let name = column(["activity name", "aktivitätsname", "name der aktivität"], fallback: 2)
        let type = column(["activity type", "aktivitätsart", "aktivitätstyp", "sportart"], fallback: 3)
        let description = column(
            ["activity description", "aktivitätsbeschreibung", "beschreibung der aktivität"], fallback: 4
        )
        let file = column(["filename", "dateiname"], fallback: nil)
            ?? Self.fileColumn(in: Array(body), width: header.count)

        func value(_ row: [String], _ index: Int?) -> String {
            guard let index, index < row.count else { return "" }
            return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for row in body {
            let entry = Entry(
                activityID: value(row, id), name: value(row, name), type: value(row, type),
                description: value(row, description), fileName: value(row, file)
            )
            if !entry.fileName.isEmpty { byFile[Self.key(entry.fileName)] = entries.count }
            entries.append(entry)
        }
    }

    /// The entry of the file named `fileName` — matched by its last path component, with or
    /// without `.gz`, so it works wherever the unpacked archive sits and after unpacking a file;
    /// nil for a file the CSV doesn't list.
    public func entry(forFile fileName: String) -> Entry? {
        byFile[Self.key(fileName)].map { entries[$0] }
    }

    /// The rows without a file.
    public var withoutFile: [Entry] { entries.filter { $0.fileName.isEmpty } }

    private static func key(_ path: String) -> String {
        var name = (path.split(separator: "/").last.map(String.init) ?? path).lowercased()
        if name.hasSuffix(".gz") { name.removeLast(3) }
        return name
    }

    /// The column whose values mostly look like archive paths.
    private static func fileColumn(in rows: [[String]], width: Int) -> Int? {
        let extensions = [".fit", ".fit.gz", ".gpx", ".gpx.gz", ".tcx", ".tcx.gz"]
        var best: (index: Int, hits: Int)?
        for index in 0..<width {
            let hits = rows.filter { row in
                index < row.count && extensions.contains { row[index].lowercased().hasSuffix($0) }
            }.count
            if hits > 0, hits > (best?.hits ?? 0) { best = (index: index, hits: hits) }
        }
        return best?.index
    }

    /// RFC 4180 rows: quoted fields may hold commas, line breaks and doubled quotes.
    static func rows(_ csv: String) -> [[String]] { // swiftlint:disable:this cyclomatic_complexity
        // One small state machine; split up, its state would have to travel along.
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var iterator = csv.unicodeScalars.makeIterator()
        var pending = iterator.next()
        if pending == "\u{FEFF}" { pending = iterator.next() }   // byte order mark
        while let scalar = pending {
            pending = iterator.next()
            if quoted {
                if scalar == "\"" {
                    if pending == "\"" {
                        field.unicodeScalars.append("\"")
                        pending = iterator.next()
                    } else {
                        quoted = false
                    }
                } else {
                    field.unicodeScalars.append(scalar)
                }
                continue
            }
            switch scalar {
            case "\"":
                quoted = true
            case ",":
                row.append(field)
                field = ""
            case "\r", "\n":
                if scalar == "\r", pending == "\n" { pending = iterator.next() }
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            default:
                field.unicodeScalars.append(scalar)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }
}
