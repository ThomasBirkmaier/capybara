import Foundation

/// The sport of an imported activity (issue #592). Rides are the core: they keep their series and
/// count as rides. Every other sport is kept with its summary only.
nonisolated public enum ActivitySport: String, CaseIterable, Codable, Sendable {
    /// Outdoors: road, gravel, mountain bike, e-bike.
    case ride
    /// On a trainer, including virtual rides (Zwift and the like) and Capybara's own.
    case indoorRide
    case run
    case walk
    case hike
    case swim
    case strength
    case other

    public var isCycling: Bool { self == .ride || self == .indoorRide }

    /// FIT's `sport` / `sub_sport` (FIT profile enums); nil for a generic or unknown sport, so
    /// the archive's type can decide.
    static func fromFit(sport: Int?, subSport: Int?) -> ActivitySport? {
        guard let sport, sport != 0 else { return nil }   // 0 generic
        // sub_sport 6 indoor_cycling, 58 virtual_activity
        let indoor = subSport == 6 || subSport == 58
        switch sport {
        case 2, 21: return indoor ? .indoorRide : .ride    // cycling, e_biking
        case 4: return subSport == 6 ? .indoorRide : nil   // fitness_equipment
        case 10: return subSport == 20 ? .strength : .other // training / strength_training
        default:
            // running, walking, hiking, swimming
            let sports: [Int: ActivitySport] = [1: .run, 11: .walk, 17: .hike, 5: .swim]
            return sports[sport] ?? .other
        }
    }

    /// A sport's name as Strava's `activities.csv` (English or German account), a GPX `<type>`
    /// or a TCX `Sport` attribute writes it; nil for an empty name.
    static func fromName(_ name: String) -> ActivitySport? {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }
        let isVirtual = text.contains("virtual") || text.contains("virtuell") || text.contains("indoor")
        // Issue #1116 (review L3): Strava's German "Eislaufen", "Tourenskilauf" and "Skilanglauf"
        // hold "lauf" but aren't runs.
        if text.contains("ski") || text.contains("eislauf") || text.contains("skate") { return .other }
        if text.contains("ride") || text.contains("radfahrt") || text.contains("bike") || text.contains("biking")
            || text.contains("gravel")
            || text.contains("cycling") || text.contains("velomobil") || text.contains("handcycle")
            || text == "1" {   // Strava's older GPX files write a ride's type as 1
            return isVirtual ? .indoorRide : .ride
        }
        // Before running: "Wanderung" holds "run".
        if text.contains("walk") || text.contains("spazier") { return .walk }
        if text.contains("hike") || text.contains("hiking") || text.contains("wander") { return .hike }
        if text.contains("run") || text.contains("lauf") { return .run }
        if text.contains("swim") || text.contains("schwimm") { return .swim }
        if text.contains("weight") || text.contains("kraft") || text.contains("strength") { return .strength }
        return .other
    }

    /// The sport to keep: the file's own, unless it is generic or missing, then the archive's or
    /// the file's sport name, else `.other`. The file wins over Strava's type because Strava files
    /// a trainer ride as a plain "Ride".
    static func resolve(fileSport: ActivitySport?, archiveType: String?) -> ActivitySport {
        if let fileSport, fileSport != .other { return fileSport }
        return archiveType.flatMap(fromName) ?? fileSport ?? .other
    }
}
