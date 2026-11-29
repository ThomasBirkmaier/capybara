import Foundation

/// The short code the blank weekly sheet prints in its header (issue #589), e.g.
/// `7F3C-B10C0A-W2`: the first four hex digits of the athlete's profile id, the first six of the
/// block id and the week's 1-based number in the block. Claude reads it off a scanned sheet and
/// finds the athlete (the `profile.id` of a context file), the block and the week (its cycle) by
/// it; a training log (`InterchangeTrainingLog.sheetCode`) carries it back, and the validator
/// refuses a log whose code doesn't match the block and week it names.
///
/// Uppercase hex and digits only, so a smudged scan can't turn it into another valid-looking word.
nonisolated public struct InterchangeSheetCode: Equatable, Sendable {
    public static let athleteDigits = 4
    public static let blockDigits = 6

    public var athletePrefix: String
    public var blockPrefix: String
    public var weekNumber: Int

    public init(profileID: UUID, blockID: UUID, weekNumber: Int) {
        athletePrefix = Self.prefix(of: profileID, count: Self.athleteDigits)
        blockPrefix = Self.prefix(of: blockID, count: Self.blockDigits)
        self.weekNumber = weekNumber
    }

    /// `7F3C-B10C0A-W2`.
    public var text: String { "\(athletePrefix)-\(blockPrefix)-W\(weekNumber)" }

    /// The word the sheet prints before the code.
    public static let label = "Capybara"

    /// Reads a code as printed, tolerant of case, spaces, a different separator (`·`, `.`, `/`,
    /// `_`) and the leading "Capybara" — nil when it doesn't have the three parts.
    public static func parse(_ raw: String) -> InterchangeSheetCode? {
        let separators = CharacterSet(charactersIn: "-·./_ ")
        var parts = raw.uppercased().components(separatedBy: separators).filter { !$0.isEmpty }
        if parts.first == label.uppercased() { parts.removeFirst() }
        guard parts.count == 3,
              parts[0].count == athleteDigits, parts[0].allSatisfy(\.isHexDigit),
              parts[1].count == blockDigits, parts[1].allSatisfy(\.isHexDigit),
              parts[2].hasPrefix("W"), let week = Int(parts[2].dropFirst()), week > 0
        else { return nil }
        return InterchangeSheetCode(athletePrefix: parts[0], blockPrefix: parts[1], weekNumber: week)
    }

    /// Whether the code names this athlete, block and week.
    public func matches(profileID: UUID?, blockID: UUID, weekNumber: Int) -> Bool {
        let athleteMatches = profileID.map { Self.prefix(of: $0, count: Self.athleteDigits) == athletePrefix } ?? true
        return athleteMatches
            && Self.prefix(of: blockID, count: Self.blockDigits) == blockPrefix
            && self.weekNumber == weekNumber
    }

    private init(athletePrefix: String, blockPrefix: String, weekNumber: Int) {
        self.athletePrefix = athletePrefix
        self.blockPrefix = blockPrefix
        self.weekNumber = weekNumber
    }

    private static func prefix(of id: UUID, count: Int) -> String {
        String(id.uuidString.uppercased().prefix(count))
    }
}
