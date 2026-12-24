import Foundation

/// Counted nouns: "1 week", "5 weeks". The one place that spells them, so no screen reads
/// "1 weeks". Both forms are written out on purpose: `String(localized:)` doesn't resolve automatic
/// grammar agreement, its markup would stand on the screen ("^[7 ride]…").
enum CountText {
    static func blocks(_ count: Int) -> String {
        count == 1 ? String(localized: "1 block") : String(localized: "\(count) blocks")
    }

    static func weeks(_ count: Int) -> String {
        count == 1 ? String(localized: "1 week") : String(localized: "\(count) weeks")
    }

    static func days(_ count: Int) -> String {
        count == 1 ? String(localized: "1 day") : String(localized: "\(count) days")
    }

    static func strengthSessions(_ count: Int) -> String {
        count == 1 ? String(localized: "1 strength session") : String(localized: "\(count) strength sessions")
    }

    static func rides(_ count: Int) -> String {
        count == 1 ? String(localized: "1 ride") : String(localized: "\(count) rides")
    }

    static func activities(_ count: Int) -> String {
        count == 1 ? String(localized: "1 activity") : String(localized: "\(count) activities")
    }

    static func segments(_ count: Int) -> String {
        count == 1 ? String(localized: "1 segment") : String(localized: "\(count) segments")
    }

    static func exercises(_ count: Int) -> String {
        count == 1 ? String(localized: "1 exercise") : String(localized: "\(count) exercises")
    }

    static func sets(_ count: Int) -> String {
        count == 1 ? String(localized: "1 set") : String(localized: "\(count) sets")
    }

    static func loggedSets(_ count: Int) -> String {
        count == 1 ? String(localized: "1 logged set") : String(localized: "\(count) logged sets")
    }

    static func reps(_ count: Int) -> String {
        count == 1 ? String(localized: "1 rep") : String(localized: "\(count) reps")
    }
}

/// The noun beside or under a figure that shows the count itself (`CapyFigure`): "1" over
/// "Record", "3" over "Records". VoiceOver reads the two as one.
enum CountCaption {
    static func sessions(_ count: Int) -> String {
        count == 1 ? String(localized: "Session") : String(localized: "Sessions")
    }

    static func rides(_ count: Int) -> String {
        count == 1 ? String(localized: "Ride") : String(localized: "Rides")
    }

    static func records(_ count: Int) -> String {
        count == 1 ? String(localized: "Record") : String(localized: "Records")
    }

    static func hardSets(_ count: Int) -> String {
        count == 1 ? String(localized: "Hard set") : String(localized: "Hard sets")
    }

    /// The unit after a large number of repetitions ("12 reps").
    static func reps(_ count: Int) -> String {
        count == 1 ? String(localized: "rep") : String(localized: "reps")
    }
}
