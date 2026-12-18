import Foundation

/// Splits a formatted value ("135.3 kg", "1 h 05 min", "+3 %") into the runs it is drawn with
/// (issue #955): the numbers loud, the unit words between and after them small and quiet. A token
/// (text between spaces) that starts with a digit, after any sign, or the "—" placeholder, is part
/// of the value; any other token is a unit. The space in front of a token travels with it, so a
/// unit's leading space is drawn at the unit's size. Text without any digit stays one value run,
/// so a plain word or a placeholder is never turned into a unit.
nonisolated public enum ValueUnitParts {

    nonisolated public struct Run: Equatable, Sendable {
        public let text: String
        public let isUnit: Bool

        public init(_ text: String, isUnit: Bool) {
            self.text = text
            self.isUnit = isUnit
        }
    }

    public static func runs(_ formatted: String) -> [Run] {
        guard formatted.contains(where: isDigit) else {
            return formatted.isEmpty ? [] : [Run(formatted, isUnit: false)]
        }
        var runs: [Run] = []
        for token in tokens(formatted) {
            let isUnit = !isValueToken(token)
            if let last = runs.last, last.isUnit == isUnit {
                runs[runs.count - 1] = Run(last.text + token, isUnit: isUnit)
            } else {
                runs.append(Run(token, isUnit: isUnit))
            }
        }
        return runs
    }

    /// The text cut in front of each run of whitespace that follows a non-space character, so
    /// every piece is its leading spaces plus one word.
    private static func tokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var previousWasSpace = false
        for character in text {
            if character.isWhitespace, !previousWasSpace, current.contains(where: { !$0.isWhitespace }) {
                tokens.append(current)
                current = ""
            }
            current.append(character)
            previousWasSpace = character.isWhitespace
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// A decimal digit in any script; superscripts ("m²") and fractions stay part of a unit.
    private static func isDigit(_ character: Character) -> Bool {
        character.unicodeScalars.first?.properties.numericType == .decimal
    }

    /// A word is part of the value when it starts with a digit, after any sign ("+2.5", "−3",
    /// "±0"); "e1RM" or "Z2" start with a letter and read as labels beside the number.
    private static func isValueToken(_ token: String) -> Bool {
        let word = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if word.isEmpty || word == "—" { return true }
        let unsigned = word.drop(while: { "+-−±~≈".contains($0) })
        return unsigned.first.map(isDigit) ?? false
    }
}
