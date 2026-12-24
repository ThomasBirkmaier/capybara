import CapybaraTraining
import Foundation

extension CoachNotesFields {
    /// Testing round 2 of #1117: replaces a decision's limit with the one given; null clears it.
    /// What the limit must hold is the validator's to say.
    func limit(_ key: String, into target: inout CoachNotes.Limit?) throws(ExchangeError) {
        guard let value = values[key] else { return }
        if value.isNull {
            target = nil
            return
        }
        let keys = ["templateId", "exerciseId", "maxWatts", "maxKg", "maxRPE"]
        guard case .object(let members) = value, members.keys.allSatisfy(keys.contains) else {
            throw ExchangeError("""
                \(section) › \(key) must be an object with templateId and maxWatts (a ride workout) or \
                exerciseId with maxKg and/or maxRPE (an exercise).
                """)
        }
        func number(_ name: String) throws(ExchangeError) -> Double? {
            guard let member = members[name], !member.isNull else { return nil }
            guard let number = member.doubleValue, number.isFinite else {
                throw ExchangeError("\(section) › \(key) › \(name) must be a number.")
            }
            return number
        }
        var limit = CoachNotes.Limit(templateId: members["templateId"]?.stringValue)
        if let text = members["exerciseId"]?.stringValue {
            guard let id = UUID(uuidString: text) else {
                throw ExchangeError("\(section) › \(key) › exerciseId must be an exercise's id from list_exercises.")
            }
            limit.exerciseId = id
        }
        if let watts = try number("maxWatts") {
            guard let whole = Int(exactly: watts) else {
                throw ExchangeError("\(section) › \(key) › maxWatts must be whole watts.")
            }
            limit.maxWatts = whole
        }
        limit.maxKg = try number("maxKg")
        limit.maxRPE = try number("maxRPE")
        target = limit
    }
}
