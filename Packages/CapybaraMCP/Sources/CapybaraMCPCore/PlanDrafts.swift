import CryptoKit
import Foundation

/// Issue #649: the plans `validate_plan` and `patch_plan` checked, by a short id, so a plan crosses
/// the conversation once. Claude fixes a finding with `patch_plan` (a few JSON-Pointer changes)
/// and saves with `save_plan` by the id, instead of sending the whole plan again each time — a
/// block plan of 30–40 KB in every round was the largest repeated cost of a planning conversation.
///
/// Kept in memory only, so the server still writes nothing but saved plans: after a restart Claude
/// validates the plan once more. The id is derived from the plan's bytes (and a loaded block's
/// baseline, #1140), so the same plan always gets the same id.
public final class PlanDrafts {
    /// Issue #1140: a draft is the working plan Claude patches and, for a revision `load_block`
    /// loaded, every day as it was loaded (`baseline`, by `dayId`), so checking and saving send
    /// only the days that differ (`effectivePlan`).
    public struct Draft {
        public var plan: Data
        public var baseline: [String: JSONValue]?

        public init(plan: Data, baseline: [String: JSONValue]? = nil) {
            self.plan = plan
            self.baseline = baseline
        }
    }

    private var drafts: [String: Draft] = [:]

    public init() {}

    /// Stores `plan` (with its `baseline`) and returns its id, e.g. `draft-3f9a0c1b2d`, from the
    /// bytes of both.
    public func store(_ plan: Data, baseline: [String: JSONValue]? = nil) -> String {
        var bytes = plan
        if let baseline { bytes.append(JSONValue.object(baseline).encoded()) }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let id = "draft-" + digest.prefix(10)
        drafts[id] = Draft(plan: plan, baseline: baseline)
        return id
    }

    /// The draft stored under `id`.
    public func draft(_ id: String) throws(ExchangeError) -> Draft {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        if let draft = drafts[trimmed] { return draft }
        throw ExchangeError("""
            Unknown draft "\(trimmed)" (the server may have restarted). Pass the whole plan to validate_plan \
            once more (or load the block again with load_block); it returns a new draft id.
            """)
    }

    /// The working plan stored under `id`.
    public func plan(_ id: String) throws(ExchangeError) -> Data {
        try draft(id).plan
    }

    /// What `validate_plan` checks and `save_plan` saves of `draft`: the plan itself, or for a
    /// revision with a baseline only the days that differ from it. An unchanged day leaves; a
    /// changed one keeps `dayId`, `checksum` and the fields that changed (`exercises` and `cycling`
    /// whole, as the format replaces them whole), and a `note` or `startTime` the baseline had and
    /// the draft dropped or set to null becomes `""` (deleted). A day with `remove` true keeps only `dayId`,
    /// `checksum` and `remove`; a new day (without `dayId`) goes as it is.
    public static func effectivePlan(_ draft: Draft) -> Data {
        guard let baseline = draft.baseline, let plan = try? JSONValue.decode(draft.plan),
              case .object(var members) = plan, case .array(let days)? = members["days"] else { return draft.plan }
        members["days"] = .array(days.compactMap { effectiveDay($0, baseline: baseline) })
        return JSONValue.object(members).encoded()
    }

    private static func effectiveDay(_ day: JSONValue, baseline: [String: JSONValue]) -> JSONValue? {
        guard case .object(let fields) = day, let id = fields["dayId"]?.stringValue,
              case .object(let base)? = baseline[id] ?? baseline[id.uppercased()] else { return day }
        if fields["remove"]?.boolValue == true {
            return .compact(["dayId": .string(id), "checksum": fields["checksum"] ?? .null, "remove": true])
        }
        guard fields != base else { return nil }
        var changed: [String: JSONValue] = ["dayId": .string(id)]
        if let checksum = fields["checksum"] { changed["checksum"] = checksum }
        for (key, value) in fields where key != "dayId" && key != "checksum" && value != base[key] {
            changed[key] = value
        }
        // Dropped or set to null: the revision reads a null as "stays", so it goes as "" (deleted).
        for key in ["note", "startTime"] where base[key] != nil && (fields[key] ?? .null).isNull {
            changed[key] = ""
        }
        return .object(changed)
    }
}

// MARK: - Patching

extension JSONValue {
    /// One change of `patch_plan`: `op` `set` (replace a value or add an object member; `-` as the
    /// last token appends to an array), `insert` (into an array before the index) or `remove`.
    public enum PatchOperation: String, Sendable {
        case set, insert, remove
    }

    /// The value with one change at the JSON Pointer `pointer` (RFC 6901, e.g.
    /// `/weeks/2/days/0/exercises/1/sets/3/rpe`).
    public func patched(
        _ pointer: String, operation: PatchOperation, value: JSONValue?
    ) throws(ExchangeError) -> JSONValue {
        guard pointer.isEmpty || pointer.hasPrefix("/") else {
            throw ExchangeError("Path \"\(pointer)\" must be a JSON Pointer starting with \"/\", e.g. /weeks/0/name.")
        }
        if operation != .remove, value == nil {
            throw ExchangeError("The change at \(pointer) needs a \"value\" (or \"op\": \"remove\").")
        }
        let tokens = pointer.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map { token in
            token.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
        }
        return try changing(tokens[...], operation: operation, value: value, pointer: pointer)
    }

    private func changing(
        _ tokens: ArraySlice<String>, operation: PatchOperation, value: JSONValue?, pointer: String
    ) throws(ExchangeError) -> JSONValue {
        guard !tokens.isEmpty else {
            guard operation == .set, let value else {
                throw ExchangeError("Can't \(operation.rawValue) the whole plan.")
            }
            return value
        }
        switch self {
        case .object(let members):
            return try Self.changing(members, at: tokens, operation: operation, value: value, pointer: pointer)
        case .array(let items):
            return try Self.changing(items, at: tokens, operation: operation, value: value, pointer: pointer)
        default:
            throw ExchangeError("\(pointer) goes into a value that holds no members.")
        }
    }

    /// `tokens` is never empty here: its first token names the member, the rest go deeper.
    private static func changing(
        _ members: [String: JSONValue], at tokens: ArraySlice<String>,
        operation: PatchOperation, value: JSONValue?, pointer: String
    ) throws(ExchangeError) -> JSONValue {
        var members = members
        let token = tokens[tokens.startIndex], rest = tokens.dropFirst()
        if rest.isEmpty {
            guard operation != .insert else {
                throw ExchangeError("\"insert\" needs an array at \(pointer); use \"set\" for an object member.")
            }
            if operation == .remove {
                guard members[token] != nil else { throw ExchangeError("Nothing to remove at \(pointer).") }
                members[token] = nil
            } else {
                members[token] = value
            }
            return .object(members)
        }
        guard let child = members[token] else { throw ExchangeError("The plan has no \(pointer).") }
        members[token] = try child.changing(rest, operation: operation, value: value, pointer: pointer)
        return .object(members)
    }

    private static func changing(
        _ items: [JSONValue], at tokens: ArraySlice<String>,
        operation: PatchOperation, value: JSONValue?, pointer: String
    ) throws(ExchangeError) -> JSONValue {
        var items = items
        let token = tokens[tokens.startIndex], rest = tokens.dropFirst()
        if rest.isEmpty, token == "-", operation == .set, let value {
            items.append(value)
            return .array(items)
        }
        let index = try arrayIndex(token, pointer: pointer)
        if rest.isEmpty, operation == .insert, let value {
            guard index <= items.count else { throw ExchangeError("\(pointer): index past the end.") }
            items.insert(value, at: index)
            return .array(items)
        }
        guard items.indices.contains(index) else {
            throw ExchangeError("\(pointer): index \(index) is out of range (\(items.count) items).")
        }
        if rest.isEmpty {
            if operation == .remove { items.remove(at: index) } else if let value { items[index] = value }
            return .array(items)
        }
        items[index] = try items[index].changing(rest, operation: operation, value: value, pointer: pointer)
        return .array(items)
    }

    /// RFC 6901: "0" or digits without a leading zero; "+1" or "01" are no index.
    private static func arrayIndex(_ token: String, pointer: String) throws(ExchangeError) -> Int {
        let isIndex = token == "0" || (token.first != "0" && !token.isEmpty && token.allSatisfy(\.isASCII)
            && token.allSatisfy(\.isNumber))
        guard isIndex, let index = Int(token) else {
            throw ExchangeError("\(pointer): \"\(token)\" is no array index.")
        }
        return index
    }
}
