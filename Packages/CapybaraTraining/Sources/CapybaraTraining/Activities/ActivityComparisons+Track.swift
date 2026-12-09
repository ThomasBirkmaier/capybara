import Foundation

/// Issue #861: whether two rides took the same roads, by their whole tracks. Each track is a
/// position every `trackStepMeters` along the ride; a position lies on the other track when one
/// of its positions is within `corridorMeters`. Two rides lie on each other when, each way round,
/// at most `maxOffShare` of the positions and never more than `maxOffStretchMeters` in a row lie
/// off it. Tested against a real archive of outdoor rides: repeats of one route left it by at most
/// 0.7 km in one piece and 1.7 % in all, rides that took another road for a stretch by more.
extension ActivityComparisons {

    /// The spacing of a track's positions along the ride.
    nonisolated public static let trackStepMeters = 50.0
    /// How far a position may lie from the other track and still count as on it: GPS noise,
    /// the other side of the road.
    nonisolated public static let corridorMeters = 150.0
    /// The share of a track that may lie off the other one, in all.
    nonisolated public static let maxOffShare = 0.02
    /// The longest piece of a track that may lie off the other one: a stop, a short detour.
    nonisolated public static let maxOffStretchMeters = 1_000.0

    /// The positions of `series` every `trackStepMeters` along the way it went, the first and the
    /// last position included; the way is measured from position to position, so a series
    /// without a distance column has a track too. Empty without positions.
    nonisolated public static func track(_ series: ActivitySeries) -> [Coordinate] {
        var positions: [Coordinate] = []
        for second in 0..<series.count {
            guard let position = series.coordinate(at: second) else { continue }
            positions.append(Coordinate(latitude: position.latitude, longitude: position.longitude))
        }
        return track(positions)
    }

    /// Issue #891: a jump between two recorded positions longer than this is a bad GPS fix (a
    /// device writing 0°, 0°) or a damaged file, not a road; it isn't filled in. A tunnel or a
    /// lost fix for a few kilometers still is.
    nonisolated public static let maxFilledJumpMeters = 50_000.0
    /// Issue #891: the most positions a track keeps, 2,000 km at `trackStepMeters`.
    nonisolated public static let maxTrackPositions = 40_000

    /// `positions` in their order, resampled every `trackStepMeters` along the way; a jump longer
    /// than `maxFilledJumpMeters` continues from its far end without positions in between, and the
    /// track ends after `maxTrackPositions`.
    nonisolated public static func track(_ positions: [Coordinate]) -> [Coordinate] {
        guard var previous = positions.first else { return [] }
        var track = [previous]
        // How far the last position of `track` lies behind `previous` along the way.
        var covered = 0.0
        for position in positions.dropFirst() {
            guard track.count < maxTrackPositions else { return track }
            let step = meters(previous, position)
            guard step > 0 else { continue }
            if step > maxFilledJumpMeters {
                track.append(position)
                covered = 0
                previous = position
                continue
            }
            var along = trackStepMeters - covered
            while along <= step, track.count < maxTrackPositions {
                let share = along / step
                track.append(Coordinate(
                    latitude: previous.latitude + (position.latitude - previous.latitude) * share,
                    longitude: previous.longitude + (position.longitude - previous.longitude) * share
                ))
                along += trackStepMeters
            }
            covered = step - (along - trackStepMeters)
            previous = position
        }
        if track.count < maxTrackPositions, let last = track.last, meters(last, previous) > 0 {
            track.append(previous)
        }
        return track
    }

    /// The position `share` (0…1) of the way along `track`; `track` must not be empty.
    nonisolated static func point(_ track: [Coordinate], at share: Double) -> Coordinate {
        let index = Int((share * Double(track.count - 1)).rounded())
        return track[min(max(0, index), track.count - 1)]
    }

    /// Whether `track` lies on `other`: at most `maxOffShare` of its positions, and never more
    /// than `maxOffStretchMeters` in a row, farther than `corridorMeters` from `other`.
    nonisolated public static func liesOn(_ track: [Coordinate], _ other: [Coordinate]) -> Bool {
        guard !track.isEmpty, !other.isEmpty else { return false }
        let grid = RouteGrid(other)
        var off = 0
        var run = 0
        let longestRun = Int(maxOffStretchMeters / trackStepMeters)
        let allowed = Int((Double(track.count) * maxOffShare).rounded(.down))
        for position in track {
            if grid.isNear(position) {
                run = 0
                continue
            }
            off += 1
            run += 1
            if off > allowed || run > longestRun { return false }
        }
        return true
    }
}

/// A track's positions in squares of `corridorMeters` on a flat map around its first
/// position, so a position only looks at the squares around it.
nonisolated private struct RouteGrid {
    private struct Cell: Hashable {
        var x: Int
        var y: Int
    }

    private let origin: ActivityComparisons.Coordinate
    private let metersPerDegreeLongitude: Double
    private var cells: [Cell: [ActivityComparisons.Coordinate]] = [:]
    private static let metersPerDegreeLatitude = 111_195.0

    init(_ positions: [ActivityComparisons.Coordinate]) {
        origin = positions[0]
        metersPerDegreeLongitude = Self.metersPerDegreeLatitude * cos(origin.latitude * .pi / 180)
        for position in positions {
            cells[cell(position), default: []].append(position)
        }
    }

    private func cell(_ position: ActivityComparisons.Coordinate) -> Cell {
        let east = (position.longitude - origin.longitude) * metersPerDegreeLongitude
        let north = (position.latitude - origin.latitude) * Self.metersPerDegreeLatitude
        return Cell(
            x: Int((east / ActivityComparisons.corridorMeters).rounded(.down)),
            y: Int((north / ActivityComparisons.corridorMeters).rounded(.down))
        )
    }

    func isNear(_ position: ActivityComparisons.Coordinate) -> Bool {
        let center = cell(position)
        for offsetX in -1...1 {
            for offsetY in -1...1 {
                let near = cells[Cell(x: center.x + offsetX, y: center.y + offsetY)]?.contains { candidate in
                    ActivityComparisons.meters(candidate, position) <= ActivityComparisons.corridorMeters
                }
                if near == true { return true }
            }
        }
        return false
    }
}
