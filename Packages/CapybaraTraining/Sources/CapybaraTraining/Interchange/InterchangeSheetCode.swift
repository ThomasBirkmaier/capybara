import CryptoKit
import Foundation

/// The short code the blank weekly sheet prints in its header (issue #589), e.g.
/// `7F3C-B10C0A-W2`: the first four hex digits of the athlete's profile id, the first six of the
/// block id and the week's 1-based number in the block. Claude reads it off a scanned sheet and
/// finds the athlete (the `profile.id` of a context file), the block and the week (its cycle) by
/// it; a training log (`InterchangeTrainingLog.sheetCode`) carries it back, and the validator
/// refuses a log whose code doesn't match the block and week it names.
///
/// Since #919 a fourth part, two hex digits, checks the week and its strength days in order
/// (`7F3C-B10C0A-W2-A7`): a revision that removes a week before it, or adds or moves a strength
/// day in it, changes what "W2" and "Day n" mean, and a sheet printed before then no longer
/// matches. Codes printed without it still read.
///
/// Uppercase hex and digits only, so a smudged scan can't turn it into another valid-looking word.
nonisolated public struct InterchangeSheetCode: Equatable, Sendable {
    public static let athleteDigits = 4
    public static let blockDigits = 6
    public static let checkDigits = 2

    public var athletePrefix: String
    public var blockPrefix: String
    public var weekNumber: Int
    /// The week's check (`check(weekID:strengthDayIDs:)`); nil on a code printed before #919.
    public var check: String?

    public init(profileID: UUID, blockID: UUID, weekNumber: Int, weekID: UUID? = nil, strengthDayIDs: [UUID] = []) {
        athletePrefix = Self.prefix(of: profileID, count: Self.athleteDigits)
        blockPrefix = Self.prefix(of: blockID, count: Self.blockDigits)
        self.weekNumber = weekNumber
        check = weekID.map { Self.check(weekID: $0, strengthDayIDs: strengthDayIDs) }
    }

    /// `7F3C-B10C0A-W2-A7` (without the check: `7F3C-B10C0A-W2`).
    public var text: String {
        "\(athletePrefix)-\(blockPrefix)-W\(weekNumber)" + (check.map { "-\($0)" } ?? "")
    }

    /// Issue #919: two hex digits of SHA-256 over the week's id and its strength days' ids, in the
    /// order the sheet numbers them "Day 1", "Day 2", ….
    public static func check(weekID: UUID, strengthDayIDs: [UUID]) -> String {
        let text = ([weekID] + strengthDayIDs).map(\.uuidString).joined(separator: "|")
        return SHA256.hash(data: Data(text.utf8)).prefix(checkDigits / 2)
            .map { String(format: "%02X", $0) }.joined()
    }

    /// Whether the week and its strength days are still the ones the sheet was printed for; true
    /// for a code without a check.
    public func matchesDays(weekID: UUID, strengthDayIDs: [UUID]) -> Bool {
        check.map { $0 == Self.check(weekID: weekID, strengthDayIDs: strengthDayIDs) } ?? true
    }

    /// The word the sheet prints before the code.
    public static let label = "Capybara"

    /// Reads a code as printed, tolerant of case, spaces, a different separator (`·`, `.`, `/`,
    /// `_`) and the leading "Capybara" — nil when it doesn't have the three parts (or four, with
    /// the check).
    public static func parse(_ raw: String) -> InterchangeSheetCode? {
        let separators = CharacterSet(charactersIn: "-·./_ ")
        var parts = raw.uppercased().components(separatedBy: separators).filter { !$0.isEmpty }
        if parts.first == label.uppercased() { parts.removeFirst() }
        guard parts.count == 3 || parts.count == 4,
              parts[0].count == athleteDigits, parts[0].allSatisfy(\.isHexDigit),
              parts[1].count == blockDigits, parts[1].allSatisfy(\.isHexDigit),
              parts[2].hasPrefix("W"), let week = Int(parts[2].dropFirst()), week > 0
        else { return nil }
        let check = parts.count == 4 ? parts[3] : nil
        if let check, check.count != checkDigits || !check.allSatisfy(\.isHexDigit) { return nil }
        return InterchangeSheetCode(athletePrefix: parts[0], blockPrefix: parts[1], weekNumber: week, check: check)
    }

    /// Whether the code names this athlete, block and week.
    public func matches(profileID: UUID?, blockID: UUID, weekNumber: Int) -> Bool {
        let athleteMatches = profileID.map { Self.prefix(of: $0, count: Self.athleteDigits) == athletePrefix } ?? true
        return athleteMatches
            && Self.prefix(of: blockID, count: Self.blockDigits) == blockPrefix
            && self.weekNumber == weekNumber
    }

    private init(athletePrefix: String, blockPrefix: String, weekNumber: Int, check: String?) {
        self.athletePrefix = athletePrefix
        self.blockPrefix = blockPrefix
        self.weekNumber = weekNumber
        self.check = check
    }

    private static func prefix(of id: UUID, count: Int) -> String {
        String(id.uuidString.uppercased().prefix(count))
    }
}
